"""Pure cross-source song linking engine (Sheet, Wiki, Arcaea Online)."""

from collections import defaultdict

from models.song_identity import artist_key, split_disambiguator, title_key
from models.song_sources import (
    AoObservation,
    AoUnit,
    Entity,
    LinkResult,
    SheetSong,
    WikiSong,
)


def build_ao_units(observations: list[AoObservation]) -> list[AoUnit]:
    """Group AO observations into song units by (arcaea_id, title_key(title_en))."""
    groups: dict[tuple[str, str], list[AoObservation]] = {}
    for obs in observations:
        key = (obs.arcaea_id, title_key(obs.title_en))
        groups.setdefault(key, []).append(obs)

    units: list[AoUnit] = []
    for (arcaea_id, _), items in groups.items():
        title_en = next((o.title_en for o in items if o.title_en), "")
        title_jp = next((o.title_jp for o in items if o.title_jp), "")
        artist = next((o.artist for o in items if o.artist), "")
        note_counts: dict[int, int | None] = {}
        for obs in items:
            if obs.difficulty not in note_counts or note_counts[obs.difficulty] is None:
                note_counts[obs.difficulty] = obs.note_count
        units.append(
            AoUnit(
                arcaea_id=arcaea_id,
                title_en=title_en,
                title_jp=title_jp,
                artist=artist,
                note_counts=note_counts,
            )
        )
    return units


def _compare_note_counts(sheet: SheetSong, ao: AoUnit) -> str:
    """Compare note counts across common difficulties: consistent, inconsistent, or unknown."""
    evidence = 0
    for diff in sheet.charts.keys() & ao.note_counts.keys():
        sheet_nc = sheet.charts[diff].note_count
        ao_nc = ao.note_counts[diff]
        if sheet_nc is None or ao_nc is None or ao_nc == 0:
            continue
        if sheet_nc != ao_nc:
            return "inconsistent"
        evidence += 1
    return "consistent" if evidence > 0 else "unknown"


def _entity_label(entity: Entity) -> str:
    if entity.sheet is not None:
        return entity.sheet.title
    if entity.ao is not None:
        return f"{entity.ao.arcaea_id} ({entity.ao.title_en})"
    if entity.wiki is not None:
        return entity.wiki.title
    return "<empty>"


