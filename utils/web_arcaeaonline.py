from __future__ import annotations

from utils.configuration import config, get_cache_dir
from utils.disrupt import block_pointer_events, restore_pointer_events
from utils.song_db_builder import relink_songs_db
from utils.score_response_log import Observation, ScoreResponseLog
from repositories.score_repository import ScoreRepository, PlayCountRepository, PinRepository, CountModeCompletionRepository
from repositories.year_boundary_repository import PendingCount, YearBoundaryRepository
from services.year_boundary import (
    BoundaryWindow, ChartEvidence, classify_page, current_count_year, narrow, settle_pending,
    utc_year, window_at, window_of_year,
)
import contextlib
import sqlite3
import time
import os
import re
import base64
import threading
import sys
from typing import TYPE_CHECKING
# playwright (~0.13 s, many files on a cold start) is imported when a browser session starts, not when
# AnalysisHandler builds the analyzer at app start.
if TYPE_CHECKING:
    from playwright.sync_api import Page, Browser, BrowserContext
from utils.browser_utils import (
    apply_browser_window_theme,
    get_browser,
    get_context_theme_options,
)
from enum import IntEnum
from dataclasses import dataclass, field
from collections import deque
from typing import Dict, Optional, Set
from models.types import Difficulty
from services.connection_store import get_provider, set_provider
from services.keyring_store import get_secret, set_secret
from services.write_conflict_guard import mark_write_activity, clear_write_activity
from PyQt6.QtCore import QCoreApplication
from utils.app_language import fill_args

VUE_COMPONENT_SELECTOR = "#app > section > div:nth-child(3)"
LOGIN_COMPONENT_SELECTOR = ".button.login-button"
ARCAEAONLINE_DOMAIN = "arcaea.lowiro.com"
ALBUM_JACKET_SELECTOR = "img.album-jacket"

DIFFICULTY_NAMES = {0: 'pst', 1: 'prs', 2: 'ftr', 3: 'byd', 4: 'etr'}
# 메인 루프 펌핑 간격(ms). 다른 스레드 플래그 변경 감지 지연의 상한.
POLL_MS = 100


@dataclass
class AnalysisStatus:
    status: str = 'closed' # 'closed', 'login', 'analyzing', 'ready'
    pin_updates: Dict[int, int] = field(default_factory=dict) # Difficulty -> timestamp
    logs: deque = field(default_factory=lambda: deque(maxlen=50))
    is_running: bool = False


@dataclass
class PageScoreData:
    """한 페이지에서 추출된 스코어 데이터"""
    scores: list
    difficulty: int
    current_page: int
    total_page: int
    is_date_sorted: bool
    is_search: bool
    record_count: int


@dataclass
class CountModeState:
    """Play Count Analyze Mode 전용 상태. 기존 로직과 완전히 분리."""
    checked_pages: Dict[int, Set[int]] = field(default_factory=dict)
    total_pages: Dict[int, Optional[int]] = field(default_factory=dict)
    completed: Set[int] = field(default_factory=set)
    last_updated: Dict[int, str] = field(default_factory=dict)
    just_completed: Set[int] = field(default_factory=set)
    current: Optional[int] = None  # 이번 세션에서 가장 최근에 처리한 count-mode 페이지의 난이도

    def __post_init__(self):
        for d in Difficulty:
            if d not in self.checked_pages:
                self.checked_pages[d] = set()
            if d not in self.total_pages:
                self.total_pages[d] = None

    def reset_progress(self):
        """세션 리셋 시 진행도 초기화 (completed·last_updated는 보존, '방금 완료'와 현재 난이도는 이번 세션 한정)"""
        for d in self.checked_pages:
            self.checked_pages[d] = set()
            self.total_pages[d] = None
        self.just_completed.clear()
        self.current = None

    def reset_all(self):
        """모드 해제 시 전체 초기화"""
        self.reset_progress()
        self.completed.clear()
        self.last_updated.clear()
        self.just_completed.clear()

    def all_pages_checked(self, difficulty: int) -> bool:
        total = self.total_pages.get(difficulty)
        if not total:
            return False
        return set(range(1, total + 1)) <= self.checked_pages.get(difficulty, set())


class ThumbnailCollector:
    """Response 인터셉트를 통한 썸네일 수집기"""
    
    def __init__(self):
        self.cached_images: Dict[str, bytes] = {}
    
    def handle_response(self, response):
        """Response 이벤트 핸들러 - webassets 이미지를 캐싱"""
        try:
            url = response.url
            if "webassets.lowiro.com" in url and any(ext in url for ext in ['.jpg', '.png', '.webp']):
                filename = url.split('/')[-1].split('?')[0]
                # Response body를 동기적으로 가져옴
                try:
                    body = response.body()
                    self.cached_images[filename] = body
                except Exception:
                    pass  # Response body를 가져올 수 없는 경우 무시
        except Exception:
            pass
    
    def get_image(self, filename: str) -> Optional[bytes]:
        """캐싱된 이미지 데이터 반환"""
        return self.cached_images.get(filename)
    
    def clear(self):
        """캐시 초기화"""
        self.cached_images.clear()


