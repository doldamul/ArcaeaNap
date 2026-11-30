import os
import json
import sys
import threading
import socket
import wsgiref.simple_server
import wsgiref.util
import webbrowser
import time
import requests
from google.auth.transport.requests import Request
from google.oauth2.credentials import Credentials
from google_auth_oauthlib.flow import InstalledAppFlow
from utils.configuration import get_cache_dir
import gspread
import re
from models.song_identity import title_key
from models.song_sources import SheetChart, SheetSong
from models.types import Difficulty, ClearType
from services.connection_store import get_provider, set_provider, remove_provider
from services.keyring_store import get_secret, set_secret, delete_secret

SCOPES = [
    "https://www.googleapis.com/auth/drive.file",
    "https://www.googleapis.com/auth/userinfo.email",
    "openid"
]

SPREADSHEET_ID = "1myl8cFTgMX6tim7Eqci4LNl6fzisuxcFrWt9EX0_obs" # Arcaea Song Database from ConsultantSheet

# Regex patterns for Consultant Sheet version label matching (case-insensitive, smart quotes, possession drop)
SHEET_VER_PATTERN = re.compile(
    r'(?:현재\s*버전|現在バージョン|current\s*version)',
    re.IGNORECASE
)
ARCAEA_VER_PATTERN = re.compile(
    r'(?:대응\s*arcaea\s*버전|arcaea(?:[\'’]s)?\s*version|arcaeaバージョン)',
    re.IGNORECASE
)

# CLIENT_CONST_BEGIN
CLIENT = ["", "", ""]  # [0]: key, [1]: id, [2]: sec
# CLIENT_CONST_END

_MOCK_MARKERS = ("REPLACE_ME", "YOUR_", "<", "CHANGE_ME", "MOCK")


def _is_mock_value(value):
    normalized = str(value or "").strip().upper()
    if not normalized:
        return True
    return any(marker in normalized for marker in _MOCK_MARKERS)


def _read_client_values():
    if not getattr(sys, "frozen", False):
        root_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        fp = os.path.join(root_dir, "client_secret.json")
        try:
            with open(fp, "r", encoding="utf-8") as f:
                data = json.load(f)
        except FileNotFoundError as e:
            raise Exception("Google features are disabled. Missing client_secret.json in project root.") from e
        except json.JSONDecodeError as e:
            raise Exception("Google features are disabled. Invalid JSON in client_secret.json.") from e

        if not isinstance(data, dict):
            raise Exception("Google features are disabled. client_secret.json must be a JSON object.")

        installed = data.get("installed", data.get("web", {}))
        if not isinstance(installed, dict):
            raise Exception("Google features are disabled. client_secret.json missing installed/web object.")

        key = str(installed.get("api_key", data.get("api_key", ""))).strip()
        idv = str(installed.get("client_id", "")).strip()
        sec = str(installed.get("client_secret", "")).strip()
    else:
        try:
            key = str(CLIENT[0]).strip()
            idv = str(CLIENT[1]).strip()
            sec = str(CLIENT[2]).strip()
        except Exception as e:
            raise Exception("Google features are disabled. Missing CLIENT values in build data.") from e

    if _is_mock_value(key) or _is_mock_value(idv) or _is_mock_value(sec):
        raise Exception("Google features are disabled. OAuth values are not initialized.")

    return key, idv, sec


def _derive_app(idv):
    match = re.match(r'^(\d+)-', idv)
    if match:
        return match.group(1)
    return ''


def _build_oauth_source(idv, sec, key):
    id_name = "client_id"
    sec_name = "client_secret"
    key_name = "api_key"
    app_name = "app_id"
    installed = {
        id_name: idv,
        sec_name: sec,
        "redirect_uris": ["http://localhost"],
        "auth_uri": "https://accounts.google.com/o/oauth2/auth",
        "token_uri": "https://oauth2.googleapis.com/token",
        key_name: key,
        app_name: _derive_app(idv),
    }
    return {"installed": installed}


def _get_bound_sheet_id():
    """Get bound sheet ID from account_connections.json, or None if not bound."""
    try:
        gs_info = get_provider('google_sheet')
        bound_id = gs_info.get('bound_sheet_id', '')
        if bound_id:
            return bound_id
    except Exception:
        pass
    return None