def _apply_ao_id_map(
    sheet_songs: list[SheetSong],
    ao_units: list[AoUnit],
    sheets_by_key: dict[str, list[int]],
    ao_id_map: dict[str | tuple[str, int], str],
    warnings: list[str],
) -> tuple[dict[int, int], dict[int, int], set[int], set[int]]:
    """R1: Apply manual ao_id_map overrides with 1:1 conflict protection."""
    ao_by_id: dict[str, list[int]] = defaultdict(list)
    for idx, unit in enumerate(ao_units):
        ao_by_id[unit.arcaea_id].append(idx)

    proposals_by_sheet: dict[int, list[int]] = defaultdict(list)
    proposals_by_ao: dict[int, list[int]] = defaultdict(list)
    blocked_sheets: set[int] = set()
    blocked_aos: set[int] = set()

    for map_key, target_title in ao_id_map.items():
        t_key = title_key(target_title)
        s_candidates = sheets_by_key.get(t_key, []) if t_key else []
        if len(s_candidates) != 1:
            if len(s_candidates) > 1:
                blocked_sheets.update(s_candidates)
            warnings.append(
                f"[song-link] manual_map_missing: ao_id_map {map_key!r} -> "
                f"{target_title!r} (sheet candidates={len(s_candidates)})"
            )
            continue

        s_idx = s_candidates[0]
        if isinstance(map_key, tuple):
            aid, anchor = map_key
            a_candidates = [
                i
                for i in ao_by_id.get(aid, [])
                if anchor in ao_units[i].note_counts
            ]
            if not a_candidates and anchor in sheet_songs[s_idx].charts:
                sheet_diffs = sheet_songs[s_idx].charts.keys()
                a_candidates = [
                    i
                    for i in ao_by_id.get(aid, [])
                    if ao_units[i].note_counts.keys() & sheet_diffs
                ]
        else:
            a_candidates = list(ao_by_id.get(map_key, []))

        if not a_candidates:
            continue

        if len(a_candidates) == 1:
            chosen_ao = a_candidates[0]
        else:
            consistent = [
                i
                for i in a_candidates
                if _compare_note_counts(sheet_songs[s_idx], ao_units[i]) == "consistent"
            ]
            if len(consistent) == 1:
                chosen_ao = consistent[0]
            else:
                blocked_sheets.add(s_idx)
                blocked_aos.update(a_candidates)
                warnings.append(
                    f"[song-link] conflict: ao_id_map {map_key!r} -> {target_title!r} "
                    f"matched {len(a_candidates)} AO units (consistent={len(consistent)})"
                )
                continue

        proposals_by_sheet[s_idx].append(chosen_ao)
        proposals_by_ao[chosen_ao].append(s_idx)

    sheet_to_ao: dict[int, int] = {}
    ao_to_sheet: dict[int, int] = {}

    conflicted_sheets = {s for s, aos in proposals_by_sheet.items() if len(aos) > 1}
    conflicted_aos = {a for a, ss in proposals_by_ao.items() if len(ss) > 1}

    for s_idx in sorted(conflicted_sheets):
        blocked_sheets.add(s_idx)
        blocked_aos.update(proposals_by_sheet[s_idx])
        warnings.append(
            f"[song-link] conflict: manual ao_id_map assigned multiple AO units to "
            f"sheet {sheet_songs[s_idx].title!r}"
        )
    for a_idx in sorted(conflicted_aos):
        blocked_aos.add(a_idx)
        blocked_sheets.update(proposals_by_ao[a_idx])
        warnings.append(
            f"[song-link] conflict: manual ao_id_map assigned AO unit "
            f"{ao_units[a_idx].arcaea_id!r} to multiple sheet songs"
        )

    for s_idx, aos in proposals_by_sheet.items():
        if s_idx in conflicted_sheets or s_idx in blocked_sheets:
            continue
        a_idx = aos[0]
        if a_idx in conflicted_aos or a_idx in blocked_aos:
            continue
        sheet_to_ao[s_idx] = a_idx
        ao_to_sheet[a_idx] = s_idx

    return sheet_to_ao, ao_to_sheet, blocked_sheets, blocked_aos


def _link_sheets_to_ao(
    sheet_songs: list[SheetSong],
    ao_units: list[AoUnit],
    sheet_to_ao: dict[int, int],
    ao_to_sheet: dict[int, int],
    blocked_sheets: set[int],
    blocked_aos: set[int],
    warnings: list[str],
) -> None:
    """R2: Link remaining sheet songs to remaining AO units."""
    ao_by_title_key: dict[str, list[int]] = defaultdict(list)
    for a_idx, unit in enumerate(ao_units):
        if a_idx in ao_to_sheet or a_idx in blocked_aos:
            continue
        akey = title_key(unit.title_en)
        if akey:
            ao_by_title_key[akey].append(a_idx)

    proposals: dict[int, list[int]] = defaultdict(list)

    for s_idx, sheet in enumerate(sheet_songs):
        if s_idx in sheet_to_ao or s_idx in blocked_sheets:
            continue

        skey = title_key(sheet.title)
        candidates = ao_by_title_key.get(skey, []) if skey else []
        is_exact = True

        if not candidates:
            split = split_disambiguator(sheet.title)
            if split is not None:
                base_key = title_key(split[0])
                if base_key:
                    candidates = ao_by_title_key.get(base_key, [])
                    is_exact = False

        if not candidates:
            warnings.append(
                f"[song-link] sheet_unlinked: {sheet.title} (no AO candidate)"
            )
            continue

        consistent: list[int] = []
        unknown: list[int] = []
        for a_idx in candidates:
            status = _compare_note_counts(sheet, ao_units[a_idx])
            if status == "consistent":
                consistent.append(a_idx)
            elif status == "unknown":
                unknown.append(a_idx)

        remaining = consistent + unknown
        if not remaining:
            warnings.append(
                f"[song-link] sheet_unlinked: {sheet.title} (note count mismatch)"
            )
        elif len(remaining) == 1:
            if is_exact or len(consistent) == 1:
                proposals[remaining[0]].append(s_idx)
            else:
                warnings.append(
                    f"[song-link] sheet_unlinked: {sheet.title} "
                    f"(base key match without note count evidence)"
                )
        else:
            if len(consistent) == 1:
                proposals[consistent[0]].append(s_idx)
            else:
                warnings.append(
                    f"[song-link] sheet_unlinked: {sheet.title} "
                    f"(ambiguous AO candidates={len(remaining)}, consistent={len(consistent)})"
                )

    for a_idx, s_indices in proposals.items():
        if len(s_indices) == 1:
            s_idx = s_indices[0]
            sheet_to_ao[s_idx] = a_idx
            ao_to_sheet[a_idx] = s_idx
        else:
            unit = ao_units[a_idx]
            titles = [sheet_songs[i].title for i in s_indices]
            warnings.append(
                f"[song-link] conflict: AO unit {unit.arcaea_id} ({unit.title_en}) "
                f"matched multiple sheet songs: {titles}"
            )


