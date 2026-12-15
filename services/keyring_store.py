"""Client-scoped keyring helpers."""
from __future__ import annotations

import json
import os
import sys
import tempfile
import threading

from services.client_identity import get_client_key
from utils.user_paths import get_app_root, get_user_data_dir

KEYRING_SERVICE_NAME = "ArcaeaNap"
_MAX_GEN_RETRIES = 100
_OWNER_EDIT_ERROR_CODES = ("-25244", "-25299")  # errSecInvalidOwnerEdit / errSecDuplicateItem

_backend_cache = None

# keyring is imported on first secret access, not at module import: `import keyring` discovers its
# backends (~0.23 s) and this module is imported on every app start (web_arcaeaonline, settings_handler)
# while no secret is read before the first sign-in or sheet action.

# ---------------------------------------------------------------------------
# macOS bundle cache — collapses all secrets into a single Keychain item to
# reduce ACL password prompts from ~3-4/session to ~1.
#
# On macOS, secrets are stored as a JSON dict under the account key
# "__bundle__::{client_key}" instead of five separate Keychain items.
# The dict is read once per session (first access) and then kept in memory.
#
# NOTE: Legacy per-item secrets are NOT migrated to the bundle item.
# macOS users will need to re-authenticate once after upgrading so the
# bundle item can be populated from scratch.
# ---------------------------------------------------------------------------
_bundle_cache: dict | None = None
_bundle_cache_key: str | None = None   # which client_key the cached bundle belongs to
_bundle_lock = threading.Lock()


def _get_backend():
    global _backend_cache
    if _backend_cache is not None:
        return _backend_cache

    import platform

    import keyring

    # cx_Freeze 빌드된 환경에서는 keyring의 자동 백엔드 검색(importlib.metadata 사용)이
    # 오동작하여 TypeError를 유발하므로 직접 백엔드를 생성하여 사용한다.
    if getattr(sys, 'frozen', False):
        if platform.system() == "Windows":
            try:
                from keyring.backends.Windows import WinVaultKeyring
                _backend_cache = WinVaultKeyring()
                return _backend_cache
            except Exception:
                pass
        elif platform.system() == "Darwin":
            try:
                from keyring.backends.macOS import Keyring
                _backend_cache = Keyring()
                return _backend_cache
            except Exception:
                pass

    _backend_cache = keyring
    return _backend_cache


def _scoped_key_name(raw_key_name: str, client_key: str | None = None) -> str:
    key = client_key or get_client_key()
    return f"{raw_key_name}::{key}"


# --- macOS bundle helpers (must be called with _bundle_lock held) ----------

def _macos_bundle_account(resolved_key: str) -> str:
    """Return the base macOS Keychain account name for the bundle item.

    Packaged (frozen) app bundles and unfrozen dev Python runs have different
    code-signing identities; sharing one Keychain item causes macOS Security
    error -25244 (errSecInvalidOwnerEdit) when one tries to overwrite the other's
    item. Separating the dev account avoids ACL owner collisions while keeping
    packaged app bundles on the existing account key.
    """
    if getattr(sys, "frozen", False):
        return f"__bundle__::{resolved_key}"
    return f"__bundle__::dev::{resolved_key}"


def _generation_state_path() -> str:
    base_dir = get_user_data_dir()
    if base_dir is None:
        base_dir = os.path.join(get_app_root(), "arcaea_nap_data")
    return os.path.join(base_dir, "keychain_gen.json")


def _read_generation(base_account: str) -> int:
    """Return the persisted macOS Keychain generation for base_account (0 if none)."""
    path = _generation_state_path()
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            raw_gen = data.get(base_account, 0)
            if isinstance(raw_gen, bool):
                return 0
            gen = int(raw_gen)
            return gen if gen >= 0 else 0
    except (OSError, ValueError, TypeError):
        pass
    return 0


def _write_generation(base_account: str, generation: int) -> None:
    """Persist the active macOS Keychain generation counter atomically (non-sensitive metadata)."""
    path = _generation_state_path()
    data: dict = {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            loaded = json.load(f)
        if isinstance(loaded, dict):
            data = loaded
    except (OSError, ValueError, TypeError):
        pass
    data[base_account] = generation
    parent_dir = os.path.dirname(path)
    tmp_path: str | None = None
    try:
        os.makedirs(parent_dir, exist_ok=True)
        fd, tmp_path = tempfile.mkstemp(prefix=".keychain_gen.", suffix=".tmp", dir=parent_dir)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp_path, path)
        tmp_path = None
    except OSError as e:
        print(f"[keyring_store] Failed to save generation metadata ({path}): {e}")
    finally:
        if tmp_path is not None:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def _account_for_generation(base_account: str, generation: int) -> str:
    return base_account if generation <= 0 else f"{base_account}::g{generation}"