def run_google_picker(cancellation_context=None):
    """
    Open Google Picker in browser to let user select a spreadsheet.
    Returns (sheet_id, sheet_title) on success, None if cancelled/failed.
    """
    creds = get_creds(cancellation_context)
    if not creds:
        return None
    
    access_token = creds.token
    
    key, idv, sec = _read_client_values()
    src = _build_oauth_source(idv, sec, key)
    app = src.get("installed", {}).get("app_id", "")
    if not app:
        app = _derive_app(idv)
    
    # Find a free port
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.bind(('localhost', 0))
    port = sock.getsockname()[1]
    sock.close()
    
    state = {
        'result': None,
        'done': False,
        'reason': None,
        'page_loaded': False,
        'last_ping_at': None
    }
    picker_html = _build_picker_html(access_token, key, app, port)
    
    def picker_app(environ, start_response):
        path = environ['PATH_INFO']
        now = time.monotonic()

        if state['done']:
            start_response('200 OK', [('Content-type', 'text/plain')])
            return [b'OK']
        
        if path == '/':
            state['page_loaded'] = True
            state['last_ping_at'] = now
            start_response('200 OK', [('Content-type', 'text/html; charset=utf-8')])
            return [picker_html.encode('utf-8')]
        elif path == '/heartbeat':
            state['last_ping_at'] = now
            start_response('204 No Content', [])
            return [b'']
        elif path == '/picked':
            from urllib.parse import parse_qs
            query = parse_qs(environ['QUERY_STRING'])
            sheet_id = query.get('id', [''])[0]
            sheet_name = query.get('name', [''])[0]
            if sheet_id:
                state['result'] = (sheet_id, sheet_name)
                state['reason'] = 'picked'
            state['done'] = True
            start_response('200 OK', [('Content-type', 'text/html; charset=utf-8')])
            return [b'''<html><body style="font-family:sans-serif;text-align:center;padding-top:40vh">
                <h2 style="color:#4CAF50">Sheet Selected!</h2>
                <p>You can close this window and return to Arcaea Nap.</p>
                <script>window.close()</script></body></html>''']
        elif path == '/cancelled':
            state['reason'] = 'cancelled'
            state['done'] = True
            print("Google Picker cancelled from browser UI.")
            start_response('200 OK', [('Content-type', 'text/html; charset=utf-8')])
            return [b'''<html><body style="font-family:sans-serif;text-align:center;padding-top:40vh">
                <p>Cancelled. You can close this window.</p>
                <script>setTimeout(function(){window.close();}, 0)</script></body></html>''']
        elif path == '/window_closed':
            state['reason'] = 'window_closed'
            state['done'] = True
            start_response('204 No Content', [])
            return [b'']
        
        start_response('404 Not Found', [('Content-type', 'text/plain')])
        return [b'Not Found']
    
    server = wsgiref.simple_server.make_server('localhost', port, picker_app)
    
    if cancellation_context:
        cancellation_context.set_server(server)
    
    print(f"Opening Google Picker at http://localhost:{port}/")
    webbrowser.open(f'http://localhost:{port}/')
    
    server_thread = threading.Thread(target=server.serve_forever)
    server_thread.daemon = True
    server_thread.start()
    
    try:
        while not state['done']:
            if cancellation_context and cancellation_context.is_cancelled():
                print("Google Picker cancelled by user.")
                return None

            # Browser session close detection fallback:
            # if picker page was loaded but heartbeat stopped for a while,
            # assume browser window/tab was closed by user.
            if state['page_loaded'] and state['last_ping_at'] is not None:
                if time.monotonic() - state['last_ping_at'] > 3.0:
                    state['reason'] = state['reason'] or 'window_closed_timeout'
                    state['done'] = True
                    break
            time.sleep(0.1)
    except KeyboardInterrupt:
        if cancellation_context:
            cancellation_context.cancel()
        return None
    finally:
        def _shutdown_server():
            try:
                server.shutdown()
            except Exception:
                pass
            try:
                server.server_close()
            except Exception:
                pass

        shutdown_thread = threading.Thread(target=_shutdown_server, daemon=True)
        shutdown_thread.start()
        shutdown_thread.join(timeout=1.0)
        server_thread.join(timeout=1.0)

        if shutdown_thread.is_alive():
            print("Google Picker server shutdown timeout; continuing cleanup.")
    
    if state['reason'] in ('cancelled', 'window_closed', 'window_closed_timeout'):
        print(f"Google Picker ended without selection ({state['reason']}).")

    return state['result']


def _build_picker_html(access_token, key, app, callback_port):
    """Build HTML page with Google Picker for spreadsheet selection."""
    picker_config_parts = []
    if key:
        picker_config_parts.append(f'.setDeveloperKey("{key}")')
    if app:
        picker_config_parts.append(f'.setAppId("{app}")')
    picker_config = '\n                '.join(picker_config_parts)
    
    return f"""<!DOCTYPE html>
<html><head>
    <title>Select a Spreadsheet - Arcaea Nap</title>
    <style>
        body {{
            font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
            display: flex; flex-direction: column;
            align-items: center; justify-content: center;
            height: 100vh; margin: 0; background: #fafafa;
        }}
        .status {{ color: #666; font-size: 16px; margin-bottom: 16px; }}
        .cancel-btn {{
            padding: 8px 24px; border: 1px solid #ccc;
            border-radius: 6px; background: white;
            cursor: pointer; font-size: 14px; color: #333;
        }}
        .cancel-btn:hover {{ background: #f0f0f0; }}
    </style>
</head><body>
    <p class="status" id="status">Loading Google Picker...</p>
    <button class="cancel-btn" onclick="onCancelClick()">Cancel</button>
    <script>
        var sessionTerminated = false;
        var heartbeatTimer = null;

        function markSessionTerminated() {{
            sessionTerminated = true;
            if (heartbeatTimer) {{
                clearInterval(heartbeatTimer);
                heartbeatTimer = null;
            }}
        }}

        function pingHeartbeat() {{
            fetch('http://localhost:{callback_port}/heartbeat', {{
                method: 'GET',
                cache: 'no-store',
                keepalive: true
            }}).catch(function() {{}});
        }}

        function startHeartbeat() {{
            pingHeartbeat();
            heartbeatTimer = setInterval(pingHeartbeat, 1000);
        }}

        function notifyWindowClosed() {{
            if (sessionTerminated) return;

            markSessionTerminated();
            var closeUrl = 'http://localhost:{callback_port}/window_closed';
            try {{
                if (navigator.sendBeacon) {{
                    navigator.sendBeacon(closeUrl, 'closed');
                    return;
                }}
            }} catch (e) {{}}

            try {{
                fetch(closeUrl, {{ method: 'POST', keepalive: true }}).catch(function() {{}});
            }} catch (e) {{}}
        }}

        function onCancelClick() {{
            markSessionTerminated();
            location.href = 'http://localhost:{callback_port}/cancelled';
        }}

        window.onerror = function(message) {{
            document.getElementById('status').textContent = 'Picker error: ' + message;
        }};

        window.addEventListener('beforeunload', notifyWindowClosed);
        window.addEventListener('pagehide', notifyWindowClosed);

        function onApiLoad() {{
            if (!window.gapi) {{
                document.getElementById('status').textContent = 'Failed to load Google API script.';
                return;
            }}
            gapi.load('picker', {{ callback: createPicker }});
        }}

        window.addEventListener('load', function() {{
            var script = document.createElement('script');
            script.src = 'https://apis.google.com/js/api.js';
            script.async = true;
            script.defer = true;
            script.onload = onApiLoad;
            script.onerror = function() {{
                document.getElementById('status').textContent = 'Could not load https://apis.google.com/js/api.js';
            }};
            document.head.appendChild(script);
        }});

        function createPicker() {{
            try {{
                startHeartbeat();
                var view = new google.picker.DocsView(google.picker.ViewId.SPREADSHEETS);
                view.setMimeTypes('application/vnd.google-apps.spreadsheet');
                view.setMode(google.picker.DocsViewMode.LIST);
                var picker = new google.picker.PickerBuilder()
                    .addView(view)
                    .enableFeature(google.picker.Feature.NAV_HIDDEN)
                    .setOAuthToken('{access_token}')
                    .setCallback(pickerCallback)
                    .setTitle('Select a Spreadsheet')
                    {picker_config}
                    .build();
                picker.setVisible(true);
                document.getElementById('status').textContent = 'Select a spreadsheet from the picker.';
            }} catch (e) {{
                document.getElementById('status').textContent = 'Failed to open picker: ' + e.message;
            }}
        }}
        function pickerCallback(data) {{
            if (data.action === google.picker.Action.PICKED) {{
                markSessionTerminated();
                var doc = data.docs[0];
                location.href = 'http://localhost:{callback_port}/picked'
                    + '?id=' + encodeURIComponent(doc.id)
                    + '&name=' + encodeURIComponent(doc.name);
            }} else if (data.action === google.picker.Action.CANCEL) {{
                markSessionTerminated();
                location.href = 'http://localhost:{callback_port}/cancelled';
            }}
        }}
    </script>
</body></html>"""