def _enforce_disjoint_difficulties(entities: list[Entity], warnings: list[str]) -> None:
    """Ensure entities sharing an arcaea_id have pairwise disjoint difficulty sets."""
    by_aid: dict[str, list[Entity]] = defaultdict(list)
    for ent in entities:
        if ent.ao is not None:
            by_aid[ent.ao.arcaea_id].append(ent)

    detached_ao_entities: list[Entity] = []
    for aid, group in by_aid.items():
        if len(group) < 2:
            continue

        overlapping: list[Entity] = []
        overlap_diffs: set[int] = set()
        for i, e1 in enumerate(group):
            d1 = e1.difficulties
            has_overlap = False
            for j, e2 in enumerate(group):
                if i == j:
                    continue
                common = d1 & e2.difficulties
                if common:
                    has_overlap = True
                    overlap_diffs.update(common)
            if has_overlap:
                overlapping.append(e1)

        if overlapping:
            labels = [_entity_label(e) for e in overlapping]
            warnings.append(
                f"[song-link] overlap: arcaea_id={aid} has overlapping difficulties "
                f"{sorted(overlap_diffs)} across {labels}"
            )
            for ent in overlapping:
                if ent.sheet is not None and ent.ao is not None:
                    detached_ao = ent.ao
                    ent.ao = None
                    detached_ao_entities.append(Entity(sheet=None, ao=detached_ao, wiki=None))

    entities.extend(detached_ao_entities)


def _apply_wiki_exception_map(
    entities: list[Entity],
    wiki_songs: list[WikiSong],
    wiki_exception_map: dict[tuple[str, str], str],
    warnings: list[str],
) -> tuple[set[int], set[int], set[int], set[int]]:
    """R1 (Wiki): Apply manual wiki_exception_map overrides with 1:1 protection."""
    entity_by_sheet_key: dict[str, list[int]] = defaultdict(list)
    for e_idx, ent in enumerate(entities):
        if ent.sheet is not None:
            ekey = title_key(ent.sheet.title)
            if ekey:
                entity_by_sheet_key[ekey].append(e_idx)

    proposals_by_wiki: dict[int, list[int]] = defaultdict(list)
    proposals_by_entity: dict[int, list[int]] = defaultdict(list)
    blocked_wikis: set[int] = set()
    blocked_entities: set[int] = set()

    for (w_title, w_artist), target_title in wiki_exception_map.items():
        t_key = title_key(target_title)
        target_entities = entity_by_sheet_key.get(t_key, []) if t_key else []
        if len(target_entities) != 1:
            if len(target_entities) > 1:
                blocked_entities.update(target_entities)
            warnings.append(
                f"[song-link] manual_map_missing: wiki_exception_map {(w_title, w_artist)!r} -> "
                f"{target_title!r} (target entities={len(target_entities)})"
            )
            continue

        wt_key = title_key(w_title)
        wa_key = artist_key(w_artist)
        w_matches = [
            idx
            for idx, w in enumerate(wiki_songs)
            if title_key(w.title) == wt_key and artist_key(w.artist) == wa_key
        ]
        if not w_matches:
            continue
        if len(w_matches) > 1:
            blocked_wikis.update(w_matches)
            blocked_entities.add(target_entities[0])
            warnings.append(
                f"[song-link] conflict: wiki_exception_map {(w_title, w_artist)!r} "
                f"matched {len(w_matches)} wiki songs"
            )
            continue

        w_idx = w_matches[0]
        e_idx = target_entities[0]
        proposals_by_wiki[w_idx].append(e_idx)
        proposals_by_entity[e_idx].append(w_idx)

    wiki_linked: set[int] = set()
    entity_has_wiki: set[int] = set()

    conflicted_wikis = {w for w, es in proposals_by_wiki.items() if len(es) > 1}
    conflicted_entities = {e for e, ws in proposals_by_entity.items() if len(ws) > 1}

    for w_idx in sorted(conflicted_wikis):
        blocked_wikis.add(w_idx)
        blocked_entities.update(proposals_by_wiki[w_idx])
        warnings.append(
            f"[song-link] conflict: wiki_exception_map assigned wiki "
            f"{wiki_songs[w_idx].title!r} to multiple entities"
        )
    for e_idx in sorted(conflicted_entities):
        blocked_entities.add(e_idx)
        blocked_wikis.update(proposals_by_entity[e_idx])
        warnings.append(
            f"[song-link] conflict: wiki_exception_map assigned multiple wiki songs "
            f"to entity {_entity_label(entities[e_idx])!r}"
        )

    for w_idx, es in proposals_by_wiki.items():
        if w_idx in conflicted_wikis or w_idx in blocked_wikis:
            continue
        e_idx = es[0]
        if e_idx in conflicted_entities or e_idx in blocked_entities:
            continue
        entities[e_idx].wiki = wiki_songs[w_idx]
        wiki_linked.add(w_idx)
        entity_has_wiki.add(e_idx)

    return wiki_linked, entity_has_wiki, blocked_wikis, blocked_entities


