"""Statistics Grid Mode state, tier building, drill-down, and in-place favorite manager."""
from typing import Any
from utils.configuration import config
from utils.qml_json import to_qml_json
from services.grid_service import (
    GRID_SORT_MODES,
    PACK_INNER_SORTS,
    default_pack_inner_sort,
    pack_inner_sort_options,
    allowed_inner_sorts,
    default_inner_sort,
    default_inner_sort_ascending,
    inner_sort_options,
)


class StatisticsGridManager:
    """Manages Grid mode tiers, drill-down to StatisticsSongDetailView, and in-place updates."""

    def __init__(self, handler: Any, service: Any):
        self._handler = handler
        self._service = service

        self.is_grid_detail_view: bool = True
        self.grid_tiers: list[dict[str, Any]] = []
        self.grid_chart_count: int = 0
        self.grid_item_count: int = 0
        self.grid_tiers_dirty: bool = True
        self.grid_tiers_revision: int = 0
        self.grid_tiers_kind: str = ""
        self.active_grid_pack_name: str = ""
        self._pending_scroll_target: dict[str, Any] = {}
        self._pending_scroll_req_id: int = 0

    def get_pending_scroll_target(self) -> dict[str, Any]:
        return dict(self._pending_scroll_target)

    def _song_scroll_target(
        self, song_db_id: Any, difficulty: Any, pack_name: str, highlight: bool
    ) -> dict[str, Any]:
        """Song card scroll target; packName limits the search to that Pack-Grid group, highlight keeps the card's hover look."""
        return {
            "kind": "song",
            "songDbId": song_db_id,
            "difficulty": int(difficulty) if difficulty is not None else -1,
            "packName": str(pack_name or ""),
            "highlight": bool(highlight),
            "reqId": self._pending_scroll_req_id,
        }

    def arm_grid_scroll_to_top(self):
        """Point the next Grid layout pass at the top (a new sort order starts from its first group, like List).

        Set before the rebuild so the tier change lands at the top in one pass; the caller emits
        gridScrollTargetChanged afterwards.
        """
        self._pending_scroll_req_id += 1
        self._pending_scroll_target = {"kind": "top", "reqId": self._pending_scroll_req_id}

    def request_grid_scroll_to_pack(self, pack_name: str):
        if not pack_name:
            return
        self._pending_scroll_req_id += 1
        self._pending_scroll_target = {
            "kind": "pack",
            "packName": str(pack_name),
            "reqId": self._pending_scroll_req_id,
        }
        self._handler.gridScrollTargetChanged.emit()

    def request_grid_scroll_to_song(
        self,
        song_db_id: Any,
        difficulty: int = -1,
        pack_name: str = "",
        highlight: bool = False,
    ):
        if song_db_id is None:
            return
        self._pending_scroll_req_id += 1
        self._pending_scroll_target = self._song_scroll_target(
            song_db_id, difficulty, pack_name, highlight
        )
        self._handler.gridScrollTargetChanged.emit()

    def set_active_grid_pack_name(self, pack_name: str):
        name = str(pack_name or "").strip()
        if name:
            self.active_grid_pack_name = name

    def find_pack_tier_name(self, pack_name: str) -> str:
        """Find the Pack-Grid tier's pack name matching pack_name (name, title, abbr, or card fallback)."""
        if not pack_name:
            return ""
        needle = str(pack_name).strip()
        needle_lower = needle.lower()

        for tier in self.grid_tiers:
            pack = tier.get("pack") or {}
            t_name = str(pack.get("name") or tier.get("title") or "")
            if t_name == needle or t_name.lower() == needle_lower:
                return t_name

        for tier in self.grid_tiers:
            pack = tier.get("pack") or {}
            t_name = str(pack.get("name") or tier.get("title") or "")
            for card in tier.get("charts", []):
                if (
                    str(card.get("packName") or "").lower() == needle_lower
                    or str(card.get("packAbbr") or "").lower() == needle_lower
                ):
                    return t_name
        return ""

    def get_grid_tiers_for_qml(self) -> list[dict[str, Any]]:
        if self._handler._is_grid() and (
            self.grid_tiers_dirty or self.grid_tiers_kind != self._handler._display_mode
        ):
            self.rebuild_grid_tiers()
        return self.grid_tiers

    def get_grid_tiers_json(self) -> str:
        """Grid tiers as JSON for QML (see utils.qml_json); the grid views read every tier from many bindings."""
        return to_qml_json(self.get_grid_tiers_for_qml(), "gridTiers")

    def get_bar_mode(self) -> str:
        try:
            mode = str(config["statistics"]["grid_bar_mode"] or "clear").strip().lower()
        except Exception:
            mode = "clear"
        return mode if mode in ("clear", "grade") else "clear"

    def set_bar_mode(self, mode: str) -> bool:
        normalized = str(mode or "").strip().lower()
        if normalized not in ("clear", "grade"):
            return False
        if normalized == self.get_bar_mode():
            return False
        try:
            config["statistics"]["grid_bar_mode"] = normalized
        except Exception:
            pass
        return True

    def get_score_display_settings(self) -> tuple[str, bool]:
        try:
            mode = str(config["statistics"]["grid_score_display_mode"])
        except Exception:
            mode = "standard"
        try:
            pm_detail = bool(config["statistics"]["grid_pm_detail_enabled"])
        except Exception:
            pm_detail = True
        return mode, pm_detail

    def get_score_display_option(self) -> str:
        mode, pm_detail = self.get_score_display_settings()
        if mode == "percent":
            return "percent_pm" if pm_detail else "percent"
        return "score"

    def _is_pack_kind(self) -> bool:
        return self._handler._display_mode == "pack"

    def _inner_keys(self) -> tuple[str, str]:
        if self._is_pack_kind():
            return "grid_pack_inner_sort_mode", "grid_pack_inner_sort_ascending"
        return "grid_inner_sort_mode", "grid_inner_sort_ascending"

    def allowed_inner_modes(self) -> list[str]:
        if self._is_pack_kind():
            return list(PACK_INNER_SORTS)
        sort_mode = self._handler._sort_mode if self._handler._sort_mode in GRID_SORT_MODES else "bp"
        return allowed_inner_sorts(sort_mode)

    def get_inner_sort_options(self) -> list[dict[str, str]]:
        if self._is_pack_kind():
            return pack_inner_sort_options(self._handler._sort_mode)
        sort_mode = self._handler._sort_mode
        if sort_mode not in GRID_SORT_MODES:
            sort_mode = "bp"
        return inner_sort_options(sort_mode)

    def get_inner_sort_settings(self) -> tuple[str, bool]:
        mode_key, asc_key = self._inner_keys()
        if self._is_pack_kind():
            def_mode, def_asc = default_pack_inner_sort(self._handler._sort_mode)
        else:
            sort_mode = self._handler._sort_mode
            if sort_mode not in GRID_SORT_MODES:
                sort_mode = "bp"
            def_mode, def_asc = default_inner_sort(sort_mode)
        allowed = self.allowed_inner_modes()
        try:
            raw_mode = str(config["statistics"][mode_key] or "").strip().lower()
        except Exception:
            raw_mode = ""

        if raw_mode in allowed:
            inner_mode = raw_mode
            try:
                raw_asc = str(config["statistics"][asc_key] or "").strip().lower()
            except Exception:
                raw_asc = ""
            if raw_asc == "true":
                inner_asc = True
            elif raw_asc == "false":
                inner_asc = False
            else:
                inner_asc = default_inner_sort_ascending(inner_mode)
        else:
            inner_mode = def_mode
            inner_asc = def_asc
        return inner_mode, inner_asc

    def set_inner_sort_mode(self, mode: str):
        try:
            config["statistics"][self._inner_keys()[0]] = mode
        except Exception:
            pass

    def set_inner_sort_ascending(self, ascending: bool):
        # The stored direction is read only while the stored mode is allowed for the group sort; otherwise
        # the default mode is in use and the direction would be ignored. Store the mode in use with it.
        mode_key, asc_key = self._inner_keys()
        inner_mode, _ = self.get_inner_sort_settings()
        try:
            config["statistics"][mode_key] = inner_mode
            config["statistics"][asc_key] = "true" if ascending else "false"
        except Exception:
            pass

    def reset_inner_sort_to_default(self, sort_mode: str):
        if self._is_pack_kind():
            # A pack order change brings the Pack-Grid in-group sort back to that order's default.
            def_mode, def_asc = default_pack_inner_sort(sort_mode)
            try:
                config["statistics"]["grid_pack_inner_sort_mode"] = def_mode
                config["statistics"]["grid_pack_inner_sort_ascending"] = "true" if def_asc else "false"
            except Exception:
                pass
            return
        eff_sort = sort_mode if sort_mode in GRID_SORT_MODES else "bp"
        def_mode, def_asc = default_inner_sort(eff_sort)
        try:
            config["statistics"]["grid_inner_sort_mode"] = def_mode
            config["statistics"]["grid_inner_sort_ascending"] = "true" if def_asc else "false"
        except Exception:
            pass

    def rebuild_grid_tiers(
        self,
        inner_sort_mode: str | None = None,
        inner_sort_ascending: bool | None = None,
    ):
        """Rebuild Grid tiers from current filters, search text, sort mode, and direction."""
        sort_mode = self._handler._sort_mode
        if sort_mode not in GRID_SORT_MODES and not self._is_pack_kind():
            sort_mode = "bp"
            self._handler._sort_mode = "bp"
            self._handler._pack_manager.pack_items_dirty = True
            self.reset_inner_sort_to_default("bp")

        cfg_inner_mode, cfg_inner_asc = self.get_inner_sort_settings()
        allowed = self.allowed_inner_modes()
        cand_inner_mode = (
            str(inner_sort_mode or "").strip().lower()
            if inner_sort_mode is not None
            else ""
        )
        if cand_inner_mode in allowed:
            eff_inner_mode = cand_inner_mode
            eff_inner_asc = (
                default_inner_sort_ascending(eff_inner_mode)
                if inner_sort_ascending is None
                else bool(inner_sort_ascending)
            )
        elif not cand_inner_mode:
            eff_inner_mode = cfg_inner_mode
            eff_inner_asc = cfg_inner_asc if inner_sort_ascending is None else bool(inner_sort_ascending)
        else:
            eff_inner_mode = cfg_inner_mode
            eff_inner_asc = cfg_inner_asc

        score_display_mode, pm_detail_enabled = self.get_score_display_settings()
        filters = self._handler._get_filter_params()
        self.grid_tiers = self._service.get_grid_tiers(
            sort_mode=sort_mode,
            sort_ascending=self._handler._sort_ascending,
            search_text=self._handler._search_text,
            filters=filters,
            score_display_mode=score_display_mode,
            pm_detail_enabled=pm_detail_enabled,
            inner_sort_mode=eff_inner_mode,
            inner_sort_ascending=eff_inner_asc,
            item_kind=self._handler._display_mode,
        )
        self.grid_tiers_kind = self._handler._display_mode
        self.grid_chart_count = sum(
            int(t.get("chartCount", 0)) for t in self.grid_tiers
        )
        if self.grid_tiers_kind == "pack":
            self.grid_item_count = len(self.grid_tiers)
        elif self.grid_tiers_kind == "song":
            self.grid_item_count = sum(
                int(t.get("songCount", 0)) for t in self.grid_tiers
            )
        else:
            self.grid_item_count = self.grid_chart_count
        self.grid_tiers_dirty = False
        self.grid_tiers_revision += 1

    def handle_grid_kind_changed(self):
        """Grid 보기 중 Pack/Song/Chart 전환: 새 종류로 tier를 다시 만들고 Grid 화면(맨 위)으로 돌아간다."""
        self.grid_tiers_dirty = True
        self.handle_enter_grid(from_list=False)

    def handle_enter_grid(self, from_list: bool = True, emit_view_style: bool = False):
        """Enter Grid mode: normalize sort mode if needed, reset drill-down to Grid view, and rebuild."""
        if self._is_pack_kind():
            # Pack-Grid orders packs with the Pack List sorts, where BP is spelled Level.
            if self._handler._sort_mode == "bp":
                self._handler._sort_mode = "level"
                self.grid_tiers_dirty = True
                self._handler._pack_manager.pack_items_dirty = True
        elif self._handler._sort_mode not in GRID_SORT_MODES:
            self._handler._sort_mode = "bp"
            self.reset_inner_sort_to_default("bp")
            self.grid_tiers_dirty = True
            self._handler._pack_manager.pack_items_dirty = True

        if self._handler._selected_song_db_id is not None:
            self._handler._last_selected_song_db_id = self._handler._selected_song_db_id

        target_song_id = (
            self._handler._selected_song_db_id
            if self._handler._selected_song_db_id is not None
            else self._handler._last_selected_song_db_id
        )
        target_diff = (
            self._handler._selected_difficulty
            if self._handler._display_mode == "chart"
            else -1
        )
        # A song opened from the Pack List (pack sub-song view) becomes the Pack-Grid highlight target.
        pack_song_id = (
            self._handler._selected_song_db_id
            if not self._handler._pack_manager.is_pack_detail_view
            else None
        )
        selected_pack_name = ""
        if (
            self._is_pack_kind()
            and self._handler._pack_manager.expanded_pack_ids
            and self._handler._pack_manager.current_pack
        ):
            selected_pack_name = str(
                self._handler._pack_manager.current_pack.get("name") or ""
            )

        self.is_grid_detail_view = True
        # Tiers built on a previous visit stay valid until a filter/sort/data change marks them dirty
        # or the item kind (chart/song/pack) differs from the one they were built for.
        if self.grid_tiers_kind != self._handler._display_mode:
            self.grid_tiers_dirty = True
        if self.grid_tiers_dirty:
            self.rebuild_grid_tiers()

        self._handler._selected_item = None
        self._handler._selected_song_db_id = None

        # Determine initial scroll target & active Pack-Grid pack
        next_scroll_target: dict[str, Any] = {}
        if self._is_pack_kind():
            matched_pack = ""
            if from_list and selected_pack_name:
                matched_pack = self.find_pack_tier_name(selected_pack_name)
            if matched_pack:
                self.active_grid_pack_name = matched_pack
                self._pending_scroll_req_id += 1
                if pack_song_id is not None:
                    next_scroll_target = self._song_scroll_target(
                        pack_song_id, -1, matched_pack, True
                    )
                else:
                    next_scroll_target = {
                        "kind": "pack",
                        "packName": matched_pack,
                        "reqId": self._pending_scroll_req_id,
                    }
            elif self.grid_tiers:
                first_pack = self.grid_tiers[0].get("pack") or {}
                self.active_grid_pack_name = str(
                    first_pack.get("name") or self.grid_tiers[0].get("title") or ""
                )
            else:
                self.active_grid_pack_name = ""
        elif from_list and target_song_id is not None:
            self._pending_scroll_req_id += 1
            next_scroll_target = self._song_scroll_target(
                target_song_id, target_diff, "", True
            )

        # Clear any stale scroll target before viewStyleChanged/displayModeChanged so
        # QML's onGridDashboardHeightChanged does not consume next_scroll_target before
        # onDisplayModeChanged clears the previous highlight.
        self._pending_scroll_target = {}

        if emit_view_style:
            self._handler.viewStyleChanged.emit()
        self._handler.displayModeChanged.emit()
        self._handler.isGridDetailViewChanged.emit()
        self._handler.gridViewOptionsChanged.emit()
        self._handler.gridTiersChanged.emit()
        self._pending_scroll_target = next_scroll_target
        self._handler.gridScrollTargetChanged.emit()
        self._handler.dataChanged.emit()
        self._handler.selectedItemChanged.emit()

    def select_grid_chart(self, song_db_id: Any, difficulty: int = 2):
        """Drill down from a GridChartCard into StatisticsSongDetailView with the chart's difficulty selected."""
        if hasattr(song_db_id, "toVariant"):
            song_db_id = song_db_id.toVariant()

        try:
            sid_int = int(song_db_id)
        except (ValueError, TypeError):
            sid_int = None

        song_data = None
        if sid_int is not None and sid_int in self._service.songs_data:
            song_data = self._service.songs_data[sid_int]
        elif sid_int is not None and sid_int in self._service.songs_by_db_id:
            song_data = self._service.songs_by_db_id[sid_int]
        elif song_db_id in self._service.songs_data:
            song_data = self._service.songs_data[song_db_id]
        elif song_db_id in self._service.songs_by_db_id:
            song_data = self._service.songs_by_db_id[song_db_id]

        if not song_data:
            return

        self.is_grid_detail_view = False
        filters = self._handler._get_filter_params()
        song_data_copy = dict(song_data)
        if sid_int is not None:
            song_data_copy.setdefault("song_db_id", sid_int)
        song_item = self._service.build_song_item(song_data_copy, filters=filters)
        self._handler._selected_item = song_item
        self._handler._selected_song_db_id = (
            song_item.get("songDbId") if song_item else sid_int
        )

        try:
            diff_int = int(difficulty)
        except (ValueError, TypeError):
            diff_int = 2
        if 0 <= diff_int <= 4:
            self._handler._selected_difficulty = diff_int

        self._handler._attach_details_to_selected()
        if self._handler._selected_song_db_id is not None:
            self._handler._last_selected_song_db_id = self._handler._selected_song_db_id

        self._handler.selectedItemChanged.emit()
        self._handler.isGridDetailViewChanged.emit()

    def return_to_grid_view(self):
        """Return from StatisticsSongDetailView back to StatisticsGridDetailView."""
        self.is_grid_detail_view = True
        if self._handler._selected_song_db_id is not None:
            self._handler._last_selected_song_db_id = self._handler._selected_song_db_id
        self._handler._selected_item = None
        self._handler._selected_song_db_id = None
        self._handler.isGridDetailViewChanged.emit()
        self._handler.selectedItemChanged.emit()

    def update_song_favorite_inplace(self, song_db_id: int, is_fav: bool) -> bool:
        """Update isSongFavorite in-place across all Grid cards matching songDbId without resetting scroll position."""
        updated = False
        for tier in self.grid_tiers:
            for c in tier.get("charts", []):
                if c.get("songDbId") == song_db_id:
                    c["isSongFavorite"] = is_fav
                    updated = True
        if updated:
            # QML keeps a converted copy keyed by revision; make the next refresh re-read the mutated tiers.
            self.grid_tiers_revision += 1
        return updated

    def update_pack_favorite_inplace(self, pack_name: str, is_fav: bool) -> bool:
        """Update a Pack-Grid tier's pack heart in place."""
        updated = False
        for tier in self.grid_tiers:
            pack = tier.get("pack")
            if pack and pack.get("name") == pack_name:
                pack["isPackFavorite"] = is_fav
                updated = True
        if updated:
            self.grid_tiers_revision += 1
        return updated

    def update_chart_favorite_inplace(self, arcaea_id: str, diff: int, is_fav: bool) -> bool:
        """Update isChartFavorite in-place across all Grid cards without resetting scroll position."""
        updated = False
        try:
            diff_int = int(diff)
        except (ValueError, TypeError):
            return False

        for tier in self.grid_tiers:
            for c in tier.get("charts", []):
                if c.get("arcaeaId") == arcaea_id and int(c.get("difficulty", -1)) == diff_int:
                    c["isChartFavorite"] = is_fav
                    c["isFavorite"] = is_fav
                    updated = True
        if updated:
            self.grid_tiers_revision += 1
        return updated