def _is_checkbox_value(val) -> bool:
    if isinstance(val, bool):
        return True
    return str(val or '').strip().upper() in ('TRUE', 'FALSE')


def _detect_clear_status_column(all_values, score_col):
    """Detect the Clear/Lost checkbox column in the Score Input tab.

    Returns (col_index, mode) where mode is:
      - 'lost': legacy Consultant Sheet (< v9.1.0) with explicit 'L' header
      - 'clear': Consultant Sheet v9.1.0+ with empty/'C'/'Clear' header at score_col + 1,
                 checkbox values at score_col + 1, and 'Clear'/'Lost' formula labels at score_col + 2
      - None: no supported status column found
    """
    if len(all_values) < 4:
        return None, None

    header = all_values[3]
    for idx in range(score_col + 1, len(header)):
        if str(header[idx]).strip() == 'L':
            return idx, 'lost'

    clear_col = score_col + 1
    label_col = score_col + 2
    clear_header = str(header[clear_col]).strip().upper() if clear_col < len(header) else ''
    if clear_header in ('', 'C', 'CLEAR'):
        sample_rows = all_values[4:24]
        for row in sample_rows:
            if len(row) <= label_col:
                continue
            if _is_checkbox_value(row[clear_col]) and str(row[label_col]).strip().upper() in ('CLEAR', 'LOST'):
                return clear_col, 'clear'

    return None, None