def _link_wikis_to_entities(
    entities: list[Entity],
    wiki_songs: list[WikiSong],
    wiki_linked: set[int],
    entity_has_wiki: set[int],
    blocked_wikis: set[int],
    blocked_entities: set[int],
    warnings: list[str],
) -> None:
    """R3: Link remaining wiki songs to remaining entities."""
    exact_by_key: dict[str, list[int]] = defaultdict(list)
    base_by_key: dict[str, list[int]] = defaultdict(list)
    for e_idx, ent in enumerate(entities):
        exact_keys: set[str] = set()
        base_key = ""
        if ent.sheet is not None:
            sk = title_key(ent.sheet.title)
            if sk:
                exact_keys.add(sk)
            split = split_disambiguator(ent.sheet.title)
            if split is not None:
                base_key = title_key(split[0])
        if ent.ao is not None:
            ak = title_key(ent.ao.title_en)
            if ak and ak != base_key:
                exact_keys.add(ak)
        for k in exact_keys:
            exact_by_key[k].append(e_idx)
        if base_key and base_key not in exact_keys:
            base_by_key[base_key].append(e_idx)

    proposals: dict[int, list[int]] = defaultdict(list)

    for w_idx, w in enumerate(wiki_songs):
        if w_idx in wiki_linked or w_idx in blocked_wikis:
            continue

        w_key = title_key(w.title)
        exact_candidates = exact_by_key.get(w_key, []) if w_key else []
        base_candidates = base_by_key.get(w_key, []) if w_key else []
        candidates = exact_candidates + base_candidates
        if not candidates:
            warnings.append(
                f"[song-link] wiki_unlinked: {w.title} ({w.artist}) (no entity candidate)"
            )
            continue

        if len(candidates) == 1:
            if exact_candidates:
                target_e_idx = exact_candidates[0]
            else:
                cand_idx = base_candidates[0]
                cand_ao = entities[cand_idx].ao
                w_akey = artist_key(w.artist)
                # Reject only a positive artist contradiction; an unplayed sheet song (no AO
                # artist to compare) keeps the single base-key match so it still gets wiki metadata.
                if (
                    cand_ao is None
                    or not w_akey
                    or not artist_key(cand_ao.artist)
                    or artist_key(cand_ao.artist) == w_akey
                ):
                    target_e_idx = cand_idx
                else:
                    warnings.append(
                        f"[song-link] wiki_unlinked: {w.title} ({w.artist}) "
                        f"(base key match with conflicting artist)"
                    )
                    continue
        else:
            w_akey = artist_key(w.artist)
            artist_matches = [
                e_idx
                for e_idx in candidates
                if w_akey
                and entities[e_idx].ao is not None
                and artist_key(entities[e_idx].ao.artist) == w_akey
            ]
            if len(artist_matches) == 1:
                target_e_idx = artist_matches[0]
            else:
                warnings.append(
                    f"[song-link] wiki_unlinked: {w.title} ({w.artist}) "
                    f"(ambiguous entity candidates={len(candidates)}, artist matches={len(artist_matches)})"
                )
                continue

        if target_e_idx in entity_has_wiki or target_e_idx in blocked_entities:
            warnings.append(
                f"[song-link] wiki_unlinked: {w.title} ({w.artist}) "
                f"(target entity {_entity_label(entities[target_e_idx])} already linked or blocked)"
            )
            continue

        proposals[target_e_idx].append(w_idx)

    for e_idx, w_indices in proposals.items():
        if len(w_indices) == 1:
            w_idx = w_indices[0]
            entities[e_idx].wiki = wiki_songs[w_idx]
            wiki_linked.add(w_idx)
            entity_has_wiki.add(e_idx)
        else:
            titles = [wiki_songs[i].title for i in w_indices]
            warnings.append(
                f"[song-link] conflict: entity {_entity_label(entities[e_idx])} "
                f"matched multiple wiki songs: {titles}"
            )