class ArcaeaOnline:
    def __init__(self, dark_mode=False):
        self.status = AnalysisStatus()
        self.playwright = None
        self.browser: Optional[Browser] = None
        self.context: Optional[BrowserContext] = None
        self.page: Optional[Page] = None
        self.thumbnail_collector = ThumbnailCollector()
        self.score_responses = ScoreResponseLog()
        
        # Repository instances
        self._score_repo = ScoreRepository()
        self._play_count_repo = PlayCountRepository()
        self._count_completion_repo = CountModeCompletionRepository()
        self._pending_completions: Set[int] = set()  # 감지됐지만 아직 DB에 기록되지 않은 완료 난이도
        self._pin_repo = PinRepository()
        self._year_boundary_repo = YearBoundaryRepository()
        
        self.log_callback = None
        self.data_changed_callback = None  # Called when data is saved to DB or thumbnails are saved
        self.pin_changed_callback = None   # Called when pin data is updated
        self.status_changed_callback = None # Called when status changes
        self.session_reset_callback = None  # Called when session is auto-reset
        self.login_completed_callback = None  # Called when login is completed
        
        # State variables
        self.previous_user_data = None
        self.checked_page: Dict[int, Set[int]] = {}
        self.total_page: Dict[int, Optional[int]] = {}
        
        self.current_difficulty = None
        self.current_pageno = None
        self.current_sort = None
        self.current_search_text = ''
        self._difficulty_tag: Optional[str] = None
        
        # Network state flags
        self._is_api_fetching = False
        self._wake_event = threading.Event()
        self._theme_lock = threading.Lock()
        self._requested_dark_mode = bool(dark_mode)
        self._browser_dark_mode = None
        self._browser_page_dark_mode = None
        self._browser_window_dark_mode = None
        # 콘솔 이벤트 단일 진실 소스 (유실 방지: maxlen 없음)
        # append=디스패처 greenlet / popleft=메인 루프, 동일 OS 스레드 교대 실행이라 락 불필요
        self._console_events: deque = deque()

        # Session auto-reset detection
        self.scanned_pages: Dict[int, Dict[int, list]] = {}  # difficulty -> {page -> [time_played]}

        for difficulty in Difficulty:
            self.checked_page[difficulty] = set()
            self.total_page[difficulty] = None
            self.scanned_pages[difficulty] = {}

        # Play Count Analyze Mode 전용 상태
        self.count_mode = CountModeState()
        self._mode_toggle_pending = False
        self._pin_notify_pending = False
        self._scores_inserted: bool = False
        
        # Initialize pin_updates from database
        self._load_pin_updates_from_db()

    @property
    def db_path(self):
        return os.path.join(get_cache_dir(), 'user_scores.db')

    def _load_pin_updates_from_db(self):
        """Load pin update timestamps from database on startup."""
        try:
            if not os.path.exists(self.db_path):
                return
            
            with contextlib.closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
                cursor = conn.cursor()
                pin_updates = self._pin_repo.get_all_pin_updates(cursor)
                self.status.pin_updates.update(pin_updates)
        except Exception as e:
            print(f"Error loading pin updates from DB: {e}")

    def set_log_callback(self, callback):
        self.log_callback = callback
    
    def set_data_changed_callback(self, callback):
        self.data_changed_callback = callback
    
    def set_pin_changed_callback(self, callback):
        self.pin_changed_callback = callback
    
    def set_status_changed_callback(self, callback):
        self.status_changed_callback = callback
    
    def set_progress_changed_callback(self, callback):
        self.progress_changed_callback = callback
    
    def set_session_reset_callback(self, callback):
        self.session_reset_callback = callback
    
    def set_login_completed_callback(self, callback):
        self.login_completed_callback = callback

    def set_dark_mode(self, is_dark_mode: bool) -> None:
        """Request a browser color scheme update from another thread."""
        with self._theme_lock:
            self._requested_dark_mode = bool(is_dark_mode)
        self._wake_event.set()

    def _get_requested_dark_mode(self) -> bool:
        """Return the requested browser color scheme under the theme lock."""
        with self._theme_lock:
            return self._requested_dark_mode

    def initialize_browser(self, viewport: Dict[str, int]) -> None:
        """Start one themed Playwright browser session and create its page."""
        dark_mode = self._get_requested_dark_mode()
        self._browser_pid = None
        try:
            from playwright.sync_api import sync_playwright

            self.playwright = sync_playwright().start()
            self.browser = get_browser(
                self.playwright,
                headless=False,
                is_dark_mode=dark_mode,
            )
            self.context = self.browser.new_context(
                viewport=viewport,
                **get_context_theme_options(dark_mode),
            )
            if dark_mode:
                css_content = (
                    "html, body, #app, .player-site-content { background-color: #1e1e1e !important; background: #1e1e1e !important; color: #e0e0e0 !important; }\n"
                    ".loading-screen { background-color: #1e1e1e !important; }\n"
                    "#app > section > div:nth-child(3) > div.content > span { background: transparent !important; }\n"
                    ".banner.castle-banner, .castle-banner { background-color: rgba(0,0,0,0.4) !important; background-blend-mode: darken !important; filter: none !important; }\n"
                    ".castle-banner:after { background: linear-gradient(0deg, #1e1e1e 0%, rgba(30, 30, 30, 0.2) 60%, rgba(30, 30, 30, 0) 100%) !important; border: none !important; }\n"
                    "header .logo-arc, header .menu-hexagon { filter: none !important; opacity: 1 !important; }\n"
                    ".hexagon-title { background-color: #282828 !important; }\n"
                    "#app > section > div:nth-child(3) > div.content > span > div > div > img, .hexagon-title .line-title img, .page-playersite > img { filter: invert(0.95) brightness(1.3) !important; }\n"
                    "div.menu-friend > span:nth-child(2) > div svg path[fill=\"#FFFFFF\"], .btn-hexagon svg path[fill=\"#FFFFFF\"], .btn-hexagon svg path[fill=\"#ffffff\"], .btn-hexagon svg path[fill=\"#fff\"] { fill: #1e1e1e !important; }\n"
                    "div.menu-friend > span:nth-child(2) > div svg path[fill=\"#CCCCCC\"], .btn-hexagon svg path[fill=\"#CCCCCC\"], .btn-hexagon svg path[fill=\"#cccccc\"], .btn-hexagon svg path[fill=\"#ccc\"] { fill: #333333 !important; }\n"
                    "div.menu-friend > span:nth-child(2) > div span svg line, .btn-hexagon svg line { stroke: #e0e0e0 !important; }\n"
                    ".btn-hexagon, .btn-hexagon p, .btn-hexagon span, .btn-hexagon div { color: #e0e0e0 !important; }\n"
                    "#select-difficulty > div > div > div, .difficulty-diamond, .difficulty-selector { background: transparent !important; border: none !important; box-shadow: none !important; }\n"
                    ".difficulty-diamond:not(.active) img { filter: brightness(0.3) opacity(0.6) !important; }\n"
                    ".difficulty-diamond:not(.active) .label { color: #888888 !important; }\n"
                    ".difficulty-diamond.active .label { color: #ffffff !important; }\n"
                    ".card-container, .card, .content-bg-white { background-color: #1e1e1e !important; border: none !important; color: #e0e0e0 !important; }\n"
                    ".user, .main-card, .cardfriend { color: #e0e0e0 !important; }\n"
                    ".subhead, .subhead * { background-color: transparent !important; color: #444444 !important; text-shadow: none !important; }\n"
                    ".ao-dark-bg-fixed { background-image: none !important; background-color: transparent !important; filter: drop-shadow(0 3px 8px rgba(0,0,0,0.5)) !important; }\n"
                    ".ao-dark-bg-fixed::before { content: ''; position: absolute; top: 0; left: 0; right: 0; bottom: 0; background-image: var(--bg-img) !important; background-size: var(--bg-size) !important; background-position: var(--bg-pos) !important; background-repeat: var(--bg-rep) !important; filter: invert(0.88) brightness(1.2) hue-rotate(180deg) url(#ao-remove-shadow) !important; z-index: -1; pointer-events: none; border-radius: inherit; }\n"
                    ".profile-image .diamond { -webkit-mask-image: radial-gradient(closest-side, black 75%, transparent 100%); mask-image: radial-gradient(closest-side, black 75%, transparent 100%); }\n"
                    "div.album-data > div.score > div > div > div > div, .cleartype-diamond .content { background: transparent !important; border: none !important; }\n"
                    ".card .album-data .score { border-top: 1px solid #333333 !important; }\n"
                    "#app > section > div:nth-child(3) > div.content > div.list-card > div > img, .card-container .line, img.line { filter: invert(0.85) brightness(1.5) !important; opacity: 0.65 !important; }\n"
                    ".card .album-profile .album-art, .card .album-data.loading span.no-overflow, .card .album-data.loading .experince .ex-main { background-color: #2a2a2a !important; color: transparent !important; background-image: none !important; }\n"
                    ".search-box { background-color: #1e1e1e !important; border: none !important; border-bottom: 1px solid #444444 !important; border-radius: 0 !important; }\n"
                    ".search-box:focus-within { border-bottom-color: #e0e0e0 !important; }\n"
                    ".search-box input { color: #e0e0e0 !important; background: transparent !important; border: none !important; outline: none !important; }\n"
                    ".search-box input::placeholder { color: #777777 !important; transition: color 0.2s ease; }\n"
                    ".search-box input:focus::placeholder { color: #cccccc !important; }\n"
                    ".search-icon, .li-dropdown .button svg path { filter: invert(0.9) brightness(1.2) !important; }\n"
                    ".dropdown { background-color: #1e1e1e !important; color: #e0e0e0 !important; }\n"
                    ".dropdown .group-dropdown { background-color: #1e1e1e !important; color: #e0e0e0 !important; }\n"
                    ".dropdown .line { border-top: 1px solid #333333 !important; }\n"
                    ".li-dropdown { background-color: transparent !important; border-color: #333333 !important; color: #e0e0e0 !important; }\n"
                    ".mask, .modal-mask, .overlay-navigation { background-color: rgba(0, 0, 0, 0.65) !important; }\n"
                    "nav, nav.expand, nav .sidebar, .sidebar { background: #1e1e1e !important; color: #e0e0e0 !important; }\n"
                    ".link-sidebar, nav .sidebar .navlink a { color: #e0e0e0 !important; }\n"
                    ".link-sidebar img:not([alt='memories']):not([alt='logo-arc']):not([alt='subscription']) { filter: invert(0.9) brightness(1.2) !important; }\n"
                    "nav.expand .button, .sidebar .close { filter: invert(0.9) brightness(1.2) !important; }\n"
                    ".p-pure { color: #b17aff !important; }\n"
                    ".p-far { color: #ffb84d !important; }\n"
                    ".p-lost { color: #ff5588 !important; }\n"
                    "h1:not(.profile-banner__title), h2:not(.partner-character h2), h3:not(.sub-mult), h4, h5, h6, label, .header-ta label { color: #aaaaaa !important; }\n"
                    ".title .no-overflow, .artist .no-overflow, .count, .obtained { color: #ffffff !important; }\n"
                    "img.album-jacket { filter: none !important; opacity: 0.95; }\n"
                    "#app > section > div:nth-child(3) > footer, footer.footer { background-color: #1e1e1e !important; color: #888888 !important; border-top: 1px solid #2a2a2a !important; }\n"
                    "footer.footer .textlink, footer.footer span { color: #888888 !important; }\n"
                    "footer.footer a img { filter: brightness(0) invert(1) !important; }\n"
                    ".modal-container { background-color: #1e1e1e !important; color: #e0e0e0 !important; border: 1px solid #333333 !important; box-shadow: 0 4px 12px rgba(0,0,0,0.5) !important; }\n"
                    ".modal-header, .modal-action { border-color: #333333 !important; }\n"
                    ".modal-playersite { color: #e0e0e0 !important; }\n"
                    ".body-modal span { color: #aaaaaa !important; }\n"
                    ".input-modal-playersite { background-color: #2a2a2a !important; color: #e0e0e0 !important; border: 1px solid #444444 !important; }\n"
                    ".input-modal-playersite:focus { border-color: #888888 !important; outline: none !important; }\n"
                    ".modal-container .close { color: #888888 !important; text-shadow: none !important; }\n"
                    ".modal-container .close:hover { color: #ffffff !important; }\n"
                    ".modal-container .divider hr { border-color: #333333 !important; }\n"
                    ".cardfriend .numtext { color: #aaaaaa !important; }\n"
                    "img.remove { filter: invert(0.85) brightness(1.5) !important; opacity: 0.8 !important; }\n"
                    ".add-friends p { color: #e0e0e0 !important; }\n"
                    ".add-friends svg line { stroke: #e0e0e0 !important; }"
                )
                css_escaped = css_content.replace("\\", "\\\\").replace("`", "\\`")
                self.context.add_init_script(f"""
                    (() => {{
                        const cssText = `{css_escaped}`;
                        
                        const fixBackgrounds = () => {{
                            document.querySelectorAll('.main-card:not(.ao-dark-bg-fixed):not(.ao-dark-bg-skip), .default:not(.ao-dark-bg-fixed):not(.ao-dark-bg-skip), .cardfriend:not(.ao-dark-bg-fixed):not(.ao-dark-bg-skip), .user:not(.ao-dark-bg-fixed):not(.ao-dark-bg-skip), .btn-hexagon:not(.ao-dark-bg-fixed):not(.ao-dark-bg-skip)').forEach(el => {{
                                const comp = window.getComputedStyle(el);
                                const bgImg = comp.backgroundImage;
                                
                                let isWhite = false;
                                if (comp.backgroundColor === 'rgb(255, 255, 255)' || comp.backgroundColor === 'rgba(255, 255, 255, 1)') isWhite = true;
                                if (bgImg && bgImg.toLowerCase().includes('white')) isWhite = true;
                                
                                if (el.classList.contains('btn-hexagon') && !isWhite) {{
                                    el.classList.add('ao-dark-bg-skip');
                                    return;
                                }}
                                
                                if (bgImg && bgImg !== 'none') {{
                                    el.style.setProperty('--bg-img', bgImg);
                                    el.style.setProperty('--bg-size', comp.backgroundSize);
                                    el.style.setProperty('--bg-pos', comp.backgroundPosition);
                                    el.style.setProperty('--bg-rep', comp.backgroundRepeat);
                                    if (comp.position === 'static') el.style.setProperty('position', 'relative', 'important');
                                    if (comp.zIndex === 'auto') el.style.setProperty('z-index', '0', 'important');
                                    el.classList.add('ao-dark-bg-fixed');
                                }} else {{
                                    el.classList.add('ao-dark-bg-skip');
                                }}
                            }});
                            
                            document.querySelectorAll('img.mutual:not(.ao-dark-fixed)').forEach(img => {{
                                let src = img.getAttribute('src');
                                if (src && src.startsWith('data:image/svg+xml')) {{
                                    let newSrc = src.replace(/%23fff/gi, '%231e1e1e')
                                                    .replace(/%2334333e/gi, '%23e0e0e0')
                                                    .replace(/flood-opacity=&#39;0.161&#39;/g, "flood-opacity=&#39;0.5&#39;");
                                    img.setAttribute('src', newSrc);
                                }}
                                img.classList.add('ao-dark-fixed');
                            }});
                        }};

                        const injectStyle = () => {{
                            fixBackgrounds();
                            if (document.getElementById('arcaea-dark-theme')) return true;
                            const target = document.head || document.documentElement;
                            if (!target) return false;
                            
                            if (!document.getElementById('ao-remove-shadow-container')) {{
                                const div = document.createElement('div');
                                div.id = 'ao-remove-shadow-container';
                                div.innerHTML = `
                                    <svg width="0" height="0" style="position:absolute; width:0; height:0; pointer-events:none;">
                                      <filter id="ao-remove-shadow">
                                        <feComponentTransfer>
                                          <feFuncA type="linear" slope="4" intercept="-1.2"/>
                                        </feComponentTransfer>
                                      </filter>
                                    </svg>
                                `;
                                target.appendChild(div);
                            }}
                            
                            if (document.documentElement) {{
                                document.documentElement.style.setProperty('background-color', '#1e1e1e', 'important');
                            }}
                            
                            const style = document.createElement('style');
                            style.id = 'arcaea-dark-theme';
                            style.textContent = cssText;
                            target.appendChild(style);
                            return true;
                        }};
                        
                        if (!injectStyle()) {{
                            const observer = new MutationObserver((mutations, obs) => {{
                                fixBackgrounds();
                                if (injectStyle()) {{
                                    // Don't disconnect! Keep observing to fix backgrounds dynamically.
                                }}
                            }});
                            observer.observe(document, {{ childList: true, subtree: true }});
                        }} else {{
                            const observer = new MutationObserver(() => fixBackgrounds());
                            observer.observe(document, {{ childList: true, subtree: true }});
                        }}
                        
                        if (document.readyState === 'loading') {{
                            document.addEventListener('DOMContentLoaded', () => {{
                                injectStyle();
                            }});
                        }}
                    }})();
                """)
            
            # 기기/환경에 따른 잠재력 다이아몬드 소수점 렌더링 틀어짐(Baseline Skew) 전역 수정
            self.context.add_init_script("""
                (() => {
                    const cssText = `
                        .main-card .profile-image .diamond {
                            display: grid !important;
                            grid-auto-flow: column !important;
                            align-items: baseline !important;
                            align-content: center !important;
                            justify-content: center !important;
                        }
                        .main-card .profile-image .diamond span.fixed {
                            padding-top: 0 !important;
                        }
                    `;
                    const injectLayoutFix = () => {
                        if (document.getElementById('ao-layout-fix')) return true;
                        const target = document.head || document.documentElement;
                        if (!target) return false;
                        const style = document.createElement('style');
                        style.id = 'ao-layout-fix';
                        style.textContent = cssText;
                        target.appendChild(style);
                        return true;
                    };
                    if (!injectLayoutFix()) {
                        const observer = new MutationObserver(() => injectLayoutFix());
                        observer.observe(document, { childList: true, subtree: true });
                    }
                    if (document.readyState === 'loading') {
                        document.addEventListener('DOMContentLoaded', injectLayoutFix);
                    }
                })();
            """)
            self.page = self.context.new_page()
            self._browser_pid = self._detect_browser_pid()
            window_theme_applied = apply_browser_window_theme(
                self._browser_pid,
                dark_mode,
            )
        except Exception:
            for resource, close_method in (
                (self.page, "close"),
                (self.context, "close"),
                (self.browser, "close"),
                (self.playwright, "stop"),
            ):
                try:
                    if resource is not None:
                        getattr(resource, close_method)()
                except Exception:
                    pass

            self.page = None
            self.context = None
            self.browser = None
            self.playwright = None
            self._browser_pid = None
            self._browser_dark_mode = None
            self._browser_page_dark_mode = None
            self._browser_window_dark_mode = None
            raise

        self._browser_page_dark_mode = dark_mode
        self._browser_window_dark_mode = (
            dark_mode if window_theme_applied is not False else None
        )
        self._browser_dark_mode = (
            dark_mode
            if self._browser_window_dark_mode == dark_mode
            else None
        )

    def _apply_pending_browser_theme(self) -> None:
        """Browser theme is determined at launch time; runtime changes are disabled."""
        pass

    def set_play_count_mode(self, enabled: bool):
        """Play Count Analyze Mode 토글"""
        config['general']['analyze_mode'] = enabled
        self.count_mode.reset_all()
        self._pending_completions.clear()
        self.log(
            QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Play Count Analyze Mode: ON")
            if enabled
            else QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Play Count Analyze Mode: OFF"),
            with_tag=False,
        )

        # 분석 스레드 실행 중일 때만 플래그 설정 (브라우저가 켜져 있어야 리셋 가능)
        # 닫혀있다면 다음 start() 시 자연스럽게 새 세션으로 시작되므로 리셋 불필요
        if self.status.is_running and self.status.status not in ('closed',):
            self._mode_toggle_pending = True

        self.notify_progress_changed()

    @property
    def play_count_mode(self) -> bool:
        return config['general']['analyze_mode']
    
    def notify_data_changed(self):
        """Notify that data has been saved (DB records or thumbnails)"""
        if self.data_changed_callback:
            try:
                self.data_changed_callback()
            except Exception as e:
                self.log(f"Data changed callback error: {e}")
    
    def notify_pin_changed(self):
        """Notify that pin data has been updated"""
        if self.pin_changed_callback:
            try:
                self.pin_changed_callback()
            except Exception as e:
                self.log(f"Pin changed callback error: {e}")
    
    def notify_status_changed(self):
        """Notify that status has changed"""
        if self.status_changed_callback:
            try:
                self.status_changed_callback()
            except Exception as e:
                self.log(f"Status changed callback error: {e}")

    def notify_progress_changed(self):
        """Notify that progress data has changed"""
        if hasattr(self, 'progress_changed_callback') and self.progress_changed_callback:
            try:
                self.progress_changed_callback()
            except Exception as e:
                self.log(f"Progress changed callback error: {e}")

    def start(self):
        self._scores_inserted = False
        self.status.is_running = True
        self.status.status = 'login'
        self.notify_status_changed()
        mark_write_activity("user_scores_db", "analysis_session")
        
        lang = 'en'
        url = f'https://arcaea.lowiro.com/{lang}/profile/scores?page=1'
        
        try:
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Initializing browser..."))
            self.initialize_browser({'width': 600, 'height': 1000})
            
            # Inject UI event listeners (Vue.js Reactivity Watcher)
            self.page.add_init_script("""
                (() => {
                    if (window.hasArcaeaNapWatcher) return;
                    window.hasArcaeaNapWatcher = true;

                    const selector = "#app > section > div:nth-child(3)";
                    let currentVue = null;
                    let lastEmitSig = null;         // 직전 emit한 페이지 내용 서명(연속 동일내용 중복 emit 방지)

                    // 1. 클릭 및 인터랙션 즉시 감지 리스너 (캡처링 단계 적용)
                    const triggerClick = (e) => {
                        // 데이터 무관 클릭(album-profile의 no-active/up-arrow 등)이 유발하는
                        // 동일 내용 __AO_PAGE__는 아래 lastEmitSig 중복제거가 자동으로 억제한다.
                        let diff = e.target.closest('.difficulty-selector');
                        if (diff) {
                            const label = diff.querySelector('.label');
                            console.log("__AO_CLICK__|DIFF|" + (label ? label.textContent : ""));
                            return;
                        }
                        if (e.target.closest('.pagination-container')) {
                            // 자식 페이지 버튼이 아니라 컨테이너 자체(버튼 사이 여백)를 직접 클릭하면
                            // textContent가 모든 페이지번호의 연결이 되어 잘못된 PAGE 값을 만든다 → 무시.
                            if (e.target.matches('.pagination-container')) {
                                return;
                            }
                            const t = e.target.textContent.trim();
                            if (/^(\\d+|<|>)$/.test(t)) {   // 단일 페이지번호 또는 이전/다음 화살표만 허용
                                console.log("__AO_CLICK__|PAGE|" + t);
                            }
                            return;                          // 그 외(비매칭)는 조용히 무시
                        }
                        let sortBtn = e.target.closest('.group-dropdown .li-dropdown');
                        if (sortBtn) {
                            console.log("__AO_CLICK__|SORT|" + sortBtn.textContent.trim());
                            return;
                        }
                    };
                    document.addEventListener('click', triggerClick, true);
                    
                    // 2. Vue 데이터 갱신 완료 감시
                    setInterval(() => {
                        const el = document.querySelector(selector);
                        if (el && el.__vue__) {
                            if (el.__vue__ !== currentVue) {
                                currentVue = el.__vue__;
                                const vue = el.__vue__;

                                let notifyTimer = null;
                                const debouncedNotify = () => {
                                    if (notifyTimer) clearTimeout(notifyTimer);
                                    notifyTimer = setTimeout(() => {
                                        vue.$nextTick(() => {
                                            if (!vue.userScores || vue.userScores.length === 0) {
                                                console.log("__AO_DEBUG__: Empty userScores array detected. Ignoring.");
                                                return;
                                            }
                                            // 직전과 동일한 페이지 내용이면 중복 emit 억제.
                                            // (난이도 변경 시 SPA가 userScores를 동일 내용으로 2회 재할당해
                                            //  watcher가 같은 내용으로 두 번 fire하는 문제 대응. 난이도/페이지/
                                            //  정렬/검색/레코드가 바뀌면 서명이 달라져 정상 emit됨)
                                            const us = vue.userScores;
                                            const sort = vue.dropDownSelectedValue && vue.dropDownSelectedValue.value;
                                            const sig = vue.selectedDifficulty + ":" + vue.currentPage
                                                + ":" + (vue.searchTerm || "") + ":" + (sort || "")
                                                + ":" + us.length
                                                + ":" + (us[0] ? us[0].time_played : "")
                                                + ":" + (us[us.length - 1] ? us[us.length - 1].time_played : "");
                                            if (sig === lastEmitSig) {
                                                console.log("__AO_DEBUG__: Duplicate __AO_PAGE__ suppressed (same content).");
                                                return;
                                            }
                                            lastEmitSig = sig;
                                            console.log("__AO_PAGE__");
                                        });
                                    }, 50);
                                };

                                vue.$watch('userScores', debouncedNotify);
                            }
                        }
                    }, 200);
                })()
            """)
            
            # Response 인터셉트 설정 (썸네일 캐싱용)
            self.setup_browser_listeners()

            self.login(url)
            
            # Reset state
            self.previous_user_data = None
            self.checked_page = {}
            self.total_page = {}
            self.scanned_pages = {}

            for difficulty in Difficulty:
                self.checked_page[difficulty] = set()
                self.total_page[difficulty] = None
                self.scanned_pages[difficulty] = {}

            self.current_difficulty = None
            self.current_pageno = None
            self.current_sort = None
            self.current_search_text = ''
            self._difficulty_tag = None

            # 새 브라우저 세션 시작: 이전 세션의 플레이 횟수 진행·방금 완료·완료 기록 상태 초기화
            # (_pending_completions는 미커밋 재시도를 위해 유지)
            self.count_mode.reset_progress()
            self.count_mode.completed.clear()
            
            self.notify_progress_changed()
            _click_analyzing_since = None

            # 첫 페이지는 별도 reload 없이 처리한다. 로그인 직후(세션 복원 goto 또는
            # 수동 로그인 리다이렉트)에 로드되는 플레이기록 페이지에서 __AO_PAGE__가
            # 발생하며, 항상 켜진 _handle_console가 이를 deque에 캡처하므로 메인 루프가
            # 그대로 수신해 save_data로 첫 페이지를 저장한다.
            # (init 단계에서 reload를 두면, 로그인 로드의 초기 __AO_PAGE__ 발생 전에
            #  reload가 끼어들어 로드와 경합 → 첫 페이지가 간헐적으로 누락되는 문제가 있어 제거.)
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Waiting for first page data..."))

            while self.status.is_running and not self._browser_closed:
                try:
                    self._apply_pending_browser_theme()

                    # Play Count Mode 토글 감지 → 분석 스레드에서 안전하게 세션 리셋
                    if self._mode_toggle_pending:
                        self._mode_toggle_pending = False
                        reloaded = self._reset_analysis_session(
                            current_page=self.current_pageno,
                            msg=QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Play Count Analyze Mode changed. Session refreshed")
                        )
                        
                        # 이미 1페이지라서 새로고침이 발생하지 않았다면,
                        # 다음 루프가 곧바로 데이터를 분석할 수 있도록 가상의 이벤트를 큐에 주입
                        if not reloaded:
                            self._console_events.append("__AO_PAGE__")
                            
                        continue

                    # 콘솔 이벤트 대기(항상 켜진 핸들러가 deque에 적재 → 유실 없음).
                    # 클릭 분석 진행 중이면 더 길게(2초) 대기하되, 내부 펌핑은 POLL_MS마다 플래그 재확인.
                    wait_timeout = 2000 if _click_analyzing_since else POLL_MS
                    msg_text = self._wait_for_console(timeout_ms=wait_timeout)

                    if msg_text:
                        self.log(f"Console message received: {msg_text}", with_tag=False, debug=True)

                    if not msg_text or msg_text.startswith("__AO_DEBUG__"):
                        # __AO_CLICK__ 후 2초 이상 __AO_PAGE__ 없으면 ready로 복구
                        if _click_analyzing_since and time.time() - _click_analyzing_since > 2.0:
                            self.status.status = 'ready'
                            self.notify_status_changed()
                            restore_pointer_events(self.page)
                            _click_analyzing_since = None
                        continue

                    if msg_text.startswith("__AO_CLICK__"):
                        # 파이썬 내에서 동일 클릭 여부 판단 (Bypass)
                        if self._should_bypass_click(msg_text):
                            self.log("Identical click detected. Bypassing...", with_tag=False, debug=True)
                            continue

                        # 클릭 시점에 즉시 analyzing 전환 + 포인터 차단(분석 중 클릭 방지)
                        if self.status.status != 'analyzing':
                            self.status.status = 'analyzing'
                            self.notify_status_changed()
                            block_pointer_events(self.page)
                            self.log('User interaction detected.', with_tag=False, debug=True)
                            # 빌드 앱에 표시되는 로그는 AO_PAGE와 동일하게 'New page detected.'로 통일
                            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "New page detected."), with_tag=False)
                            _click_analyzing_since = time.time()
                        continue

                    elif msg_text == "__AO_PAGE__":
                        _click_analyzing_since = None
                        # 페이지 로드 완료 시점에 데이터 저장
                        try:
                            # analyzing 전환 시에만 차단(클릭 분기가 이미 차단한 경우 중복 차단 방지).
                            # 중복 차단 시 restore가 원상복구에 실패해 화면이 영구 차단될 수 있음.
                            if self.status.status != 'analyzing':
                                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "New page detected."), with_tag=False)
                                block_pointer_events(self.page)

                            self.status.status = 'analyzing'
                            self.notify_status_changed()

                            self.save_data()
                        except Exception as e:
                            if self._is_browser_closed_error(e):
                                break
                        finally:
                            try:
                                self.status.status = 'ready'
                                self.notify_status_changed()
                                restore_pointer_events(self.page)
                            except Exception:
                                pass

                        # Check if page is still alive
                        try:
                            self.page.title()
                        except Exception:
                            break

                except Exception as e:
                    # 브라우저 종료 감지
                    if self._is_browser_closed_error(e):
                        break
                    time.sleep(1.0)
                    continue

            # 이벤트 리스너로 종료 감지된 경우 로그 출력
            if self._browser_closed:
                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Browser closed by user."), with_tag=False)

        except Exception as e:
            if self._is_browser_closed_error(e):
                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Browser closed by user."), with_tag=False)
            else:
                self.log(f'Browser terminated: {type(e).__name__}; {e}', with_tag=False)
        finally:
            self.stop()
            self._relink_after_session()

    def _relink_after_session(self) -> None:
        """세션 중 신규 점수가 INSERT된 경우에만 오프라인 relink를 1회 실행한다."""
        if not getattr(self, "_scores_inserted", False):
            return
        try:
            if relink_songs_db():
                self.notify_data_changed()
        except Exception as e:
            msg = f"Relink after session failed: {e}"
            if hasattr(self, "status"):
                try:
                    self.log(msg, with_tag=False)
                except Exception:
                    print(msg)
            else:
                print(msg)
    
    def _wait_for_console(self, predicate=None, timeout_ms: int = 10000) -> Optional[str]:
        """deque(항상 켜진 핸들러가 채움)를 단일 진실 소스로, predicate 매칭 메시지를 반환.

        - predicate=None: 임의의 __AO_* 메시지 한 건 반환(스테디 루프용).
        - predicate 지정: 매칭 전까지 본 비매칭 메시지는 순서 보존하여 deque로 되돌림(유실 방지).
        - expect_console_message는 데이터 캡처가 아니라 '다음 콘솔 이벤트 도착 OR 짧은 타임아웃까지
          효율적으로 대기(저지연 깨우기)' 용도로만 쓴다. 반환값은 무시한다.
        반환: 매칭 메시지 text, 없으면 None.
        """
        deadline = time.time() + timeout_ms / 1000
        held = []  # predicate 비매칭 메시지 임시 보관(순서 보존)
        try:
            while self.status.is_running and not self._browser_closed:
                # 1) 이미 도착한 이벤트부터 소비 (틈새 방지: 핸들러가 채워둔 것)
                while self._console_events:
                    text = self._console_events.popleft()
                    if predicate is None or predicate(text):
                        return text
                    held.append(text)  # 비매칭 → 보관(이미 popleft됨 → 동일 패스 재방문 없음 → 무한루프 없음)

                remaining_ms = int((deadline - time.time()) * 1000)
                if remaining_ms <= 0:
                    return None

                # 2) 저지연 깨우기: 다음 콘솔 이벤트 또는 짧은 타임아웃까지 펌핑
                pump_ms = max(1, min(POLL_MS, remaining_ms))
                from playwright.sync_api import TimeoutError as PlaywrightTimeout

                try:
                    with self.page.expect_console_message(timeout=pump_ms):
                        pass
                except PlaywrightTimeout:
                    pass  # 타임아웃 → 루프 상단에서 플래그 재확인(반응성)
            return None
        finally:
            # 매칭/타임아웃/탈출 어느 경우든 보관분을 원래 순서대로 deque 앞으로 복구
            if held:
                self._console_events.extendleft(reversed(held))

    def _is_browser_closed_error(self, e: Exception) -> bool:
        """브라우저/페이지 종료 관련 예외인지 확인"""
        error_msg = str(e).lower()
        closed_indicators = [
            'target closed',
            'browser has been closed',
            'context has been closed', 
            'page has been closed',
            'target page, context or browser has been closed',
            'connection closed',
            'websocket',
        ]
        return any(indicator in error_msg for indicator in closed_indicators)

    def cancel(self):
        """Signal cancellation without closing resources (thread-safe)."""
        self.status.is_running = False
        self.status.status = 'closed'
        self.notify_status_changed()
        clear_write_activity("user_scores_db")
        self._wake_event.set()

    def stop(self):
        self.status.is_running = False
        self.status.status = 'closed'
        self.notify_status_changed()
        clear_write_activity("user_scores_db")
        self._wake_event.set()
        
        try:
            if self.page:
                self.page.close()
        except Exception:
            pass
        
        try:
            if self.context:
                self.context.close()
        except Exception:
            pass
        
        try:
            if self.browser:
                self.browser.close()
        except Exception:
            pass
        
        try:
            if self.playwright:
                self.playwright.stop()
        except Exception:
            pass
        
        self.page = None
        self.context = None
        self.browser = None
        self.playwright = None
        self._difficulty_tag = None
        self._browser_dark_mode = None
        self._browser_page_dark_mode = None
        self._browser_window_dark_mode = None

    def _detect_browser_pid(self):
        """Detect the running Playwright browser PID.

        Windows: sets a unique window-title marker, finds the OS window via
        EnumWindows, extracts the PID, then restores the original title.

        macOS: scans NSWorkspace.runningApplications() and matches against
        the PLAYWRIGHT_BROWSERS_PATH directory that browser_bootstrap.py sets.

        Other platforms: returns None (no-op).
        """
        if sys.platform == "win32":
            import ctypes
            import ctypes.wintypes
            import time as _time

            TITLE_MARKER = "ArcaeaNap_BrowserID"

            try:
                # 1. Set unique title marker
                self.page.evaluate(f"document.title = '{TITLE_MARKER}'")
                _time.sleep(0.3)  # Wait for window title to update

                # 2. Find window with the marker title
                user32 = ctypes.windll.user32
                EnumWindows = user32.EnumWindows
                GetWindowTextW = user32.GetWindowTextW
                GetWindowTextLengthW = user32.GetWindowTextLengthW
                GetWindowThreadProcessId = user32.GetWindowThreadProcessId
                IsWindowVisible = user32.IsWindowVisible

                WNDENUMPROC = ctypes.WINFUNCTYPE(
                    ctypes.wintypes.BOOL, ctypes.wintypes.HWND, ctypes.wintypes.LPARAM
                )

                found_pid = None

                def enum_callback(hwnd, lparam):
                    nonlocal found_pid
                    if IsWindowVisible(hwnd):
                        length = GetWindowTextLengthW(hwnd)
                        if length > 0:
                            buf = ctypes.create_unicode_buffer(length + 1)
                            GetWindowTextW(hwnd, buf, length + 1)
                            if TITLE_MARKER in buf.value:
                                proc_id = ctypes.wintypes.DWORD()
                                GetWindowThreadProcessId(hwnd, ctypes.byref(proc_id))
                                found_pid = proc_id.value
                                return False  # stop enumeration
                    return True  # continue

                EnumWindows(WNDENUMPROC(enum_callback), 0)

                # 3. Restore original title
                self.page.evaluate("document.title = ''")

                return found_pid

            except Exception as e:
                print(f"Failed to detect browser PID: {e}")
                return None

        elif sys.platform == "darwin":
            try:
                from AppKit import NSWorkspace
            except ImportError:
                print("[_detect_browser_pid] pyobjc(AppKit) not available; skipping (macOS).")
                return None

            try:
                browsers_dir = os.environ.get("PLAYWRIGHT_BROWSERS_PATH")

                for app in NSWorkspace.sharedWorkspace().runningApplications():
                    url = app.executableURL()
                    path = url.path() if url else None
                    if path is None:
                        continue
                    # Primary match: executable is inside PLAYWRIGHT_BROWSERS_PATH
                    if browsers_dir and path.startswith(browsers_dir):
                        return int(app.processIdentifier())
                    # Fallback: path contains "Chromium" and a playwright marker
                    if not browsers_dir and "Chromium" in path and (
                        ".local-browsers" in path or "playwright" in path
                    ):
                        return int(app.processIdentifier())

                return None

            except Exception as e:
                print(f"Failed to detect browser PID: {e}")
                return None

        else:
            return None

    def bring_to_front(self):
        """Bring the browser OS window to the foreground using cached PID.

        Windows: uses EnumWindows + SetForegroundWindow via ctypes.windll.
        macOS: uses NSRunningApplication.activateWithOptions_ via pyobjc/AppKit.
        Other platforms: no-op.
        """
        pid = getattr(self, '_browser_pid', None)
        if not pid:
            return

        if sys.platform == "win32":
            try:
                import ctypes
                import ctypes.wintypes

                user32 = ctypes.windll.user32
                EnumWindows = user32.EnumWindows
                GetWindowThreadProcessId = user32.GetWindowThreadProcessId
                IsWindowVisible = user32.IsWindowVisible
                SetForegroundWindow = user32.SetForegroundWindow
                ShowWindow = user32.ShowWindow
                SW_RESTORE = 9

                WNDENUMPROC = ctypes.WINFUNCTYPE(
                    ctypes.wintypes.BOOL, ctypes.wintypes.HWND, ctypes.wintypes.LPARAM
                )

                target_hwnd = None

                def enum_callback(hwnd, lparam):
                    nonlocal target_hwnd
                    if IsWindowVisible(hwnd):
                        proc_id = ctypes.wintypes.DWORD()
                        GetWindowThreadProcessId(hwnd, ctypes.byref(proc_id))
                        if proc_id.value == pid:
                            target_hwnd = hwnd
                            return False  # stop enumeration
                    return True  # continue

                EnumWindows(WNDENUMPROC(enum_callback), 0)

                if target_hwnd:
                    ShowWindow(target_hwnd, SW_RESTORE)
                    SetForegroundWindow(target_hwnd)
            except Exception as e:
                print(f"Failed to bring browser to front: {e}")

        elif sys.platform == "darwin":
            try:
                from AppKit import NSRunningApplication, NSApplicationActivateIgnoringOtherApps
                app = NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
                if app:
                    app.activateWithOptions_(NSApplicationActivateIgnoringOtherApps)
            except ImportError:
                print("[bring_to_front] pyobjc(AppKit) not available; skipping (macOS).")
            except Exception as e:
                print(f"Failed to bring browser to front: {e}")

        else:
            return

    
    def _on_browser_closed_event(self):
        self._browser_closed = True
        self._wake_event.set()

    def _handle_console(self, msg):
        """항상 켜진 콘솔 핸들러. 모든 __AO_* 메시지를 deque에 적재(유실 0의 단일 진실 소스)."""
        text = msg.text
        if (text.startswith("__AO_CLICK__")
                or text == "__AO_PAGE__"
                or text.startswith("__AO_DEBUG__")):
            self._console_events.append(text)
        if text.startswith("__AO_DEBUG__"):
            self.log(f"DEBUG: {text}", with_tag=False, debug=True)

    def setup_browser_listeners(self):
        """Set up browser event listeners for close detection and response interception."""
        if not self.page or not self.context or not self.browser:
             return

        self._browser_closed = False
        self.page.on("close", self._on_browser_closed_event)
        self.context.on("close", self._on_browser_closed_event)
        self.browser.on("disconnected", self._on_browser_closed_event)

        self.page.on("console", self._handle_console)

        # Response intercept
        self.page.on("response", self.thumbnail_collector.handle_response)
        self.page.on("response", self.score_responses.handle_response)
        
        # API Request tracking
        self.page.on("request", self._on_request)
        self.page.on("requestfinished", self._on_request_done)
        self.page.on("requestfailed", self._on_request_done)

    def _on_request(self, request):
        if "profile/scores" in request.url:
            self._is_api_fetching = True

    def _on_request_done(self, request):
        if "profile/scores" in request.url:
            self._is_api_fetching = False

    def login(self, url):        
        # Initialize browser closed flag if not set (needed for direct login calls)
        if not hasattr(self, '_browser_closed'):
            self._browser_closed = False

        login_exists = False
        login_cookies = []
        
        try:
            ao_info = get_provider('arcaea_online')
            if ao_info.get('connected', False) and isinstance(ao_info.get('cookies'), list):
                login_exists = True
                login_cookies = ao_info['cookies']
        except Exception as e:
            self.log(f'Error loading connections: {e}')
        
        if login_exists: # session load
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Loading saved login session..."))
            
            # Playwright 쿠키 형식으로 변환
            playwright_cookies = []
            for cookie in login_cookies:
                try:
                    pw_cookie = {
                        'name': cookie['name'],
                        'value': cookie['value'],
                        'domain': cookie['domain'],
                        'path': cookie.get('path', '/'),
                    }
                    
                    # Secure 쿠키 처리
                    if cookie.get('secure'):
                        pw_cookie['secure'] = True
                    
                    # SameSite 처리
                    same_site = cookie.get('sameSite', 'Lax')
                    if same_site in ['Strict', 'Lax', 'None']:
                        pw_cookie['sameSite'] = same_site
                    
                    # 민감한 쿠키는 keyring에서 가져오기
                    match cookie['name']:
                        case 'sid':
                            pw_cookie['value'] = get_secret('sid') or ''
                        case '__stripe_sid':
                            pw_cookie['value'] = get_secret('__stripe_sid') or ''
                        case '__stripe_mid':
                            pw_cookie['value'] = get_secret('__stripe_mid') or ''
                    
                    playwright_cookies.append(pw_cookie)
                except Exception as e:
                    self.log(f'Cookie format error: {e}')
            
            # 쿠키 추가
            self.context.add_cookies(playwright_cookies)
            
            self.page.goto(url)
            
            # Verify session
            try:
                def check_login():
                    # 로그인 버튼이 보이면 세션 만료
                    login_btns = self.page.locator(LOGIN_COMPONENT_SELECTOR)
                    if login_btns.count() > 0:
                        for i in range(login_btns.count()):
                            if login_btns.nth(i).is_visible():
                                return "expired"
                    
                    # Vue 컴포넌트가 보이면 로그인 성공
                    vue_comps = self.page.locator(VUE_COMPONENT_SELECTOR)
                    if vue_comps.count() > 0:
                        for i in range(vue_comps.count()):
                            if vue_comps.nth(i).is_visible():
                                return "verified"
                    
                    return None

                # 30초간 폴링
                start_time = time.time()
                result = None
                while time.time() - start_time < 30:
                    self._apply_pending_browser_theme()
                    result = check_login()
                    if result:
                        break
                    time.sleep(0.5)
                
                if result == "verified":
                    self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login session verified."))
                    # Update profile from Vue even on session load
                    self._update_profile_from_vue()
                else:
                    self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login session expired."))
                    login_exists = False

            except Exception:
                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login session verification timeout."))
                login_exists = False
            
        if not login_exists: # manual login
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Waiting for manual login..."))
            if ARCAEAONLINE_DOMAIN not in self.page.url:
                self.page.goto(url)

            # Polling instead of blocking wait to allow cancellation
            start_time = time.time()
            login_success = False
            while self.status.is_running and (time.time() - start_time < 300):
                 self._apply_pending_browser_theme()
                 if self._browser_closed: 
                      break
                 try:
                      # Use a short timeout suitable for polling loop check
                      # Note: is_visible is better than count for visibility check
                      if self.page.locator(VUE_COMPONENT_SELECTOR).count() > 0:
                           login_success = True
                           break
                 except:
                      pass
                 time.sleep(0.5)
            
            if not login_success:
                 if not self.status.is_running:
                      self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login cancelled."))
                 else:
                      self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login timeout."))
                 return
            
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login complete."))

            # Extract authUser and save login session (cookies + profile)
            auth_user = self._extract_auth_user()

            # save login session to account_connections.json
            LOGIN_COOKIE = {'sid', '__stripe_sid', '__stripe_mid'}
            SUB_COOKIE = {'_ga', 'ctrcode', 'lang'}
            COOKIE_ESSENTIAL_FIELDS = {'name', 'value', 'domain', 'path', 'expires', 'httpOnly', 'secure', 'sameSite'}
            
            # Playwright로 쿠키 가져오기
            all_cookies = self.context.cookies()
            cookies = []
            
            for cookie in all_cookies:
                if 'lowiro.com' not in cookie.get('domain', ''):
                    continue
                    
                if cookie['name'] in LOGIN_COOKIE:
                    set_secret(cookie['name'], cookie['value'])
                    cookie['value'] = ''
                elif not any(name in cookie['name'] for name in SUB_COOKIE):
                    continue
                
                cookies.append({k: v for k, v in cookie.items() if k in COOKIE_ESSENTIAL_FIELDS})
            
            # Update arcaea_online section
            ao_payload = {
                'connected': True,
                'connected_at': int(time.time()),
                'name': auth_user.get('name', ''),
                'user_id': auth_user.get('user_id', ''),
                'rating': auth_user.get('rating'),
                'join_date': auth_user.get('join_date'),
                'user_code': auth_user.get('user_code', ''),
                'cookies': cookies
            }
            try:
                set_provider('arcaea_online', ao_payload)
                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Login session saved."))
            except Exception as e:
                self.log(f"Failed to save login session: {e}")
            
            # Notify that login is completed (for updating settings/profile UI)
            if self.login_completed_callback:
                try:
                    self.login_completed_callback()
                except Exception as e:
                    self.log(f"Login completed callback error: {e}")

    def _extract_auth_user(self) -> dict:
        """Vue 컴포넌트에서 authUser 정보를 추출합니다."""
        auth_user = {}
        try:
            vue_element = self.page.locator(VUE_COMPONENT_SELECTOR)
            if vue_element.count() > 0:
                auth_user_data = self.page.evaluate("""(element) => {
                    var vue = element.__vue__;
                    var authUser = vue.authUser;
                    return {
                        name: authUser.name || '',
                        user_id: authUser.user_id || '',
                        rating: authUser.rating || null,
                        join_date: authUser.join_date || null,
                        user_code: authUser.user_code || ''
                    };
                }""", vue_element.nth(0).element_handle())
                auth_user = auth_user_data or {}
        except Exception as e:
            self.log(f'Could not extract authUser: {e}')
        return auth_user

    def _update_profile_from_vue(self):
        """Vue에서 최신 프로필 데이터를 추출하여 account_connections.json의 프로필 필드만 갱신합니다.
        
        cookies 등 기존 세션 데이터는 유지하고, name/user_id/rating/join_date/user_code만 업데이트합니다.
        """
        auth_user = self._extract_auth_user()
        if not auth_user:
            return
        
        try:
            ao_info = get_provider('arcaea_online')
            
            # 프로필 필드만 업데이트 (cookies, connected, connected_at 등은 유지)
            ao_info['name'] = auth_user.get('name', '')
            ao_info['user_id'] = auth_user.get('user_id', '')
            ao_info['rating'] = auth_user.get('rating')
            ao_info['join_date'] = auth_user.get('join_date')
            ao_info['user_code'] = auth_user.get('user_code', '')
            
            set_provider('arcaea_online', ao_info)
            
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Profile data updated."))
            
            # Notify UI to refresh profile
            if self.login_completed_callback:
                try:
                    self.login_completed_callback()
                except Exception as e:
                    self.log(f"Login completed callback error: {e}")
        except Exception as e:
            self.log(f"Error updating profile: {e}")

    def _should_bypass_click(self, click_payload: str) -> bool:
        """
        __AO_CLICK__|타입|값 형태의 페이로드를 분석하여 동일 요소 클릭인지 판별합니다.
        동일하다면 불필요한 이벤트이므로 Bypass하기 위해 True 반환.
        """
        parts = click_payload.split('|')
        if len(parts) >= 3:
            click_type = parts[1]
            click_val = parts[2]
            
            if click_type == "DIFF" and click_val == self.current_difficulty:
                return True
            if click_type == "PAGE" and click_val == self.current_pageno:
                return True
            if click_type == "SORT" and self.current_sort:
                if click_val.lower() in self.current_sort.lower():
                    return True
                
        return False

    def _sync_dom_state(self):
        try:
            if not self.page or self.page.is_closed(): return
            self.current_difficulty = self.page.locator(".difficulty-selector.active .label").text_content()
            self.current_pageno = self.page.locator('.selected.no-select').text_content()
            self.current_sort = self.page.locator('div.dropdown > div > span:nth-child(1)').text_content()
            self.current_search_text = self.page.locator('div.search-box > input[type=text]').input_value()
        except Exception:
            pass

    def save_data(self):
        """
        페이지 데이터를 DB에 저장하는 메인 진입점.
        
        Vue 컴포넌트에서 데이터 추출 → 페이지 진행 상태 업데이트 → DB 저장 → 썸네일 저장
        """
        # 1. 페이지 데이터 추출
        page_data = self._extract_page_data()
        if not page_data:
            return
        
        # Session integrity check (date-sorted, non-search only)
        if not page_data.is_search and page_data.is_date_sorted:
            if self._check_session_integrity(page_data):
                return  # 리로드 발생 → start() 루프가 리로드된 페이지를 다시 처리
        
        difficulty = page_data.difficulty
        self._difficulty_tag = Difficulty(difficulty).name
        
        # 2. 페이지 진행 상태 업데이트 (날짜순 정렬 + 검색 아닐 때만)
        if not page_data.is_search and page_data.is_date_sorted:
            self.checked_page[difficulty].add(page_data.current_page)
            
            pin_id = self.get_pin_id(difficulty)
            if pin_id:
                with contextlib.closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
                    cursor = conn.cursor()
                    self._check_pin_in_page(cursor, pin_id, page_data)
            else:
                self.total_page[difficulty] = page_data.total_page

            # Play Count Analyze Mode: 별도 상태로 진행도 추적
            if self.play_count_mode:
                self.count_mode.current = difficulty
                self.count_mode.checked_pages[difficulty].add(page_data.current_page)
                self.count_mode.total_pages[difficulty] = page_data.total_page
                if self.count_mode.all_pages_checked(difficulty):
                    if difficulty not in self.count_mode.completed:
                        self._pending_completions.add(difficulty)
                        self.count_mode.just_completed.add(difficulty)
                    self.count_mode.completed.add(difficulty)
        
        self.notify_progress_changed()
        
        # 3. DB 저장
        # 횟수가 어느 해 것인지는 저장 시각이 아니라 이 페이지의 응답을 받은 시각으로 정한다.
        observation = self.score_responses.observe(page_data.scores, int(time.time() * 1000))
        
        mark_write_activity("user_scores_db", "analysis_save")
        with contextlib.closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
            cursor = conn.cursor()
            self._pin_notify_pending = False
            
            try:
                # 테이블 생성
                self._score_repo.ensure_tables(cursor)
                
                # 연간 리셋 전후 판정 (새 값을 쓰기 전의 DB와 비교한다)
                verdicts = {}
                window = window_at(observation.at)
                if window:
                    verdict = classify_page(self._page_evidence(cursor, page_data.scores, window), window)
                    verdicts[observation.at] = verdict
                    bounds = self._year_boundary_repo.get_bounds(cursor, window.year)
                    narrowed = narrow(bounds, verdict, observation.at, observation.exact)
                    if narrowed != bounds:
                        self._year_boundary_repo.save_bounds(cursor, window.year, narrowed)

                # INSERT 데이터 준비
                score_inserts, count_updates, pending_counts = self._prepare_inserts(
                    cursor, page_data.scores, difficulty, observation
                )
                
                # INSERT 실행
                self._score_repo.insert_scores(cursor, score_inserts)
                self._play_count_repo.upsert_counts(cursor, count_updates)
                self._year_boundary_repo.add_pending(cursor, pending_counts)
                settle_pending(cursor, verdicts)

                # Play Count Analyze Mode: 마지막 갱신 곡과 완료 기록
                had_pending = False
                last_updated_changed = False
                if self.play_count_mode:
                    observed_year = utc_year(observation.at)
                    counted = {upd[0] for upd in count_updates if upd[2] == observed_year}
                    counted.update(p.arcaea_id for p in pending_counts if p.server_count > 0)
                    for item in reversed(page_data.scores):
                        if item.get('song_id') in counted:
                            if self.count_mode.last_updated.get(difficulty) != item['song_id']:
                                self.count_mode.last_updated[difficulty] = item['song_id']
                                last_updated_changed = True
                            break
                    if self._pending_completions:
                        had_pending = True
                        completed_at_ms = int(time.time() * 1000)
                        count_year = current_count_year(cursor, completed_at_ms)
                        for pending_diff in sorted(self._pending_completions):
                            self._count_completion_repo.record(
                                cursor, pending_diff, completed_at_ms, count_year)
                
                # 전체 페이지 완료 시 Pin 업데이트
                if self.all_pages_checked(difficulty):
                    recent_id = self._score_repo.get_latest_score_id(cursor, difficulty)
                    
                    # 현재 Pin과 다를 때만 로그 (스팸 방지), 하지만 updated_at은 항상 갱신
                    try:
                        current_pin_id = self._pin_repo.get_pin(cursor, difficulty)
                    except Exception:
                        current_pin_id = None
                    
                    # Always update pin to refresh updated_at timestamp
                    self.save_pin_id(difficulty, recent_id, cursor)
                    
                    if recent_id != current_pin_id:
                        self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Synchronization status updated"))
                    
                    self.rise_all_saved_flag(difficulty)
                
                conn.commit()
                # 커밋 성공 후에만 대기 중인 완료를 비우고, 커밋된 완료/갱신 썸네일을 UI·RecapHandler에 알린다
                if self.play_count_mode:
                    self._pending_completions.clear()
                    if had_pending or last_updated_changed:
                        self.notify_progress_changed()

                if self._pin_notify_pending:
                    self._pin_notify_pending = False
                    self.notify_pin_changed()

                if len(score_inserts) > 0:
                    self._scores_inserted = True
                    self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Saved %1 records."), len(score_inserts)))
                    self.notify_data_changed()
                else:
                    if len(count_updates) > 0 or len(pending_counts) > 0 or had_pending:
                        self.notify_data_changed()

                    self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "No new records."))
                    
            except Exception as e:
                # 예외를 여기서 삼키므로, 되돌리지 않으면 바깥 with conn이 일부만 저장된 내용을 커밋한다.
                conn.rollback()
                self._pin_notify_pending = False
                self.log(f"Save failed: {e}")
                import traceback
                traceback.print_exc()
            finally:
                # 썸네일 다운로드 (DB 저장과 별개로 수행)
                try:
                    self.save_thumbnails(page_data.scores, difficulty)
                except Exception as e:
                    self.log(f"Thumbnail save error: {e}")
                    import traceback
                    traceback.print_exc()


    def _extract_page_data(self) -> Optional[PageScoreData]:
        """
        Vue 컴포넌트에서 스코어 데이터를 추출합니다.
        
        Returns:
            PageScoreData 또는 None (데이터 없음/중복시)
        """
        target_element = None
        try:
            target_element = self.page.wait_for_selector(VUE_COMPONENT_SELECTOR, timeout=1000)
        except Exception:
            pass
            
        if not target_element:
            return None
        
        user_data = None
        while self.status.is_running:
            try:
                user_data = self.page.evaluate("""(element) => {
                    var vue = element.__vue__;
                    return {
                        userScores: vue.userScores,
                        dropDownSelectedValue: vue.dropDownSelectedValue,
                        searchTerm: vue.searchTerm,
                        currentPage: vue.currentPage,
                        selectedDifficulty: vue.selectedDifficulty,
                        totalPage: vue.totalPage,
                        count: vue.count
                    };
                }""", target_element)
                break
            except Exception:
                time.sleep(0.5)
                continue
        
        if user_data == self.previous_user_data:
            return None
        
        self.previous_user_data = user_data
        self._sync_dom_state()
        
        user_scores = user_data.get('userScores') if user_data else None
        if not user_scores or len(user_scores) == 0:
            self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Page is empty."))
            self.status.status = 'ready'
            self.notify_status_changed()
            return None
        
        return PageScoreData(
            scores=user_scores,
            difficulty=int(user_data['selectedDifficulty']),
            current_page=user_data['currentPage'],
            total_page=user_data['totalPage'],
            is_date_sorted=user_data['dropDownSelectedValue']['value'] == 'date',
            is_search=user_data['searchTerm'] != '',
            record_count=user_data['count']
        )

    def _check_pin_in_page(self, cursor: sqlite3.Cursor, pin_id: int, 
                            page_data: PageScoreData) -> None:
        """
        현재 페이지에서 Pin 곡을 검색해, 존재할 경우 마지막 페이지로 선정, 신규 기록으로 덮어씌워진 경우 Pin을 재선정합니다.
        
        Args:
            cursor: DB 커서
            pin_id: 현재 Pin의 score ID
            page_data: 페이지 스코어 데이터
        """
        pin_record = self._score_repo.get_score_by_id(cursor, pin_id)
        if not pin_record:
            return
        
        pinned_song_id = pin_record.arcaea_id
        pinned_time = pin_record.time_played
        
        for item in page_data.scores:
            if item.get('song_id') != pinned_song_id:
                continue
            
            item_time = item.get('time_played')
            if item_time == pinned_time:
                # Pin 발견 - 이 페이지가 새 데이터의 마지막 페이지
                self.total_page[page_data.difficulty] = page_data.current_page
                self.log(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Found last page of new data."))
            else:
                # 같은 곡의 더 최신 기록 존재 → Pin 재선정 필요
                self._find_new_stable_pin(cursor, page_data.difficulty, 
                                           pinned_time, page_data.scores)

    def _check_session_integrity(self, page_data: PageScoreData) -> bool:
        """
        세션 무결성 검사: 중복 레코드 또는 페이지 내용 변경 감지 시 세션 리셋.
        
        Returns:
            True if session was reset (caller should abort save_data)
        """
        difficulty = page_data.difficulty
        page = page_data.current_page
        current_times = [s.get('time_played') for s in page_data.scores]

        # 1) 페이지 재방문 → 스냅샷 비교
        if page in self.scanned_pages[difficulty]:
            if self.scanned_pages[difficulty][page] != current_times:
                self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Session reset: Page %1 content changed on revisit."), page), with_tag=False)
                reloaded = self._reset_analysis_session(current_page=page)
                self.scanned_pages[difficulty][page] = current_times
                return reloaded
            return False  # 동일 내용이면 중복 체크 불필요

        # 2) 순방향 중복 감지 — 다른 페이지에 같은 time_played가 있는지
        all_scanned = set()
        for p, times in self.scanned_pages[difficulty].items():
            all_scanned.update(times)

        for tp in current_times:
            if tp in all_scanned:
                self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Session reset: Already scanned record detected on page %1."), page), with_tag=False)
                reloaded = self._reset_analysis_session(current_page=page)
                self.scanned_pages[difficulty][page] = current_times
                return reloaded

        # 정상 — 스냅샷 저장
        self.scanned_pages[difficulty][page] = current_times
        return False

    def _reset_analysis_session(self, current_page: int = None,
                              msg: Optional[str] = None) -> bool:
        """세션 무결성 위반 시 세션 리셋. 리로드 발생 시 True 반환."""
        if msg is None:
            msg = QCoreApplication.translate("ArcaeaOnlineAnalyzer", "New play record detected. Session refreshed")
        # 스캔 추적 초기화
        self.previous_user_data = None
        for difficulty in Difficulty:
            self.checked_page[difficulty] = set()
            self.total_page[difficulty] = None
            self.scanned_pages[difficulty] = {}

        # Play Count Analyze Mode: 진행도 리셋 (completed는 보존)
        self.count_mode.reset_progress()

        # 1페이지로 이동 (이미 1페이지면 스킵)
        reloaded = False
        if current_page is None or str(current_page) != '1':
            try:
                current_url = self.page.url
                page1_url = re.sub(r'page=\d+', 'page=1', current_url)

                self._console_events.clear()  # 네비게이션 직전 stale 이벤트 제거(경합 방지)
                self.page.goto(page1_url)

                reloaded = True
                # 이동한 페이지를 새 페이지로 감지하도록 초기화
                self.current_pageno = None
                self.current_difficulty = None
                self.current_sort = None
                self.current_search_text = ''
            except Exception:
                pass

        self.notify_progress_changed()

        if msg:
            self.log(msg, with_tag=False)
            if self.session_reset_callback:
                try:
                    self.session_reset_callback(msg)
                except Exception:
                    pass

        return reloaded

    def _find_new_stable_pin(self, cursor: sqlite3.Cursor, difficulty: int,
                              start_time: int, page_items: list):
        """
        기존 Pin이 무효화되었을 때 새로운 안정적인 Pin을 찾습니다.
        
        조건:
        1. 기존 Pin보다 이전(older) 기록이어야 함
        2. 해당 곡의 동일 난이도 내 가장 최신 기록이어야 함
        3. 현재 페이지에 더 최신 기록이 없어야 함
        
        Args:
            cursor: DB 커서
            difficulty: 난이도
            start_time: 탐색 시작 시간 (기존 Pin의 time_played)
            page_items: 현재 페이지의 스코어 아이템들
        """
        search_time = start_time
        
        while True:
            # 조건1: start_time보다 이전인 가장 최신 레코드
            candidate = self._score_repo.find_next_older_score(cursor, difficulty, search_time)
            
            if not candidate:
                # 더 이상 후보 없음 → Pin을 None으로 설정
                self.save_pin_id(difficulty, None, cursor)
                return
            
            c_id, c_song_id, c_time = candidate
            search_time = c_time  # 다음 반복을 위해 커서 이동
            
            # 조건3: 현재 페이지에 이 곡의 더 최신 기록이 있는지 확인
            has_newer_in_page = any(
                item.get('song_id') == c_song_id and item.get('time_played', 0) > c_time
                for item in page_items
            )
            if has_newer_in_page:
                continue
            
            # 조건2: DB에 이 곡의 더 최신 기록이 있는지 확인
            if self._score_repo.has_newer_score_for_song(cursor, c_song_id, difficulty, c_time):
                continue
            
            # 모든 조건 충족 → 새 Pin으로 선정
            self.save_pin_id(difficulty, c_id, cursor)
            return

    def _page_evidence(self, cursor: sqlite3.Cursor, items: list,
                       window: BoundaryWindow) -> list[ChartEvidence]:
        """페이지의 각 채보를 DB의 이전 해 값과 나란히 놓는다 (리셋 전후 판정용)."""
        previous_year = window.year - 1
        previous_year_start = window_of_year(previous_year).hold_end
        charts = []
        for item in items:
            song_id, diff_val = item.get('song_id'), item.get('difficulty')
            # play_count는 계정을 구분하지 않고, 작년 경계에 다른 해 값이 들어갔을 수 있다.
            # 같은 계정의 스코어뿐이고 그 뒤에 친 스코어가 있을 때만 이전 해 값을 믿는다.
            cursor.execute(
                '''SELECT COUNT(*), SUM(user_id IS ?), MAX(time_played)
                   FROM scores WHERE arcaea_id = ? AND difficulty = ?''',
                (item.get('user_id'), song_id, diff_val)
            )
            total, same_user, last_played = cursor.fetchone()
            charts.append(ChartEvidence(
                time_played=item.get('time_played') or 0,
                server_count=item.get('yearly_play_count'),
                has_count_field='yearly_play_count' in item,
                prev_count=self._play_count_repo.get_yearly_count(cursor, song_id, diff_val, previous_year) or 0,
                comparable=bool(total) and same_user == total and (last_played or 0) >= previous_year_start,
            ))
        return charts

    def _prepare_inserts(self, cursor: sqlite3.Cursor, items: list, difficulty: int,
                          observation: Observation) -> tuple[list, list, list[PendingCount]]:
        """
        INSERT할 스코어 및 플레이카운트 데이터를 준비합니다.
        
        Args:
            cursor: user_scores.db 커서
            items: 스코어 아이템 리스트
            difficulty: 난이도
            observation: 이 페이지의 응답을 받은 시각
            
        Returns:
            (score_inserts, count_updates, pending_counts) 튜플.
            연간 리셋 무렵의 값은 count_updates 대신 pending_counts로 가고 settle_pending이 연도를 정한다.
        """
        score_inserts = []
        count_updates = []
        pending_counts = []
        current_year = utc_year(observation.at)
        observed_window = window_at(observation.at)

        for item in items:
            diff_val = item.get('difficulty')
            ao_song_id = item.get('song_id')
            time_played = item.get('time_played')

            # 타이틀 추출
            title_obj = item.get('title')
            if isinstance(title_obj, dict):
                title_en = title_obj.get('en', '')
                title_jp = title_obj.get('ja', '')
            else:
                title_en = str(title_obj) if title_obj else ''
                title_jp = ''

            ao_artist = item.get('artist') or ''

            # 중복 체크
            is_existing = self._score_repo.score_exists(cursor, ao_song_id, diff_val, time_played)
            if is_existing:
                # Play Count Analyze Mode: 기존 기록이어도 play count 최신화
                if self.play_count_mode:
                    yearly_play_count = item.get('yearly_play_count') or 0
                    if yearly_play_count > 0:
                        if observed_window:
                            pending_counts.append(PendingCount(
                                ao_song_id, diff_val, observed_window.year, observation.at,
                                observation.exact, yearly_play_count, None))
                        else:
                            count_updates.append((ao_song_id, diff_val, current_year, yearly_play_count, yearly_play_count))
                continue

            yearly_play_index = 0
            yearly_play_count = item.get('yearly_play_count') or 0

            score_year = utc_year(time_played)
            window = observed_window or window_at(time_played)
            # 경계보다 앞선 해에 친 것이 분명한 스코어는 순번을 바로 정하고, 서버 값만 보류한다.
            index_pending = window is not None and score_year >= window.year - 1

            if window is None:
                # 현재 연도 플레이 카운트 업데이트 (스코어 연도와 무관)
                if yearly_play_count > 0:
                    count_updates.append((ao_song_id, diff_val, current_year, yearly_play_count, yearly_play_count))
            elif index_pending or yearly_play_count > 0:
                pending_counts.append(PendingCount(
                    ao_song_id, diff_val, window.year, observation.at, observation.exact,
                    yearly_play_count, time_played if index_pending else None))

            if index_pending:
                pass  # 순번 0으로 넣고 settle_pending이 채운다
            elif score_year == current_year:
                yearly_play_index = yearly_play_count
            else:
                # 과거 스코어 → DB에서 해당 연도 카운트 조회 후 +1
                current_db_count = self._play_count_repo.get_yearly_count(
                    cursor, ao_song_id, diff_val, score_year
                )
                yearly_play_index = current_db_count + 1

                # 해당 연도 플레이 카운트 업데이트
                count_updates.append((ao_song_id, diff_val, score_year, yearly_play_index, yearly_play_index))

            row = (
                ao_song_id,
                diff_val,
                item.get('score'),
                item.get('shiny_perfect_count'),
                item.get('perfect_count'),
                item.get('near_count'),
                item.get('miss_count'),
                item.get('health'),
                item.get('modifier'),
                time_played,
                item.get('clear_type'),
                item.get('best_clear_type'),
                title_en,
                title_jp,
                ao_artist,
                item.get('user_id'),
                yearly_play_index,
                item.get('score_below_max')
            )
            score_inserts.append(row)

        return score_inserts, count_updates, pending_counts

    def save_thumbnails(self, user_scores_data: list, difficulty: int):
        """
        현재 페이지의 썸네일 이미지를 저장
        파일명 형식: {song_id}_{difficulty}.jpg
        Response 인터셉트 방식으로 캐싱된 이미지 사용
        """
        # 썸네일 저장 경로
        thumbnails_dir = os.path.join(get_cache_dir(), 'thumbnails')
        os.makedirs(thumbnails_dir, exist_ok=True)
        
        difficulty_name = DIFFICULTY_NAMES.get(difficulty, 'unknown')
        
        # 1차 패스: 미저장 썸네일의 인덱스 → filepath 매핑
        missing = {}  # {index: filepath}
        for i, score in enumerate(user_scores_data):
            song_id = score.get('song_id')
            if not song_id:
                continue
            filepath = os.path.join(thumbnails_dir, f"{song_id}_{difficulty_name}.jpg")
            if not os.path.exists(filepath):
                missing[i] = filepath
        
        if not missing:
            return  # 모든 썸네일이 이미 존재
        
        self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Downloading %1 thumbnails..."), len(missing)))
        # 미저장 썸네일이 있으면 이미지 로드 대기
        try:
            self.page.wait_for_selector(ALBUM_JACKET_SELECTOR, timeout=5000)
            self.page.wait_for_function(
                f"""() => {{
                    const img = document.querySelector('{ALBUM_JACKET_SELECTOR}');
                    return img && img.src && img.src.includes('webassets.lowiro.com');
                }}""",
                timeout=5000
            )
        except Exception as e:
            if self._is_browser_closed_error(e):
                return
            pass  # 타임아웃이어도 캐싱된 데이터로 시도
        
        # 이미지 요소 가져오기
        try:
            img_elements = self.page.locator(ALBUM_JACKET_SELECTOR).all()
        except Exception as e:
            self.log(f"Thumbnail download failed: {e}")
            return
        
        if not img_elements:
            return
            
        # 다운로드할 대상 파일명(캐시 키) 수집
        target_filenames = set()
        for i, img_elem in enumerate(img_elements):
            if i in missing:
                try:
                    img_url = img_elem.get_attribute('src')
                    if img_url and 'webassets.lowiro.com' in img_url:
                        url_filename = img_url.split('/')[-1].split('?')[0]
                        target_filenames.add(url_filename)
                except Exception:
                    continue
                    
        # 캐시 폴링 루프 (최대 10초 대기)
        if target_filenames:
            start_time = time.time()
            while time.time() - start_time < 10.0:
                if all(filename in self.thumbnail_collector.cached_images for filename in target_filenames):
                    break
                time.sleep(0.2)
        
        # 미저장 항목만 처리
        saved_count = 0
        not_found_count = 0
        
        for i, img_elem in enumerate(img_elements):
            if i not in missing:
                continue
            
            filepath = missing[i]
            try:
                img_url = img_elem.get_attribute('src')
                if not img_url:
                    continue
                
                url_filename = img_url.split('/')[-1].split('?')[0]
                img_data = self.thumbnail_collector.get_image(url_filename)
                
                if img_data:
                    with open(filepath, 'wb') as f:
                        f.write(img_data)
                    saved_count += 1
                    self.notify_data_changed()
                else:
                    not_found_count += 1
                    
            except Exception:
                continue
        
        if saved_count > 0:
            self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "Saved %1 thumbnails."), saved_count))
            # ThumbnailService는 존재하지 않음("")/폴백 경로를 메모리에 캐시하므로
            # 새 파일이 저장되면 캐시를 비우고 thumbnailVersion을 갱신해 UI가 다시 조회하게 한다.
            try:
                from services.thumbnail_service import ThumbnailService
                ThumbnailService.get_instance().clear_cache()
            except Exception as e:
                self.log(f"Thumbnail cache refresh failed: {e}")
        if not_found_count > 0:
            self.log(fill_args(QCoreApplication.translate("ArcaeaOnlineAnalyzer", "%1 thumbnails not found."), not_found_count))

    def get_pin_id(self, difficulty) -> int | None:
        try:
            with contextlib.closing(sqlite3.connect(self.db_path, timeout=10)) as conn, conn:
                cursor = conn.cursor()
                pin_id = self._pin_repo.get_pin(cursor, difficulty)
                conn.commit()  # get_pin may INSERT if row is None
                return pin_id
        except Exception as e:
            self.log(f"Pin lookup failed: {e}")
            return None

    def save_pin_id(self, difficulty, score_id, cursor):
        try:
            current_time = int(time.time() * 1000)
            self._pin_repo.save_pin(cursor, difficulty, score_id, current_time)

            # Update status object
            self.status.pin_updates[difficulty] = current_time
            self._pin_notify_pending = True

        except Exception as e:
            self.log(f"Pin update failed: {e}")

    def all_pages_checked(self, difficulty):
        if not self.total_page[difficulty]:
            return False
        return set(range(1, self.total_page[difficulty] + 1)) <= self.checked_page[difficulty]

    def rise_all_saved_flag(self, difficulty):
        self.checked_page[difficulty] = set()
        self.total_page[difficulty] = None

    def log(self, message: str, with_tag: bool = True, debug: bool = False):
        # AO_* 프로토콜 수신 등 디버깅용 로그는 빌드(frozen) 앱에서는 표시하지 않는다.
        if debug and getattr(sys, "frozen", False):
            return
        timestamp = time.strftime("[%H:%M:%S]")
        diff_tag = f"[{self._difficulty_tag}]" if getattr(self, '_difficulty_tag', None) and with_tag else ""
        formatted_message = f"{timestamp}{diff_tag} {message}"
        self.status.logs.append(formatted_message)
        print(formatted_message)
        
        if self.log_callback:
            self.log_callback(formatted_message)


if __name__=='__main__':
    analyzer = ArcaeaOnline()
    analyzer.start()