def send_scores_to_sheet(sheet_id=None, log_callback=None, cancellation_context=None):
    """
    Send best scores from local DB to the bound Google Sheet's score input tab.
    Finds the '점수 입력 [Score Input]' tab, matches Song title + Diff columns
    with local DB, and batch-updates the Score column.
    
    Returns: (updated_count, total_rows) tuple
    """
    from repositories.song_repository import get_all_songs_with_charts
    from services.score_query_service import get_best_scores_per_chart
    
    def log(msg):
        print(f"[SendData] {msg}")
        if log_callback:
            log_callback(msg)
    
    if not sheet_id:
        sheet_id = _get_bound_sheet_id()
    
    if not sheet_id:
        raise Exception("No sheet bound. Please bind a sheet first.")
    
    creds = get_creds(cancellation_context)
    if not creds:
        raise Exception("Google authentication failed")
    
    gc = gspread.authorize(creds)
    sheet = gc.open_by_key(sheet_id)
    
    # Find score input tab
    score_tab = None
    for ws in sheet.worksheets():
        title_lower = ws.title.lower().strip()
        if title_lower.startswith('_'):
            continue
        if '점수 입력' in title_lower or 'score input' in title_lower:
            score_tab = ws
            break
    
    if not score_tab:
        raise Exception("Could not find '점수 입력 [Score Input]' tab in the sheet")
    
    log(f"Found tab: {score_tab.title}")
    
    # Read all values
    all_values = score_tab.get_values()
    if not all_values:
        raise Exception("Score input tab is empty")
    
    # Parse headers - support multilingual column names
    header = all_values[3]
    title_col = None
    diff_col = None
    score_col = None
    
    TITLE_HEADERS = {'Song title', '곡명', '曲名'}
    DIFF_HEADERS = {'Diff', '난이도', '難易度'}
    SCORE_HEADERS = {'Score', '점수', 'スコア'}
    
    for idx, cell_val in enumerate(header):
        cell_str = str(cell_val).strip()
        if cell_str in TITLE_HEADERS:
            title_col = idx
        elif cell_str in DIFF_HEADERS:
            diff_col = idx
        elif cell_str in SCORE_HEADERS:
            score_col = idx
    
    if title_col is None or diff_col is None or score_col is None:
        raise Exception(
            f"Missing required columns. Found: "
            f"title={'yes' if title_col is not None else 'no'}, "
            f"diff={'yes' if diff_col is not None else 'no'}, "
            f"score={'yes' if score_col is not None else 'no'}"
        )
    
    status_col, status_mode = _detect_clear_status_column(all_values, score_col)
    if status_col is not None:
        log(f"Columns: title={title_col}, diff={diff_col}, score={score_col}, {status_mode}={status_col}")
    else:
        log(f"Columns: title={title_col}, diff={diff_col}, score={score_col} (Clear/Lost column not found, sending scores only)")
    
    # Load local data
    songs_data = get_all_songs_with_charts()
    best_scores = get_best_scores_per_chart(get_cache_dir())
    
    # Build title -> arcaea_id lookup: sheet_title exact match, canonical_title lower exact match, then title_key fallback.
    sheet_title_to_arcaea_id = {}  # strip(sheet_title) -> arcaea_id
    title_to_arcaea_id = {}  # lower(canonical_title) -> arcaea_id
    title_key_to_arcaea_id = {}  # title_key(canonical_title) -> arcaea_id
    for song_data in songs_data.values():
        arcaea_id = song_data.get('arcaea_id', '')
        if not arcaea_id:
            continue

        canonical_title = str(song_data.get('canonical_title', '')).strip()
        if not canonical_title:
            msg = "songs.db appears corrupted: missing canonical_title. Rebuild songs.db and try again."
            log(msg)
            raise Exception(msg)

        sheet_title_val = str(song_data.get('sheet_title') or '').strip()
        if sheet_title_val:
            sheet_title_to_arcaea_id[sheet_title_val] = arcaea_id
        title_to_arcaea_id[canonical_title.lower()] = arcaea_id
        tkey = title_key(canonical_title)
        if tkey:
            title_key_to_arcaea_id.setdefault(tkey, arcaea_id)
    
    # Difficulty string -> int mapping
    diff_str_to_int = {
        'PST': Difficulty.PST.value,
        'PRS': Difficulty.PRS.value,
        'FTR': Difficulty.FTR.value,
        'BYD': Difficulty.BYD.value,
        'ETR': Difficulty.ETR.value,
        'INS': Difficulty.BYD.value,
    }
    
    # Prepare batch updates
    batch_updates = []
    matched_count = 0
    total_data_rows = 0
    
    for row_idx, row in enumerate(all_values[1:], start=2):  # 1-indexed, skip header
        if cancellation_context and cancellation_context.is_cancelled():
            raise Exception("Cancelled by user")
        
        # Ensure row has enough columns
        if len(row) <= max(title_col, diff_col):
            continue
        
        sheet_title = str(row[title_col]).strip()
        sheet_diff = str(row[diff_col]).strip().upper()
        
        if not sheet_title or not sheet_diff:
            continue
        
        # Convert difficulty string
        difficulty_int = diff_str_to_int.get(sheet_diff)
        if difficulty_int is None:
            continue
        
        total_data_rows += 1

        # Match title: sheet_title exact match, then canonical_title lowercase exact match, then title_key fallback
        arcaea_id = sheet_title_to_arcaea_id.get(sheet_title)
        if not arcaea_id:
            arcaea_id = title_to_arcaea_id.get(sheet_title.lower())
        if not arcaea_id:
            arcaea_id = title_key_to_arcaea_id.get(title_key(sheet_title))
        if not arcaea_id:
            continue
        
        # Look up best score
        score_data = best_scores.get((arcaea_id, difficulty_int))
        if not score_data or not score_data.get('score'):
            continue
        
        score_val = score_data['score']
        score_col_letter = _col_index_to_letter(score_col)

        if status_col is not None:
            if status_mode == 'clear':
                status_val = bool(score_data.get('clear_type') != ClearType.TRACK_LOST.value)
            else:
                status_val = bool(score_data.get('clear_type') == ClearType.TRACK_LOST.value)
            status_col_letter = _col_index_to_letter(status_col)
            if status_col == score_col + 1:
                # Adjacent: combine score and status into a single range
                cell_ref = f"{score_col_letter}{row_idx}:{status_col_letter}{row_idx}"
                batch_updates.append({
                    'range': cell_ref,
                    'values': [[score_val, status_val]]
                })
            else:
                # Non-adjacent: separate updates
                batch_updates.append({
                    'range': f"{score_col_letter}{row_idx}",
                    'values': [[score_val]]
                })
                batch_updates.append({
                    'range': f"{status_col_letter}{row_idx}",
                    'values': [[status_val]]
                })
        else:
            cell_ref = f"{score_col_letter}{row_idx}"
            batch_updates.append({
                'range': cell_ref,
                'values': [[score_val]]
            })
        matched_count += 1
    
    if batch_updates:
        log(f"Sending {matched_count} scores...")
        score_tab.batch_update(batch_updates, value_input_option='RAW')
    
    log(f"Done: {matched_count}/{total_data_rows} rows updated")
    return matched_count, total_data_rows


def _col_index_to_letter(index):
    """Convert 0-based column index to A1 notation letter (0->A, 1->B, ..., 25->Z, 26->AA)."""
    result = ''
    while True:
        result = chr(ord('A') + index % 26) + result
        index = index // 26 - 1
        if index < 0:
            break
    return result


# --- Consultant Sheet hyperlink helpers (titlebar link / detailed-view search) ---