def _load_bundle(resolved_key: str) -> dict:
    """Return the in-memory bundle dict, loading from Keychain on first call.

    Reads from the Keychain at most once per session (or when resolved_key
    changes), so subsequent calls never trigger an additional ACL prompt.

    MUST be called with _bundle_lock held.
    """
    from keyring.errors import KeyringError

    global _bundle_cache, _bundle_cache_key
    if _bundle_cache is None or _bundle_cache_key != resolved_key:
        base_account = _macos_bundle_account(resolved_key)
        gen = _read_generation(base_account)
        account = _account_for_generation(base_account, gen)
        try:
            raw = _get_backend().get_password(KEYRING_SERVICE_NAME, account)
        except KeyringError as e:
            print(f"[keyring_store] Failed to read macOS Keychain bundle ({account}): {e}")
            raw = None
        if raw:
            try:
                loaded = json.loads(raw)
            except (json.JSONDecodeError, TypeError):
                # Corrupt/foreign value: don't crash the app on first secret access.
                # Fall back to empty; it will be overwritten on the next save.
                print("[keyring_store] Corrupt bundle value; resetting to empty.")
                loaded = {}
            _bundle_cache = loaded if isinstance(loaded, dict) else {}
        else:
            _bundle_cache = {}
        _bundle_cache_key = resolved_key
    return _bundle_cache


def _save_bundle(resolved_key: str) -> None:
    """Persist the in-memory bundle dict to the Keychain (write-through).

    If macOS Keychain rejects the write (e.g. -25244 errSecInvalidOwnerEdit when
    an existing ad-hoc build owns the item), advance to a fresh generation key
    and persist the generation index so login survives across restarts.

    MUST be called with _bundle_lock held.
    """
    from keyring.errors import KeyringError, KeyringLocked

    base_account = _macos_bundle_account(resolved_key)
    current_gen = _read_generation(base_account)
    payload = json.dumps(_bundle_cache, ensure_ascii=False)
    backend = _get_backend()

    last_error: Exception | None = None
    for offset in range(_MAX_GEN_RETRIES + 1):
        candidate_gen = current_gen + offset
        account = _account_for_generation(base_account, candidate_gen)
        try:
            backend.set_password(KEYRING_SERVICE_NAME, account, payload)
            if candidate_gen != current_gen:
                _write_generation(base_account, candidate_gen)
                print(
                    f"[keyring_store] Switched macOS Keychain bundle to generation {candidate_gen} "
                    f"({account}) after owner-edit error; old '{KEYRING_SERVICE_NAME}' items can "
                    "be removed manually in Keychain Access."
                )
            return
        except KeyringLocked as e:
            last_error = e
            break
        except KeyringError as e:
            last_error = e
            err_text = str(e)
            if any(code in err_text for code in _OWNER_EDIT_ERROR_CODES):
                continue
            break

    print(
        f"[keyring_store] Failed to save macOS Keychain bundle ({base_account}): {last_error}. "
        "Secrets remain available in memory for this session; delete stale "
        f"'{KEYRING_SERVICE_NAME}' items in Keychain Access to restore persistence."
    )


# --- Public API ------------------------------------------------------------

def get_secret(raw_key_name: str, client_key: str | None = None) -> str | None:
    if sys.platform == "darwin":
        resolved_key = client_key or get_client_key()
        with _bundle_lock:
            return _load_bundle(resolved_key).get(raw_key_name)
    return _get_backend().get_password(KEYRING_SERVICE_NAME, _scoped_key_name(raw_key_name, client_key))


def set_secret(raw_key_name: str, value: str, client_key: str | None = None) -> None:
    if sys.platform == "darwin":
        resolved_key = client_key or get_client_key()
        with _bundle_lock:
            _load_bundle(resolved_key)[raw_key_name] = value
            _save_bundle(resolved_key)
        return
    _get_backend().set_password(KEYRING_SERVICE_NAME, _scoped_key_name(raw_key_name, client_key), value)


def delete_secret(raw_key_name: str, client_key: str | None = None) -> None:
    if sys.platform == "darwin":
        resolved_key = client_key or get_client_key()
        with _bundle_lock:
            _load_bundle(resolved_key).pop(raw_key_name, None)
            _save_bundle(resolved_key)
        return
    _get_backend().delete_password(KEYRING_SERVICE_NAME, _scoped_key_name(raw_key_name, client_key))