def link_sources(
    sheet_songs: list[SheetSong],
    wiki_songs: list[WikiSong],
    ao_units: list[AoUnit],
    ao_id_map: dict[str | tuple[str, int], str],
    wiki_exception_map: dict[tuple[str, str], str],
) -> LinkResult:
    """Link Sheet, Wiki, and AO song sources into deterministic Entity records."""
    warnings: list[str] = []

    sheets_by_key: dict[str, list[int]] = defaultdict(list)
    for idx, sheet in enumerate(sheet_songs):
        k = title_key(sheet.title)
        if k:
            sheets_by_key[k].append(idx)

    for key, indices in sheets_by_key.items():
        if len(indices) > 1:
            titles = [sheet_songs[i].title for i in indices]
            warnings.append(
                f"[song-link] key_collision: sheet titles {titles} share key {key!r}"
            )

    # R1 & R2: Sheet <-> AO
    sheet_to_ao, ao_to_sheet, blocked_sheets, blocked_aos = _apply_ao_id_map(
        sheet_songs, ao_units, sheets_by_key, ao_id_map, warnings
    )
    _link_sheets_to_ao(
        sheet_songs,
        ao_units,
        sheet_to_ao,
        ao_to_sheet,
        blocked_sheets,
        blocked_aos,
        warnings,
    )

    entities: list[Entity] = []
    for s_idx, sheet in enumerate(sheet_songs):
        a_idx = sheet_to_ao.get(s_idx)
        entities.append(
            Entity(
                sheet=sheet,
                ao=ao_units[a_idx] if a_idx is not None else None,
                wiki=None,
            )
        )
    for a_idx, unit in enumerate(ao_units):
        if a_idx not in ao_to_sheet:
            entities.append(Entity(sheet=None, ao=unit, wiki=None))

    _enforce_disjoint_difficulties(entities, warnings)

    # R1 (Wiki) & R3: Wiki <-> Entity
    wiki_linked, entity_has_wiki, blocked_wikis, blocked_entities = _apply_wiki_exception_map(
        entities, wiki_songs, wiki_exception_map, warnings
    )
    _link_wikis_to_entities(
        entities,
        wiki_songs,
        wiki_linked,
        entity_has_wiki,
        blocked_wikis,
        blocked_entities,
        warnings,
    )

    # R4: Remaining standalone wiki entities and ao_only warnings
    for w_idx, w in enumerate(wiki_songs):
        if w_idx not in wiki_linked:
            entities.append(Entity(sheet=None, ao=None, wiki=w))

    for ent in entities:
        if ent.link_status == "ao_only" and ent.ao is not None:
            warnings.append(
                f"[song-link] ao_unlinked: {ent.ao.arcaea_id} ({ent.ao.title_en})"
            )

    return LinkResult(entities=entities, warnings=warnings)