def _tab_rules(target_type):
    """Return an ordered list of (exact_title | predicate) tiers for a target tab."""
    def has_any(*needles):
        return lambda t: any(n in t for n in needles)

    return {
        'main': ['메인 [main]', has_any('메인', 'main')],
        'ptt_analysis': [
            '포텐셜 분석 [ptt analysis]',
            has_any('포텐셜 분석', 'ptt analysis'),
            has_any('대시보드', 'dashboard'),
        ],
        'statistics': [
            '통계 [statistics]',
            has_any('통계', 'statistics'),
            has_any('대시보드', 'dashboard'),
        ],
        'score': [
            '내 점수 [score] (m)',
            lambda t: ('내 점수' in t and '(m)' in t) or ('score' in t and 'm' in t),
            lambda t: (
                any(n in t for n in ('내 점수', 'score'))
                and not any(x in t for x in ('입력', 'input'))
            ),
        ],
        'cc_table': ['상수표 [cc table]', has_any('상수표', 'cc table', 'constant')],
        'tools': ['계산기 [tools]', has_any('계산기', 'tools', 'calculator')],
        'search': ['검색 [search]', has_any('검색', 'search', '検索')],
    }.get(target_type)


def find_worksheet(sheet, target_type):
    """Find the worksheet for target_type using up to 3 fallback tiers. None if not found.

    Internal/hidden worksheets whose titles start with '_' are ignored.
    """
    tiers = _tab_rules(target_type)
    if not tiers:
        return None
    worksheets = [
        ws for ws in sheet.worksheets()
        if not str(ws.title).strip().startswith('_')
    ]
    for tier in tiers:
        for ws in worksheets:
            title = str(ws.title).strip().lower()
            matched = (title == tier) if isinstance(tier, str) else tier(title)
            if matched:
                return ws
    return None


def find_worksheet_gid(sheet, target_type):
    """Return the gid of the worksheet matching target_type, or None."""
    ws = find_worksheet(sheet, target_type)
    return ws.id if ws is not None else None


_DIFF_ABBREVIATIONS = {
    'past': 'PST', 'pst': 'PST',
    'present': 'PRS', 'prs': 'PRS',
    'future': 'FTR', 'ftr': 'FTR',
    'beyond': 'BYD', 'byd': 'BYD',
    'eternal': 'ETR', 'etr': 'ETR',
    'inscribed': 'INS', 'ins': 'INS',
}


def normalize_diff_name(diff_name, is_inscribed=False):
    """Normalize a difficulty name to the Consultant Sheet abbreviation (Inscribed -> 'INS')."""
    if is_inscribed:
        return 'INS'
    raw = str(diff_name or '').strip()
    return _DIFF_ABBREVIATIONS.get(raw.lower(), raw.upper())


def to_sheet_title(canonical_title):
    """Return the Consultant Sheet title (canonical_title is already the sheet title)."""
    return str(canonical_title or '').strip()


def build_sheet_url(sheet_id, gid=None, cell_range=None):
    url = f"https://docs.google.com/spreadsheets/d/{sheet_id}"
    if gid is None:
        return url
    url += f"/edit#gid={gid}"
    if cell_range:
        url += f"&range={cell_range}"
    return url


def _open_spreadsheet(sheet_id, cancellation_context=None):
    creds = get_creds(cancellation_context)
    if not creds:
        raise Exception("Google authentication failed")
    return gspread.authorize(creds).open_by_key(sheet_id)


def get_worksheet_url(sheet_id, target_type, cancellation_context=None):
    """URL of the target tab. Falls back to the spreadsheet root when the tab is not found."""
    sheet = _open_spreadsheet(sheet_id, cancellation_context)
    return build_sheet_url(sheet_id, find_worksheet_gid(sheet, target_type))


def update_search_cells_and_get_url(sheet_id, canonical_title, diff_name,
                                    is_inscribed=False, cancellation_context=None):
    """Write the search inputs (D3: title, C4: 'title [diff]') and return the Search tab URL."""
    sheet = _open_spreadsheet(sheet_id, cancellation_context)
    search_ws = find_worksheet(sheet, 'search')
    if search_ws is None:
        raise Exception("Could not find '검색 [Search]' tab in the sheet")

    sheet_title = to_sheet_title(canonical_title)
    diff = normalize_diff_name(diff_name, is_inscribed)
    search_ws.batch_update(
        [
            {'range': 'D3', 'values': [[sheet_title]]},
            {'range': 'C4', 'values': [[f"{sheet_title} [{diff}]"]]},
        ],
        value_input_option='RAW',
    )
    return build_sheet_url(sheet_id, search_ws.id, 'C4')


def _open_public_spreadsheet(sheet_id):
    """Open a link-shared (public) spreadsheet read-only with the API key.

    No user OAuth token is involved, so no spreadsheets.* scope is required and
    the song database can be built without a Google sign-in.
    """
    key, _, _ = _read_client_values()
    return gspread.api_key(key).open_by_key(sheet_id)


def _parse_sheet_float(val):
    if val is None or val == '':
        return None
    if isinstance(val, (int, float)) and not isinstance(val, bool):
        return float(val)
    try:
        clean = str(val).replace(',', '').replace('~', '').strip()
        if not clean:
            return None
        return float(clean)
    except Exception:
        return None


def _parse_sheet_int(val):
    if val is None or val == '':
        return None
    if isinstance(val, (int, float)) and not isinstance(val, bool):
        return int(val)
    try:
        clean = str(val).replace(',', '').replace('~', '').strip()
        if not clean:
            return None
        return int(float(clean))
    except Exception:
        return None


def _parse_sheet_bool(val):
    if val is None or val == '':
        return None
    if isinstance(val, bool):
        return int(val)
    s = str(val).strip().lower()
    if s == 'true':
        return 1
    if s == 'false':
        return 0
    return None


