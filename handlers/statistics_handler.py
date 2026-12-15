from typing import Any
from PyQt6.QtCore import QObject, pyqtSlot, pyqtSignal, pyqtProperty

from utils.configuration import config, get_cache_dir
from services.statistics_service import StatisticsService, FilterParams
from handlers.statistics_list_model import StatisticsListModel
from services.thumbnail_service import ThumbnailService
from handlers.statistics_pack_manager import StatisticsPackManager
from handlers.statistics_filter_manager import StatisticsFilterManager
from handlers.statistics_grid_manager import StatisticsGridManager
from services.grid_service import default_inner_sort_ascending
from utils import perf_trace
from utils.qml_json import to_qml_json


class StatisticsHandler(QObject):
    dataChanged = pyqtSignal()
    displayModeChanged = pyqtSignal()
    viewStyleChanged = pyqtSignal()
    selectedItemChanged = pyqtSignal()
    currentPackChanged = pyqtSignal()
    isPackDetailViewChanged = pyqtSignal()
    packItemsChanged = pyqtSignal()
    expandedPackIdsChanged = pyqtSignal()
    isSongsDbAvailableChanged = pyqtSignal()
    thumbnailVersionChanged = pyqtSignal()
    favoriteFilterChanged = pyqtSignal()
    isFavoriteTogglingChanged = pyqtSignal(bool)
    gridTiersChanged = pyqtSignal()
    isGridDetailViewChanged = pyqtSignal()
    gridFavoriteUpdated = pyqtSignal(str, int, bool)
    gridSongFavoriteUpdated = pyqtSignal(int, bool)
    gridViewOptionsChanged = pyqtSignal()
    gridScrollTargetChanged = pyqtSignal()

    _DIRECTION_DEPENDENT_SORT_MODES = {
        "bpm", "score", "max", "recent_played",
        "bp", "level", "s_bp", "perceived_bp", "potential", "length", "note_count",
        "version",
    }

    def __init__(self, service: StatisticsService | None = None, settings_handler: Any = None):
        super().__init__()
        self._service = service if service is not None else StatisticsService()

        # UI 상태
        self._display_mode = "song"  # "song", "chart", or "pack"
        self._view_style = "list"  # "list" or "grid" (shared by all modes, not persisted)
        self._sort_mode = "title"
        self._sort_ascending = False
        self._search_text = ""
        self._selected_index = -1
        self._is_favorite_toggling = False

        # Processed list & selection
        self._list_model = StatisticsListModel(self)
        self._selected_item = None
        self._selected_song_db_id = None  # songs.id of selected song
        self._last_selected_song_db_id = None  # Cache for restoring selection
        self._selected_difficulty = 2  # Default to FTR (0=PST,1=PRS,2=FTR,3=BYD,4=ETR)

        # Domain Managers
        self._pack_manager = StatisticsPackManager(self, self._service)
        self._filter_manager = StatisticsFilterManager(self, self._service)
        self._grid_manager = StatisticsGridManager(self, self._service)

        # Perf instrumentation (no-op unless ARCAEANAP_PERF=1): split compute vs. model reset.
        perf_trace.instrument_methods(
            self._service, "compute",
            ("build_full_items", "filter_items", "sort_items", "apply_display_values"),
        )
        perf_trace.instrument_methods(self._list_model, "model", ("reset_items",))
        perf_trace.instrument_methods(self._pack_manager, "compute", ("rebuild_pack_items",))
        perf_trace.instrument_methods(self._grid_manager, "compute", ("rebuild_grid_tiers",))

        self._settings_handler = None
        self._thumbnail_service = ThumbnailService.get_instance()
        self._thumbnail_service.thumbnailVersionChanged.connect(self.thumbnailVersionChanged)

        if not self._service.songs_data:
            self._service.load_data(
                get_cache_dir(),
                config['general']['song_title_language'],
            )
        self._full_rebuild('first')

        if settings_handler is not None:
            self.set_settings_handler(settings_handler)

    # === Backwards Compatibility Properties ===
    @property
    def _pack_items(self):
        return self._pack_manager.pack_items

    @_pack_items.setter
    def _pack_items(self, val):
        self._pack_manager.pack_items = val

    @property
    def _pack_items_dirty(self):
        return self._pack_manager.pack_items_dirty

    @_pack_items_dirty.setter
    def _pack_items_dirty(self, val):
        self._pack_manager.pack_items_dirty = val

    @property
    def _expanded_pack_ids(self):
        return self._pack_manager.expanded_pack_ids

    @_expanded_pack_ids.setter
    def _expanded_pack_ids(self, val):
        self._pack_manager.expanded_pack_ids = val

    @property
    def _current_pack(self):
        return self._pack_manager.current_pack

    @_current_pack.setter
    def _current_pack(self, val):
        self._pack_manager.current_pack = val

    @property
    def _is_pack_detail_view(self):
        return self._pack_manager.is_pack_detail_view

    @_is_pack_detail_view.setter
    def _is_pack_detail_view(self, val):
        self._pack_manager.is_pack_detail_view = val

    @property
    def _filter_difficulties(self):
        return self._filter_manager._filter_difficulties

    @_filter_difficulties.setter
    def _filter_difficulties(self, val):
        self._filter_manager._filter_difficulties = val

    @property
    def _filter_include_inscribed(self):
        return self._filter_manager._filter_include_inscribed

    @_filter_include_inscribed.setter
    def _filter_include_inscribed(self, val):
        self._filter_manager._filter_include_inscribed = val

    @property
    def _filter_level_min_str(self):
        return self._filter_manager._filter_level_min_str

    @_filter_level_min_str.setter
    def _filter_level_min_str(self, val):
        self._filter_manager._filter_level_min_str = val

    @property
    def _filter_level_max_str(self):
        return self._filter_manager._filter_level_max_str

    @_filter_level_max_str.setter
    def _filter_level_max_str(self, val):
        self._filter_manager._filter_level_max_str = val

    @property
    def _filter_bp_mode(self):
        return self._filter_manager._filter_bp_mode

    @_filter_bp_mode.setter
    def _filter_bp_mode(self, val):
        self._filter_manager._filter_bp_mode = val

    @property
    def _filter_bp_min(self):
        return self._filter_manager._filter_bp_min

    @_filter_bp_min.setter
    def _filter_bp_min(self, val):
        self._filter_manager._filter_bp_min = val

    @property
    def _filter_bp_max(self):
        return self._filter_manager._filter_bp_max

    @_filter_bp_max.setter
    def _filter_bp_max(self, val):
        self._filter_manager._filter_bp_max = val

    @property
    def _filter_ignore_chart(self):
        return self._filter_manager._filter_ignore_chart

    @_filter_ignore_chart.setter
    def _filter_ignore_chart(self, val):
        self._filter_manager._filter_ignore_chart = val

    @property
    def _filter_skill_issues(self):
        return self._filter_manager._filter_skill_issues

    @_filter_skill_issues.setter
    def _filter_skill_issues(self, val):
        self._filter_manager._filter_skill_issues = val

    @property
    def _filter_hard_bpm(self):
        return self._filter_manager._filter_hard_bpm

    @_filter_hard_bpm.setter
    def _filter_hard_bpm(self, val):
        self._filter_manager._filter_hard_bpm = val

    @property
    def _filter_score_min_rank(self):
        return self._filter_manager._filter_score_min_rank

    @_filter_score_min_rank.setter
    def _filter_score_min_rank(self, val):
        self._filter_manager._filter_score_min_rank = val

    @property
    def _filter_score_max_rank(self):
        return self._filter_manager._filter_score_max_rank

    @_filter_score_max_rank.setter
    def _filter_score_max_rank(self, val):
        self._filter_manager._filter_score_max_rank = val

    @property
    def _filter_clear_types(self):
        return self._filter_manager._filter_clear_types

    @_filter_clear_types.setter
    def _filter_clear_types(self, val):
        self._filter_manager._filter_clear_types = val

    # === Internal Delegations & Helpers ===
    def _get_filter_params(self) -> FilterParams:
        return self._filter_manager.get_filter_params()

    def _get_item_detail_difficulties(self, item):
        """선택 보정/상세 표시에 필요한 allDifficulties를 on-demand로 조회."""
        if not item:
            return []
        song_db_id = item.get('songDbId')
        if song_db_id is None:
            return []
        return self._service.build_selected_item_details(
            song_db_id,
            self._get_filter_params()
        )

    def _attach_details_to_selected(self, details=None):
        """현재 선택 아이템에만 상세 payload(allDifficulties)를 주입."""
        if not self._selected_item:
            return
        selected_copy = dict(self._selected_item)
        if details is None:
            details = self._get_item_detail_difficulties(selected_copy)
        selected_copy['allDifficulties'] = details

        if details:
            selected_copy['songTotalPlayCount'] = sum(
                int(d.get('totalPlayCount', 0) or 0)
                for d in details
                if not d.get('isFiltered', False)
            )

        self._selected_item = selected_copy

    def _restore_selection(self, selection_mode: str):
        self._filter_manager.restore_selection(selection_mode)

    def _rebuild_pack_items(self):
        self._pack_manager.rebuild_pack_items()

    def _refresh_sub_view_selected_item(self, is_detail_view: bool):
        """Grid/Pack 서브뷰에서 필터 변경 시 선택된 곡 상세 정보를 재계산."""
        if not is_detail_view and self._selected_item:
            song_db_id = self._selected_item.get('songDbId')
            if song_db_id is None:
                song_db_id = self._selected_song_db_id
            song_data = None
            if song_db_id is not None:
                song_data = self._service.songs_data.get(song_db_id) or self._service.songs_by_db_id.get(song_db_id)
            if song_data:
                filters = self._get_filter_params()
                self._selected_item = self._service.build_song_item(song_data, filters=filters)
                self._attach_details_to_selected()
                self.selectedItemChanged.emit()

    def _refresh_mode_views(
        self,
        *,
        mark_dirty_when_inactive: bool = True,
        invalidate_caches: bool = False,
        refresh_sub_song: bool = False,
    ) -> bool:
        """Grid / Pack 활성 모드를 재빌드하고 비활성 모드는 dirty 마킹 후 early-return 여부를 반환."""
        if self._is_grid():
            if mark_dirty_when_inactive or invalidate_caches:
                self._pack_manager.pack_items_dirty = True
            if invalidate_caches:
                self._service.invalidate_caches()
            self._grid_manager.rebuild_grid_tiers()
            if refresh_sub_song:
                self._refresh_sub_view_selected_item(self._grid_manager.is_grid_detail_view)
            self.gridTiersChanged.emit()
            self.dataChanged.emit()
            return True
        if mark_dirty_when_inactive:
            self._grid_manager.grid_tiers_dirty = True
            self._pack_manager.pack_items_dirty = True
        if invalidate_caches:
            self._service.invalidate_caches()
        if self._display_mode == "pack":
            self._pack_manager.rebuild_pack_items()
            self.dataChanged.emit()
            return True
        return False

    def _full_rebuild(self, selection_mode: str = 'restore'):
        """전체 재빌드 (모드 전환/데이터 갱신 등)."""
        if self._refresh_mode_views(mark_dirty_when_inactive=False, refresh_sub_song=True):
            return

        filters = self._get_filter_params()
        full = self._service.build_full_items(self._display_mode, filters)
        filtered = self._service.filter_items(
            full, self._display_mode, self._search_text, filters
        )
        sorted_items = self._service.sort_items(
            filtered, self._sort_mode, self._sort_ascending
        )
        self._service.apply_display_values(
            sorted_items, self._sort_mode, self._display_mode
        )
        self._list_model.reset_items(sorted_items)
        self._restore_selection(selection_mode)

    def _on_sort_mode_changed(self):
        """정렬 모드 변경: 재정렬 + displayValue 갱신만 수행. 하트필터 활성 시 지연 제외 재필터링 보장."""
        if self._refresh_mode_views():
            return

        if self.favoriteFilterActive:
            self._full_rebuild(selection_mode='retain_or_first')
            return

        current_items = list(self._list_model.get_items())
        sorted_items = self._service.sort_items(
            current_items, self._sort_mode, self._sort_ascending
        )
        self._service.apply_display_values(
            sorted_items, self._sort_mode, self._display_mode
        )
        self._list_model.reset_items(sorted_items)
        self._restore_selection('first')
        self.dataChanged.emit()

    def _on_sort_order_changed(self):
        """정렬 방향 변경: 방향 의존 키 모드는 전체 재정렬, 그 외는 reverse. 하트필터 활성 시 지연 제외 재필터링 보장."""
        if self._refresh_mode_views():
            return

        if self.favoriteFilterActive:
            self._full_rebuild(selection_mode='retain_or_first')
            return

        current_items = list(self._list_model.get_items())
        if self._sort_mode in self._DIRECTION_DEPENDENT_SORT_MODES:
            sorted_items = self._service.sort_items(
                current_items, self._sort_mode, self._sort_ascending
            )
            self._service.apply_display_values(
                sorted_items, self._sort_mode, self._display_mode
            )
            self._list_model.reset_items(sorted_items)
        else:
            current_items.reverse()
            self._list_model.reset_items(current_items)
        self._restore_selection('first')
        self.dataChanged.emit()

    def _on_filter_changed(self, selection_mode: str = 'adjacent_fallback'):
        """필터 변경: 빌드(Song 모드 시) → 필터링 → 정렬 → 리스트 갱신."""
        if self._refresh_mode_views(refresh_sub_song=True):
            return

        filters = self._get_filter_params()
        full = self._service.build_full_items(self._display_mode, filters)
        filtered = self._service.filter_items(
            full, self._display_mode, self._search_text, filters
        )
        sorted_items = self._service.sort_items(
            filtered, self._sort_mode, self._sort_ascending
        )
        self._service.apply_display_values(
            sorted_items, self._sort_mode, self._display_mode
        )
        self._list_model.reset_items(sorted_items)
        self._restore_selection(selection_mode)
        self.dataChanged.emit()

    def _on_search_changed(self):
        """검색어 변경: 빌드 캐시 히트 → 필터링 → 정렬 → 리스트 갱신."""
        if self._refresh_mode_views():
            return
        self._on_filter_changed(selection_mode='first')

    def _on_display_mode_changed(self):
        """표시 모드 변경: 전체 재빌드."""
        self._full_rebuild(selection_mode='restore_always_emit')

    def _on_data_refreshed(self):
        """데이터 갱신: 캐시 무효화 → 전체 재빌드."""
        self._grid_manager.grid_tiers_dirty = True
        self._pack_manager.pack_items_dirty = True
        self._service.invalidate_caches()
        self.isSongsDbAvailableChanged.emit()
        self._full_rebuild(selection_mode='first')

    # === QML Properties ===
    @pyqtProperty(bool, notify=isSongsDbAvailableChanged)
    def isSongsDbAvailable(self):
        return bool(getattr(self._service, 'is_songs_db_available', True))

    @pyqtProperty(QObject, constant=True)
    def listModel(self):
        return self._list_model

    @pyqtProperty(str, notify=displayModeChanged)
    def displayMode(self):
        return self._display_mode

    @pyqtProperty(str, notify=viewStyleChanged)
    def viewStyle(self):
        return self._view_style

    @pyqtProperty(bool, notify=displayModeChanged)
    def isGridAvailable(self):
        return self._display_mode in ("chart", "song", "pack")

    def _is_grid(self) -> bool:
        return self._view_style == "grid"

    def _is_pack_list(self) -> bool:
        return self._display_mode == "pack" and not self._is_grid()

    @pyqtProperty('QVariantMap', notify=currentPackChanged)
    def currentPack(self):
        return self._pack_manager.get_current_pack()

    @pyqtProperty(str, notify=currentPackChanged)
    def currentPackJson(self) -> str:
        return to_qml_json(self._pack_manager.get_current_pack(), "currentPack")

    @pyqtProperty('QVariantList', notify=gridTiersChanged)
    def gridTiers(self):
        return self._grid_manager.get_grid_tiers_for_qml()

    @pyqtProperty(str, notify=gridTiersChanged)
    def gridTiersJson(self) -> str:
        return self._grid_manager.get_grid_tiers_json()

    @pyqtProperty(int, notify=gridTiersChanged)
    def gridTiersRevision(self) -> int:
        return self._grid_manager.grid_tiers_revision

    @pyqtProperty(int, notify=gridTiersChanged)
    def gridChartCount(self) -> int:
        return self._grid_manager.grid_chart_count

    @pyqtProperty(int, notify=gridTiersChanged)
    def gridItemCount(self) -> int:
        return self._grid_manager.grid_item_count

    @pyqtProperty(bool, notify=isGridDetailViewChanged)
    def isGridDetailView(self) -> bool:
        return self._grid_manager.is_grid_detail_view

    @pyqtProperty('QVariantMap', notify=gridScrollTargetChanged)
    def pendingGridScrollTarget(self):
        return self._grid_manager.get_pending_scroll_target()

    @pyqtSlot(str)
    def setActiveGridPackName(self, pack_name: str):
        self._grid_manager.set_active_grid_pack_name(pack_name)

    @pyqtProperty(str, notify=gridViewOptionsChanged)
    def gridBarMode(self) -> str:
        return self._grid_manager.get_bar_mode()

    @pyqtProperty('QVariantList', notify=gridViewOptionsChanged)
    def gridInnerSortOptions(self) -> list[dict[str, str]]:
        return self._grid_manager.get_inner_sort_options()

    @pyqtProperty(str, notify=gridViewOptionsChanged)
    def gridInnerSortMode(self) -> str:
        return self._grid_manager.get_inner_sort_settings()[0]

    @pyqtProperty(bool, notify=gridViewOptionsChanged)
    def gridInnerSortAscending(self) -> bool:
        return self._grid_manager.get_inner_sort_settings()[1]

    @pyqtProperty(str, notify=gridViewOptionsChanged)
    def gridScoreDisplayOption(self) -> str:
        return self._grid_manager.get_score_display_option()

    @pyqtProperty(bool, notify=isPackDetailViewChanged)
    def isPackDetailView(self):
        return self._pack_manager.is_pack_detail_view

    @pyqtProperty(str, notify=dataChanged)
    def packClassificationMode(self):
        try:
            return config['general']['pack_classification_mode']
        except Exception:
            return "strict"

    @pyqtProperty('QVariantList', notify=packItemsChanged)
    def packItems(self):
        return self._pack_manager.get_pack_items_for_qml()

    @pyqtProperty(str, notify=packItemsChanged)
    def packItemsJson(self) -> str:
        return to_qml_json(self._pack_manager.get_pack_items_for_qml(), "packItems")

    @pyqtProperty('QVariantList', notify=expandedPackIdsChanged)
    def expandedPackIds(self):
        return list(self._pack_manager.expanded_pack_ids)

    @pyqtProperty(str, notify=dataChanged)
    def sortMode(self):
        return self._sort_mode

    @pyqtProperty(bool, notify=dataChanged)
    def sortAscending(self):
        return self._sort_ascending

    @pyqtProperty('QVariantList', notify=dataChanged)
    def availableLevels(self):
        return self._filter_manager.available_levels

    @pyqtProperty('QVariantList', notify=dataChanged)
    def availableBPs(self):
        return self._filter_manager.available_bps

    @pyqtProperty('QVariant', notify=dataChanged)
    def levelBoundaries(self):
        return self._filter_manager.level_boundaries

    @pyqtProperty('QVariantList', notify=dataChanged)
    def scoreRanks(self):
        return self._filter_manager.score_ranks

    @pyqtProperty(int, notify=selectedItemChanged)
    def selectedDifficulty(self):
        return self._selected_difficulty

    @pyqtProperty(str, notify=selectedItemChanged)
    def selectedSongId(self):
        if self._selected_item:
            return self._selected_item.get('arcaeaId', '')
        return ""

    @pyqtProperty(int, notify=selectedItemChanged)
    def selectedIndex(self):
        return self._selected_index

    @pyqtProperty(bool, notify=dataChanged)
    def hasInscribedScore(self) -> bool:
        return self._service.has_any_inscribed_played()

    @pyqtProperty(bool, notify=dataChanged)
    def isInscribedUnlocked(self) -> bool:
        return self._service.is_inscribed_unlocked()

    @pyqtProperty('QVariantList', notify=dataChanged)
    def activeFiltersModel(self):
        return self._filter_manager.active_filters_model

    @pyqtProperty(bool, notify=favoriteFilterChanged)
    def favoriteFilterActive(self) -> bool:
        return self._filter_manager.favorite_only

    @pyqtProperty(bool, notify=isFavoriteTogglingChanged)
    def isFavoriteToggling(self) -> bool:
        return self._is_favorite_toggling

    @pyqtProperty(int, notify=thumbnailVersionChanged)
    def thumbnailVersion(self) -> int:
        return self._thumbnail_service.thumbnail_version

    # === QML Slots ===
    @pyqtSlot()
    def toggleFavoriteFilter(self):
        """즐겨찾기 전용 필터 토글."""
        self._filter_manager.toggle_favorite_filter()
        self._on_filter_changed(selection_mode='retain_or_first')
        self.favoriteFilterChanged.emit()

    @pyqtSlot(str)
    def togglePackFavorite(self, pack_name: str):
        """
        팩 즐겨찾기 토글.
        하트필터 활성 여부와 무관하게 항상 인플레이스 갱신으로 뷰포트/스크롤 및 목록 100% 보존.
        """
        is_fav = self._service.toggle_pack_favorite(pack_name)
        self._is_favorite_toggling = True
        try:
            self.isFavoriteTogglingChanged.emit(True)
            if self._is_pack_list():
                self._pack_manager.update_pack_favorite_inplace(pack_name, is_fav)
                self.packItemsChanged.emit()
                self.currentPackChanged.emit()
            else:
                self._pack_manager.pack_items_dirty = True
            if self._is_grid():
                if self._grid_manager.update_pack_favorite_inplace(pack_name, is_fav):
                    self.gridTiersChanged.emit()
            else:
                self._grid_manager.grid_tiers_dirty = True
        finally:
            self._is_favorite_toggling = False
            self.isFavoriteTogglingChanged.emit(False)

    @pyqtSlot(int)
    def toggleSongFavorite(self, song_db_id: int):
        """
        곡 즐겨찾기 토글.
        하트필터 활성 여부와 무관하게 항상 인플레이스 갱신으로 뷰포트/스크롤 및 목록 100% 보존.
        """
        is_fav = self._service.toggle_song_favorite(song_db_id)
        self._is_favorite_toggling = True
        try:
            self.isFavoriteTogglingChanged.emit(True)
            self._list_model.update_song_favorite_status(song_db_id, is_fav)
            if self._selected_item and self._selected_item.get('songDbId') == song_db_id:
                new_item = dict(self._selected_item)
                new_item['isSongFavorite'] = is_fav
                self._selected_item = new_item
                self.selectedItemChanged.emit()
            if self._is_pack_list():
                self._pack_manager.update_song_favorite_inplace(song_db_id, is_fav)
                self.packItemsChanged.emit()
                self.currentPackChanged.emit()
            else:
                self._pack_manager.pack_items_dirty = True
            if self._is_grid():
                if self._grid_manager.update_song_favorite_inplace(song_db_id, is_fav):
                    self.gridSongFavoriteUpdated.emit(song_db_id, is_fav)
            else:
                self._grid_manager.grid_tiers_dirty = True
        finally:
            self._is_favorite_toggling = False
            self.isFavoriteTogglingChanged.emit(False)

    @pyqtSlot(str, int)
    def toggleChartFavorite(self, arcaea_id: str, diff: int):
        """
        채보 즐겨찾기 토글.
        하트필터 활성 여부와 무관하게 항상 인플레이스 갱신으로 뷰포트/스크롤 및 목록 100% 보존.
        """
        diff_int = int(diff)
        is_fav = self._service.toggle_chart_favorite(arcaea_id, diff_int)
        self._is_favorite_toggling = True
        try:
            self.isFavoriteTogglingChanged.emit(True)
            self._list_model.update_favorite_status('chart', arcaea_id, diff_int, is_fav)
            if self._selected_item and self._selected_item.get('arcaeaId') == arcaea_id:
                new_item = dict(self._selected_item)
                chart_favs = set(new_item.get('chartFavorites', []))
                if is_fav:
                    chart_favs.add(diff_int)
                else:
                    chart_favs.discard(diff_int)
                new_item['chartFavorites'] = list(sorted(chart_favs))

                new_diffs = [dict(d) for d in new_item.get('allDifficulties', [])]
                for d in new_diffs:
                    if d.get('difficulty') == diff_int:
                        d['isFavorite'] = is_fav
                        d['isChartFavorite'] = is_fav
                new_item['allDifficulties'] = new_diffs

                if self._display_mode == 'chart' and new_item.get('difficulty') == diff_int:
                    new_item['isChartFavorite'] = is_fav
                    new_item['isFavorite'] = is_fav

                self._selected_item = new_item
                self.selectedItemChanged.emit()

            if self._is_pack_list():
                if self._pack_manager.update_chart_favorite_inplace(arcaea_id, diff_int, is_fav):
                    self.packItemsChanged.emit()
                    self.currentPackChanged.emit()
            else:
                self._pack_manager.pack_items_dirty = True
            if self._is_grid():
                if self._grid_manager.update_chart_favorite_inplace(arcaea_id, diff_int, is_fav):
                    self.gridFavoriteUpdated.emit(arcaea_id, diff_int, is_fav)
            else:
                self._grid_manager.grid_tiers_dirty = True
        finally:
            self._is_favorite_toggling = False
            self.isFavoriteTogglingChanged.emit(False)

    @pyqtSlot(str)
    @perf_trace.traced("slot.setDisplayMode")
    def setDisplayMode(self, mode):
        if mode == "grid":
            # Legacy entry point: the former Grid mode is Chart + Grid view.
            self.setDisplayMode("chart")
            self.setViewStyle("grid")
            return
        if mode not in ["song", "chart", "pack"] or mode == self._display_mode:
            return
        old_mode = self._display_mode
        if self._is_grid():
            self._display_mode = mode
            self._grid_manager.handle_grid_kind_changed()
            return
        self._display_mode = mode
        self._activate_list_mode(mode, old_mode)

    @pyqtSlot(str)
    @perf_trace.traced("slot.setViewStyle")
    def setViewStyle(self, style):
        if style not in ("list", "grid") or style == self._view_style:
            return
        if style == "grid":
            self._view_style = "grid"
            self._grid_manager.handle_enter_grid(from_list=True, emit_view_style=True)
            return
        self._view_style = "list"
        self._grid_manager.is_grid_detail_view = True
        self._activate_list_mode(self._display_mode, "grid", emit_view_style=True)

    def _activate_list_mode(self, mode: str, prev: str, emit_view_style: bool = False):
        """List 보기로 mode를 활성화한다. prev == "grid"는 Grid 보기에서 나온 경우."""
        if mode == "pack":
            if prev == "grid" and self._sort_mode == "bp":
                self._sort_mode = "level"
                self._pack_manager.pack_items_dirty = True
                self._grid_manager.grid_tiers_dirty = True
            self._pack_manager.handle_set_display_mode_pack(prev, emit_view_style=emit_view_style)
            return
        if prev == "pack" and not self._pack_manager.expanded_pack_ids:
            self._selected_song_db_id = None
            self._last_selected_song_db_id = None
        else:
            if self._selected_song_db_id is None and self._last_selected_song_db_id is not None:
                self._selected_song_db_id = self._last_selected_song_db_id
        if prev == "grid" and self._sort_mode == "bp":
            self._sort_mode = "level"
            self._pack_manager.pack_items_dirty = True
            self._grid_manager.grid_tiers_dirty = True
        if prev == "grid":
            self._full_rebuild(selection_mode='adjacent_fallback')
            if emit_view_style:
                self.viewStyleChanged.emit()
            self.displayModeChanged.emit()
            self.isPackDetailViewChanged.emit()
            self.isGridDetailViewChanged.emit()
            return
        if emit_view_style:
            self.viewStyleChanged.emit()
        self.displayModeChanged.emit()
        self._on_display_mode_changed()
        self.isPackDetailViewChanged.emit()
        self.isGridDetailViewChanged.emit()

    @pyqtSlot(str)
    @perf_trace.traced("slot.setSortMode")
    def setSortMode(self, mode):
        if mode != self._sort_mode:
            self._sort_mode = mode
            self._grid_manager.reset_inner_sort_to_default(mode)
            self.gridViewOptionsChanged.emit()
            if self._is_grid():
                self._grid_manager.arm_grid_scroll_to_top()
            self._on_sort_mode_changed()
            if self._is_grid():
                self.gridScrollTargetChanged.emit()

    @pyqtSlot()
    @perf_trace.traced("slot.toggleSortOrder")
    def toggleSortOrder(self):
        self._sort_ascending = not self._sort_ascending
        if self._is_grid():
            self._grid_manager.arm_grid_scroll_to_top()
        self._on_sort_order_changed()
        if self._is_grid():
            self.gridScrollTargetChanged.emit()

    @pyqtSlot(str)
    def setSearchText(self, text):
        if text != self._search_text:
            self._search_text = text
            self._on_search_changed()

    @pyqtSlot(str, 'QVariant')
    @perf_trace.traced("slot.setFilter")
    def setFilter(self, filter_type, value):
        self._filter_manager.set_filter(filter_type, value)
        self._on_filter_changed(selection_mode='adjacent_fallback')

    @pyqtSlot(int)
    def selectItem(self, index):
        selected_item = self._list_model.get_item(index)
        if selected_item is None:
            return

        self._selected_index = index
        self._selected_item = selected_item
        selected_details = None

        # Track selection for mode sync
        self._selected_song_db_id = self._selected_item.get('songDbId')

        # In chart mode, also track the difficulty
        if self._display_mode == "chart":
            self._selected_difficulty = self._selected_item.get('difficulty', 2)
        else:
            best_diff = self._service.get_best_diff_for_sort(
                self._selected_item, self._sort_mode
            )

            if best_diff >= 0:
                self._selected_difficulty = best_diff
            else:
                all_diffs = self._get_item_detail_difficulties(self._selected_item)
                selected_details = all_diffs
                current_diff_available = any(
                    d.get('difficulty') == self._selected_difficulty
                    and not d.get('isFiltered', False)
                    for d in all_diffs
                )
                if not current_diff_available and all_diffs:
                    for diff_num in [3, 4, 2, 1, 0]:
                        for diff_item in all_diffs:
                            if (
                                diff_item.get('difficulty') == diff_num
                                and not diff_item.get('isFiltered', False)
                            ):
                                self._selected_difficulty = diff_num
                                break
                        else:
                            continue
                        break

        self._attach_details_to_selected(selected_details)
        self.selectedItemChanged.emit()

    @pyqtSlot(int)
    def setSelectedDifficulty(self, diff):
        if diff not in [0, 1, 2, 3, 4]:
            return

        self._selected_difficulty = diff

        if self._display_mode == "chart" and not self._is_grid() and self._selected_song_db_id is not None:
            for i, item in enumerate(self._list_model.get_items()):
                if (
                    item.get('songDbId') == self._selected_song_db_id
                    and item.get('difficulty') == diff
                ):
                    self._selected_index = i
                    self._selected_item = item
                    break

        self._attach_details_to_selected()
        self.selectedItemChanged.emit()

    @pyqtSlot(result='QVariant')
    def getSelectedItem(self):
        return self._selected_item

    @pyqtSlot()
    def refreshData(self):
        self._thumbnail_service = ThumbnailService.get_instance()
        self._service.load_data(
            get_cache_dir(),
            config['general']['song_title_language'],
        )
        self._on_data_refreshed()

    # === Pack Mode Slots ===
    @pyqtSlot(str)
    def togglePackExpansion(self, pack_id: str):
        self._pack_manager.toggle_pack_expansion(pack_id)

    @pyqtSlot()
    def clearPackSelection(self):
        self._pack_manager.clear_pack_selection()

    @pyqtSlot(str, int)
    @pyqtSlot(str, int, int)
    @pyqtSlot(str, 'QVariant')
    @pyqtSlot(str, 'QVariant', int)
    def selectPackSong(self, pack_id: str, song_db_id, target_difficulty: int = -1):
        self._pack_manager.select_pack_song(pack_id, song_db_id, target_difficulty)

    @pyqtSlot()
    def returnToPackDashboard(self):
        self._pack_manager.return_to_pack_dashboard()

    @pyqtSlot(str, result=bool)
    def selectPackByName(self, pack_name: str) -> bool:
        return self._pack_manager.select_pack_by_name(pack_name)

    # === Grid Mode Slots ===
    @pyqtSlot(str)
    def setGridBarMode(self, mode: str):
        if self._grid_manager.set_bar_mode(mode):
            self.gridViewOptionsChanged.emit()

    @pyqtSlot(str)
    def setGridInnerSortMode(self, mode: str):
        normalized = str(mode or "").strip().lower()
        if normalized not in self._grid_manager.allowed_inner_modes():
            return
        if normalized == self.gridInnerSortMode:
            return
        self._grid_manager.set_inner_sort_mode(normalized)
        self._grid_manager.set_inner_sort_ascending(default_inner_sort_ascending(normalized))
        self.gridViewOptionsChanged.emit()
        self._rebuild_or_mark_grid_tiers()

    @pyqtSlot(bool)
    def setGridInnerSortAscending(self, ascending: bool):
        asc = bool(ascending)
        if asc == self.gridInnerSortAscending:
            return
        self._grid_manager.set_inner_sort_ascending(asc)
        self.gridViewOptionsChanged.emit()
        self._rebuild_or_mark_grid_tiers()

    @pyqtSlot(str)
    def setGridScoreDisplayOption(self, option: str):
        normalized = str(option or "").strip().lower()
        if normalized not in ("score", "percent", "percent_pm"):
            return
        if normalized == self.gridScoreDisplayOption:
            return
        if self._settings_handler is not None and hasattr(self._settings_handler, "setGridScoreDisplayOption"):
            self._settings_handler.setGridScoreDisplayOption(normalized)
        else:
            if normalized == "score":
                config["statistics"]["grid_score_display_mode"] = "standard"
            elif normalized == "percent":
                config["statistics"]["grid_score_display_mode"] = "percent"
                config["statistics"]["grid_pm_detail_enabled"] = False
            elif normalized == "percent_pm":
                config["statistics"]["grid_score_display_mode"] = "percent"
                config["statistics"]["grid_pm_detail_enabled"] = True
            self._on_grid_score_display_settings_changed()

    def _rebuild_or_mark_grid_tiers(self):
        if self._is_grid():
            self._grid_manager.rebuild_grid_tiers()
            self.gridTiersChanged.emit()
            self.dataChanged.emit()
        else:
            self._grid_manager.grid_tiers_dirty = True
            self.gridTiersChanged.emit()

    @pyqtSlot(int, int)
    @pyqtSlot('QVariant', int)
    @perf_trace.traced("slot.selectGridChart")
    def selectGridChart(self, song_db_id, difficulty: int = 2):
        self._grid_manager.select_grid_chart(song_db_id, difficulty)

    @pyqtSlot()
    @perf_trace.traced("slot.returnToGridView")
    def returnToGridView(self):
        self._grid_manager.return_to_grid_view()

    @pyqtSlot(str, int, result=str)
    def getThumbnailPathForDifficulty(self, arcaea_id: str, difficulty: int) -> str:
        return self._thumbnail_service.get_path_for_difficulty(arcaea_id, difficulty)

    @pyqtSlot(str, int, result=bool)
    def isThumbnailPending(self, arcaea_id: str, difficulty: int) -> bool:
        return self._thumbnail_service.is_thumbnail_pending(arcaea_id, difficulty)

    def set_settings_handler(self, settings_handler):
        """Connect to SettingsHandler for pack classification mode, excluded packs, and Grid score display changes."""
        if self._settings_handler:
            for sig_name, slot in [
                ("gridScoreDisplayOptionChanged", self._on_grid_score_display_settings_changed),
                ("gridScoreDisplayModeChanged", self._on_grid_score_display_settings_changed),
                ("gridPmDetailEnabledChanged", self._on_grid_score_display_settings_changed),
            ]:
                try:
                    getattr(self._settings_handler, sig_name).disconnect(slot)
                except Exception:
                    pass
        if self._settings_handler:
            try:
                self._settings_handler.packClassificationModeChanged.disconnect(
                    self._on_settings_classification_or_exclusion_changed
                )
            except Exception:
                pass
            try:
                self._settings_handler.excludedPacksChanged.disconnect(
                    self._on_settings_classification_or_exclusion_changed
                )
            except Exception:
                pass
        self._settings_handler = settings_handler
        if settings_handler:
            settings_handler.packClassificationModeChanged.connect(
                self._on_settings_classification_or_exclusion_changed
            )
            settings_handler.excludedPacksChanged.connect(
                self._on_settings_classification_or_exclusion_changed
            )
            if hasattr(settings_handler, "gridScoreDisplayOptionChanged"):
                settings_handler.gridScoreDisplayOptionChanged.connect(
                    self._on_grid_score_display_settings_changed
                )
            if hasattr(settings_handler, "gridScoreDisplayModeChanged"):
                settings_handler.gridScoreDisplayModeChanged.connect(
                    self._on_grid_score_display_settings_changed
                )
            if hasattr(settings_handler, "gridPmDetailEnabledChanged"):
                settings_handler.gridPmDetailEnabledChanged.connect(
                    self._on_grid_score_display_settings_changed
                )

    @pyqtSlot()
    @pyqtSlot(str)
    @pyqtSlot(list)
    def _on_settings_classification_or_exclusion_changed(self, *args):
        """설정에서 팩 분류 체계(Strict vs Conceptual) 또는 제외 팩 변경 시 캐시 무효화 및 재빌드."""
        if self._refresh_mode_views(invalidate_caches=True, refresh_sub_song=True):
            return
        self._full_rebuild(selection_mode='adjacent_fallback')

    @pyqtSlot()
    @pyqtSlot(str)
    @pyqtSlot(bool)
    def _on_grid_score_display_settings_changed(self, *args):
        """설정에서 Grid Score Display 모드 또는 PM Detail 토글 변경 시 Grid 계층 재빌드."""
        self.gridViewOptionsChanged.emit()
        self._rebuild_or_mark_grid_tiers()
