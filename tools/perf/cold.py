"""Drop the OS file cache before a launch (``tools.perf.run --cold``).

The purge lives in the app (``utils/cold_start.py``) so ``main.py --cold`` can use it too;
the one-time admin setup is described there.
"""
from utils.cold_start import ColdError, drop_caches  # noqa: F401