def fetch_sheet_songs() -> list[SheetSong]:
    """Fetch and merge chart rows from public ConsultantSheet tabs into SheetSong objects."""
    sheet = _open_public_spreadsheet(SPREADSHEET_ID)

    target_headers = {
        'level': '레벨',
        'bp': 'BP(M)',
        'perceived_bp': '체감 BP',
        's_bp': 'S-BP',
        'note_count': '노트수',
        'cut_200': '#200 컷',
        'ignore_chart': '⛔',
        'skill_issues': '⚠️',
        'hard_bpm': '⏪',
    }

    tabs = ['_bp_load', '_song_database', '_sbp_load']  # _bp_load first as canonical source

    merged_data = {}  # (lower_title, difficulty_int) -> {data}
    song_titles = {}  # lower_title -> first-encountered canonical title

    for tab_name in tabs:
        print(f"Processing sheet: {tab_name}")
        tab = sheet.worksheet(tab_name)
        all_values = tab.get_values(value_render_option='UNFORMATTED_VALUE')

        if not all_values:
            continue

        col_indices = {}
        header = all_values[0]  # first row of the table

        for col_idx, cell_val in enumerate(header):
            cell_val = str(cell_val).strip()
            for key, expected in target_headers.items():
                if key not in col_indices and cell_val == expected:
                    col_indices[key] = col_idx

        print(f"Columns: {col_indices}")

        for row in all_values[1:]:
            if not row:
                continue
            raw_name = str(row[0]).strip()
            try:
                title, difficulty_str = title_for_wiki(raw_name)
            except Exception:
                continue

            try:
                difficulty = Difficulty[difficulty_str].value
            except KeyError:
                print(f"Unknown difficulty: {difficulty_str} for song: {title}")
                continue

            lower_title = title.lower()
            if lower_title not in song_titles:
                song_titles[lower_title] = title

            norm_key = (lower_title, difficulty)
            if norm_key not in merged_data:
                merged_data[norm_key] = {
                    'title': song_titles[lower_title],
                    'difficulty': difficulty,
                    'is_inscribed': 0,
                    'level': None,
                    'bp': None,
                    'perceived_bp': None,
                    's_bp': None,
                    'note_count': None,
                    'cut_200': None,
                    'ignore_chart': None,
                    'skill_issues': None,
                    'hard_bpm': None,
                }

            entry = merged_data[norm_key]
            if difficulty_str == 'INS':
                entry['is_inscribed'] = 1
            for col_key, idx in col_indices.items():
                if idx < len(row):
                    cell_val = row[idx]
                    if cell_val is not None and (not isinstance(cell_val, str) or cell_val.strip() != ''):
                        entry[col_key] = cell_val

    print(f"Total unique charts combined: {len(merged_data)}")

    songs_by_lower: dict[str, SheetSong] = {}
    for (lower_title, difficulty), entry in merged_data.items():
        raw_level = entry['level']
        level = str(raw_level).strip() if raw_level is not None and str(raw_level).strip() != '' else None

        chart = SheetChart(
            difficulty=difficulty,
            level=level,
            bp=_parse_sheet_float(entry['bp']),
            perceived_bp=_parse_sheet_float(entry['perceived_bp']),
            s_bp=_parse_sheet_float(entry['s_bp']),
            note_count=_parse_sheet_int(entry['note_count']),
            cut_200=_parse_sheet_int(entry['cut_200']),
            ignore_chart=_parse_sheet_bool(entry['ignore_chart']),
            skill_issues=_parse_sheet_bool(entry['skill_issues']),
            hard_bpm=_parse_sheet_bool(entry['hard_bpm']),
            is_inscribed=entry['is_inscribed'],
        )

        song = songs_by_lower.get(lower_title)
        if song is None:
            song = SheetSong(title=song_titles[lower_title], charts={})
            songs_by_lower[lower_title] = song

        song.charts[difficulty] = chart

    return list(songs_by_lower.values())


def _extract_version_value(row, col_idx, cell_value, pattern):
    """
    라벨 셀 또는 우측 셀들에서 버전 문자열을 추출합니다.
    1. 라벨 셀 자체에 콜론/공백 뒤 버전이 인라인으로 기재된 경우 (예: "Current Version: 3.30b")
    2. 우측 셀을 순회하여 첫 번째 비어있지 않은 유효 셀 값 (셀 병합 대응)
    """
    # 1. 인라인 버전 검사
    match = pattern.search(cell_value)
    if match:
        remainder = cell_value[match.end():].strip()
        # 콜론(:), 하이픈(-), 물결(~) 등의 구분자가 앞에 있다면 제거
        remainder = re.sub(r'^[:\s\-~]+', '', remainder).strip()
        if remainder:
            return remainder

    # 2. 우측 셀 스캔 (셀 병합으로 바로 우측 셀이 빈 문자열일 수 있으므로 행 끝까지 탐색)
    for next_col in range(col_idx + 1, len(row)):
        val = row[next_col]
        if val is not None:
            val_str = str(val).strip()
            if val_str:
                return val_str

    return None


def parse_sheet_version_data(data):
    """
    2D 셀 데이터(A1:Z50 등)에서 Sheet 버전과 Arcaea 버전을 추출합니다.
    """
    sheet_ver = '?'
    arcaea_ver = '?'

    for row_idx, row in enumerate(data):
        for col_idx, cell_value in enumerate(row):
            if not isinstance(cell_value, str):
                continue

            # Check for Sheet Version
            if sheet_ver == '?' and SHEET_VER_PATTERN.search(cell_value):
                extracted = _extract_version_value(row, col_idx, cell_value, SHEET_VER_PATTERN)
                if extracted:
                    sheet_ver = extracted

            # Check for Arcaea Version
            if arcaea_ver == '?' and ARCAEA_VER_PATTERN.search(cell_value):
                extracted = _extract_version_value(row, col_idx, cell_value, ARCAEA_VER_PATTERN)
                if extracted:
                    arcaea_ver = extracted

        if sheet_ver != '?' and arcaea_ver != '?':
            break

    return {'sheet_ver': sheet_ver, 'arcaea_ver': arcaea_ver}


def get_sheet_version_info(sheet_id=None, cancellation_context=None):
    """
    Get version information from the bound Google Sheet's 'Main' tab.
    Looks for:
    - '현재 버전' / 'Current version' / '現在バージョン' -> Returns value in right cell
    - '대응 Arcaea 버전' / 'Arcaea's version' / 'Arcaeaバージョン' -> Returns value in right cell
    
    Returns: dict { 'sheet_ver': str, 'arcaea_ver': str, 'disconnected': bool (optional) }
    """
    if not sheet_id:
        sheet_id = _get_bound_sheet_id()
    
    if not sheet_id:
        return {'sheet_ver': '?', 'arcaea_ver': '?'}
    
    try:
        # Request non-interactive credentials (don't open browser automatically)
        creds = get_creds(cancellation_context, interactive=False)
        if not creds:
            # If creds is None in non-interactive mode, it means the token was
            # expired/revoked and has been cleared. Signal disconnection.
            return {'sheet_ver': '?', 'arcaea_ver': '?', 'disconnected': True}
        
        gc = gspread.authorize(creds)
        sheet = gc.open_by_key(sheet_id)
        
        main_tab = find_worksheet(sheet, 'main')
        if not main_tab:
            return {'sheet_ver': '?', 'arcaea_ver': '?'}
            
        # Read a reasonable chunk of data (e.g., A1:Z50) to find the labels
        # Labels are usually near the top
        data = main_tab.get('A1:Z50')
        return parse_sheet_version_data(data)
        
    except Exception as e:
        print(f"Error fetching sheet version info: {e}")
        return {'sheet_ver': '?', 'arcaea_ver': '?'}



# Regex to capture "Title [Difficulty]" format.
# e.g. "Remind the Souls (Short Version) [PRS]" -> "Remind the Souls (Short Version)", "PRS"
def title_for_wiki(name):
    match = re.match(r'^(.*) \[(.*)\]$', name)
    return match.group(1), match.group(2)

def get_creds(cancellation_context=None, interactive=True):
    key, idv, sec = _read_client_values()
    src = _build_oauth_source(idv, sec, key)
    
    creds = None
    token_data = None
    
    # Load token from account_connections.json
    try:
        gs_info = get_provider('google_sheet')
        if gs_info.get('connected', False) and 'token' in gs_info:
            token_data = gs_info['token'].copy()
            
            # Restore sensitive data from keyring
            token_data['token'] = get_secret('google_token') or ''
            token_data['refresh_token'] = get_secret('google_refresh_token') or ''
            
            # Restore required OAuth fields from CLIENT constant.
            token_data['client_secret'] = sec
            token_data['client_id'] = idv
            token_data.setdefault('token_uri', 'https://oauth2.googleapis.com/token')
            
            # Create Credentials object
            try:
                creds = Credentials.from_authorized_user_info(token_data, SCOPES)
            except Exception as e:
                print(f"Error creating credentials from saved token: {e}")
                creds = None
    except Exception as e:
        print(f"Error loading connections: {e}")
    
    if creds and creds.expired and creds.refresh_token:
        try:
            creds.refresh(Request())
            # Save refreshed token
            _save_google_credentials(creds)
        except Exception as e:
            print(f"Token refresh failed: {e}")
            # Clear the expired/revoked credentials so the app doesn't
            # keep retrying with a dead token on every startup.
            _clear_google_credentials()
            creds = None
    
    if not creds or not creds.valid:
        if not interactive:
            return None

        if cancellation_context and cancellation_context.is_cancelled():
             return None
             
        flow = InstalledAppFlow.from_client_config(src, SCOPES)
        # Use our custom cancellable flow
        creds = run_cancellable_flow(flow, cancellation_context)
        
        if creds:
            # Save credentials
            _save_google_credentials(creds)
    
    return creds

def _clear_google_credentials():
    """Clear expired/revoked Google credentials from account_connections.json and keyring.
    
    Called when token refresh fails (e.g. invalid_grant) to prevent the app from
    repeatedly attempting to use a dead token on every startup.
    Mirrors the behavior of SettingsHandler.disconnectGoogleSheet() by removing
    the entire google_sheet section and keyring tokens.
    """
    print("[GoogleAuth] Clearing expired credentials...")
    try:
        # Remove tokens from keyring
        try:
            delete_secret('google_token')
        except Exception:
            pass
        try:
            delete_secret('google_refresh_token')
        except Exception:
            pass
        
        remove_provider('google_sheet')
        print("[GoogleAuth] Expired credentials cleared.")
    except Exception as e:
        print(f"[GoogleAuth] Error clearing credentials: {e}")

def _save_google_credentials(creds):
    """Save Google credentials to account_connections.json."""
    print("[GoogleAuth] Saving credentials...")
    try:
        # Extract user email using Google API Client
        user_email = ''
        try:
            print("[GoogleAuth] Fetching user info via API...")
            headers = {'Authorization': f'Bearer {creds.token}'}
            response = requests.get('https://www.googleapis.com/oauth2/v2/userinfo', headers=headers, timeout=10)
            response.raise_for_status()
            user_info = response.json()
            user_email = user_info.get('email', '')
            print(f"[GoogleAuth] User email: {user_email}")
        except Exception as e:
            print(f"[GoogleAuth] Error extracting user email (non-critical): {e}")
        
        # Get token info
        token_info = json.loads(creds.to_json())
        
        # Save sensitive data to keyring
        print("[GoogleAuth] Saving to keyring...")
        if 'token' in token_info:
            try: set_secret('google_token', token_info['token'])
            except Exception as e: print(f"[GoogleAuth] Keyring error (token): {e}")
            token_info['token'] = ''
        if 'refresh_token' in token_info:
            try: set_secret('google_refresh_token', token_info['refresh_token'])
            except Exception as e: print(f"[GoogleAuth] Keyring error (refresh_token): {e}")
            token_info['refresh_token'] = ''
        # client_secret is available in client_secret.json; just blank it from token_info
        if 'client_secret' in token_info:
            token_info['client_secret'] = ''
        
        # Update google_sheet section (merge to preserve bound_sheet_id/name)
        import time
        gs_info = get_provider('google_sheet')
        gs_info.update({
            'connected': True,
            'connected_at': int(time.time()),
            'user_email': user_email,
            'token': token_info
        })
        set_provider('google_sheet', gs_info)
        print("[GoogleAuth] Credentials saved successfully.")
        
    except Exception as e:
        print(f"Error saving Google credentials: {e}")

class CancellationContext:
    def __init__(self):
        self._cancel_event = threading.Event()
        self._server = None
        self._shutdown_started = False
        
    def cancel(self):
        """Signal cancellation and shutdown the server if running."""
        print("[CancellationContext] Cancel requested")
        self._cancel_event.set()
        if self._server and not self._shutdown_started:
            self._shutdown_started = True

            def _shutdown_server():
                try:
                    print("[CancellationContext] Shutting down server...")
                    self._server.shutdown()
                    print("[CancellationContext] Server shutdown complete.")
                except Exception as e:
                    print(f"Error shutting down server: {e}")
                try:
                    self._server.server_close()
                except Exception as e:
                    print(f"Error closing server socket: {e}")

            shutdown_thread = threading.Thread(target=_shutdown_server, daemon=True)
            shutdown_thread.start()

    def set_server(self, server):
        self._server = server
        
    def is_cancelled(self):
        return self._cancel_event.is_set()

def run_cancellable_flow(flow, cancellation_context=None):
    """
    Run the OAuth flow using a local server that can be cancelled.
    Based on InstalledAppFlow.run_local_server but with cancellation support.
    """
    # Find a free port
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.bind(('localhost', 0))
    port = sock.getsockname()[1]
    sock.close()

    redirect_uri = f'http://localhost:{port}/'
    flow.redirect_uri = redirect_uri
    
    auth_url, _ = flow.authorization_url(prompt='consent')
    
    # Shared state for the WSGI app
    state = {'code': None, 'error': None}
    
    def simple_app(environ, start_response):
        """WSGI app to handle the redirect."""
        from urllib.parse import parse_qs
        
        if environ['PATH_INFO'] != '/':
            start_response('404 Not Found', [('Content-type', 'text/plain')])
            return [b'Not Found']

        query = parse_qs(environ['QUERY_STRING'])
        
        if 'code' in query:
            state['code'] = query['code'][0]
            start_response('200 OK', [('Content-type', 'text/html; charset=utf-8')])
            return [b'''
            <html>
                <head><title>Authentication Successful</title></head>
                <body style="font-family: sans-serif; text-align: center; display: flex; flex-direction: column; justify-content: center; align-items: center; height: 100vh; margin: 0;">
                    <h1 style="color: #4CAF50;">Authentication Successful!</h1>
                    <p>You can close this window and return to Arcaea Nap.</p>
                    <script>window.close()</script>
                </body>
            </html>
            ''']
        
        if 'error' in query:
            state['error'] = query['error'][0]
            start_response('200 OK', [('Content-type', 'text/plain')])
            return [f"Authentication error: {query['error'][0]}".encode('utf-8')]
            
        start_response('400 Bad Request', [('Content-type', 'text/plain')])
        return [b'No code found in request']

    # Create server
    server = wsgiref.simple_server.make_server('localhost', port, simple_app)
    
    if cancellation_context:
        cancellation_context.set_server(server)

    # Open browser
    print(f"Opening browser for OAuth: {auth_url}")
    webbrowser.open(auth_url)

    # Run server in a separate thread because serve_forever blocks
    print("[OAuth] Starting local server...")
    server_thread = threading.Thread(target=server.serve_forever)
    server_thread.daemon = True
    server_thread.start()
    
    # Main thread waits for code, error, or cancellation
    try:
        while state['code'] is None and state['error'] is None:
            if cancellation_context and cancellation_context.is_cancelled():
                print("OAuth flow cancelled by user.")
                # Server shutdown handles cleanup via cancellation_context.cancel() or below
                return None
            time.sleep(0.1)
    except KeyboardInterrupt:
        if cancellation_context:
            cancellation_context.cancel()
        return None
    finally:
        # Ensure server is shut down
        print("[OAuth] Stopping local server...")
        try:
             # Use a separate thread to shutdown to avoid stalling main thread if it blocks
            def _shutdown():
                 try: server.shutdown()
                 except: pass
                 try: server.server_close()
                 except: pass
            
            t = threading.Thread(target=_shutdown, daemon=True)
            t.start()
            t.join(timeout=2.0) # Wait max 2 seconds for shutdown
            if t.is_alive():
                 print("[OAuth] Server shutdown timed out (continuing).")
        except Exception as e:
            print(f"[OAuth] Server cleanup error: {e}")

        # server_thread.join(timeout=1.0) # We don't necessarily need to join it if we don't care

    if state['error']:
        print(f"[OAuth] Authentication failed from browser: {state['error']}")
        return None

    if state['code']:
        print("[OAuth] Code received, fetching token...")
        
        # Check cancellation before fetching token
        if cancellation_context and cancellation_context.is_cancelled():
            return None
            
        try:
            # Set timeout for token fetch
            socket.setdefaulttimeout(15) 
            flow.fetch_token(code=state['code'])
            print("[OAuth] Token fetched successfully.")
            return flow.credentials
        except Exception as e:
             print(f"[OAuth] Error fetching token: {e}")
             return None
        finally:
             socket.setdefaulttimeout(None)
             
    print("[OAuth] No code received.")
    return None

if __name__ == "__main__":
    fetch_sheet_songs()
