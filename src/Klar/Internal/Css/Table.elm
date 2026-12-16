module Klar.Internal.Css.Table exposing (css)

{-| The rules of `table`, part of the stylesheet of the package. Edit the CSS here;
`Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Table and pagination (Klar.Table, Klar.Pagination) - owned by the table group
    --
    -- Structure:
    --   .klar-table                     frame: border, radius, density variables
    --     .klar-table__toolbar          search, filter summary, tools (+ bulk bar on top)
    --     .klar-table__frame            positioning context for edge shadows / progress
    --       .klar-table__scroll         the scroll area (max-height, both axes)
    --         table.klar-table__table   table-layout: fixed, sticky header and footer
    --     .klar-table__footer           pagination
    -- ==========================================================================
    """
.klar-table {"""
        -- The small buttons of the head and rows (sort, filter, expand, group toggle):
        -- 24px is the smallest target, so compact keeps it and comfortable gets 28px.
        ++ """
  --_btn: 24px;
  --_row-h: var(--klar-row);
  --_head-h: var(--klar-row);
  --_cell-px: var(--klar-space-3);
  --_font: var(--klar-text-md);
  --_shadow: color-mix(in srgb, var(--klar-gray-900) 12%, transparent);
  position: relative;
  display: flex;
  flex-direction: column;
  min-width: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  overflow: clip;
  timeline-scope: --klar-table-x, --klar-table-y;
}
.klar-table--compact,
:where([data-klar-density="compact"]) .klar-table:where(:not(.klar-table--compact, .klar-table--comfortable)) {
  --_row-h: var(--klar-row-compact);
  --_head-h: var(--klar-row-compact);
  --_cell-px: var(--klar-space-2);
  --_font: var(--klar-text-sm);
}
.klar-table--comfortable,
:where([data-klar-density="comfortable"]) .klar-table:where(:not(.klar-table--compact, .klar-table--comfortable)) {
  --_row-h: var(--klar-row-comfortable);
  --_head-h: var(--klar-row);
  --_btn: 28px;
  --_cell-px: var(--klar-space-4);
}
.klar-table--fill { height: 100%; min-height: 0; flex: 1 1 auto; }
.klar-table--fill .klar-table__frame { display: flex; flex-direction: column; flex: 1 1 auto; min-height: 0; }
.klar-table--fill .klar-table__scroll { flex: 1 1 auto; min-height: 0; }"""
        -- ---- Toolbar ----------------------------------------------------------
        --
        -- The slot of the old-data marker: no box of its own (it holds the marker, or only
        -- a live region while the data is fresh).
        ++ """
.klar-table__notice { display: contents; }"""
        -- The tools and the bulk bar share one grid cell: the bar lies on top of the
        -- tools, and the toolbar is as tall as the taller of the two, so a bulk bar
        -- that wraps in a narrow table is never cut off.
        ++ """
.klar-table__toolbar {
  position: relative;
  display: grid;
  flex: none;
  border-bottom: 1px solid var(--klar-border);
}
.klar-table__toolbar > * {
  grid-area: 1 / 1;
  min-width: 0;
}
.klar-table__tools {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-2);
  min-height: calc(var(--klar-control) + var(--klar-space-4));
  padding: var(--klar-space-2) var(--klar-space-3);
}"""
        -- The bulk bar lies on top of the tools: same size, so nothing moves.
        ++ """
.klar-table__tools--covered { visibility: hidden; }"""
        -- "Ingen rader valgt": the band of a selectable table with no other tools,
        -- kept so the rows do not jump down when the first one is selected.
        ++ """
.klar-table__tools-note {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}"""
        -- A small basis, so the search box shrinks before the toolbar wraps.
        ++ """
.klar-table__search {
  flex: 1 1 160px;
  min-width: 140px;
  max-width: 320px;
}
.klar-table__filter-summary {
  display: flex;
  align-items: center;
  flex: none;
  gap: 2px;
}
.klar-table__filter-summary > .klar-anchor > .klar-button--secondary {
  --_bg: var(--klar-primary-subtle);
  --_fg: var(--klar-blue-700);
  --_border: var(--klar-primary-border);
  box-shadow: none;
}
.klar-table__filter-summary > .klar-anchor > .klar-button--secondary:hover {
  --_bg: var(--klar-primary-subtle-hover);
  --_border: var(--klar-blue-300);
}
.klar-table__tools-end {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1);
  margin-left: auto;
}
.klar-table__app-actions {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
}
.klar-table__app-actions:not(:first-child) {
  margin-left: var(--klar-space-1);
  padding-left: var(--klar-space-2);
  border-left: 1px solid var(--klar-border);
}
.klar-table__density {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  height: var(--klar-control);
  padding: 0 2px;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
}
.klar-table__density .klar-button[aria-pressed="true"],
.klar-table__density .klar-button[aria-pressed="true"]:hover {
  --_bg: var(--klar-primary-subtle);
  --_fg: var(--klar-primary);
}"""
        -- Count, prompt ("All 25 on this page are selected. Select all 3,000 results")
        -- and actions. When the table is narrow the actions wrap to a line of their
        -- own instead of squeezing the prompt to nothing.
        ++ """
.klar-table__bulk {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  align-content: center;
  gap: var(--klar-space-2) var(--klar-space-3);
  padding: var(--klar-space-2) var(--klar-space-3);
  background: var(--klar-primary-subtle);
  color: var(--klar-blue-800);
  animation: klar-fade-in var(--klar-dur) var(--klar-ease);
}"""
        -- Focused after "Velg alle N treff", which is replaced by a note.
        ++ """
.klar-table__bulk:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-table__bulk-count {
  flex: none;
  font-weight: var(--klar-weight-bold);
  white-space: nowrap;
}
.klar-table__bulk-prompt {
  display: flex;
  flex: 1 1 220px;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px var(--klar-space-2);
  min-width: 0;
  color: var(--klar-text-secondary);
}
.klar-table__bulk-prompt:empty { flex-basis: 0; }
.klar-table__bulk-actions {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  align-items: center;
  gap: var(--klar-space-2);
  margin-left: auto;
  max-width: 100%;
}"""
        -- ---- Scroll area and edge shadows ------------------------------------
        --
        -- A size container: the expanded detail is as wide as the visible table, and
        -- a narrow table lets its pinned column scroll (below).
        ++ """
.klar-table__frame {
  position: relative;
  min-height: 0;
  container: klar-table / inline-size;
}"""
        -- Scroll padding keeps a control that gets focus (Tab, Shift+Tab) clear of the
        -- sticky parts: the header on top, the totals row below, the pinned columns on
        -- the left (--_pin-w) and the end-pinned columns with the row menu on the
        -- right (--_pin-end-w, else --_menu-w); the table sets the widths. Without it the browser counts a control hidden under a
        -- sticky cell as visible and does not scroll.
        ++ """
.klar-table__scroll {
  overflow: auto;
  overscroll-behavior-x: contain;
  scroll-padding-top: var(--_head-h);
  scroll-padding-bottom: var(--_row-h);
  scroll-padding-inline-start: var(--_pin-w, 0px);
  scroll-padding-inline-end: var(--_pin-end-w, var(--_menu-w, 0px));
  scroll-timeline: --klar-table-x x, --klar-table-y y;
}"""
        -- The scroll area is where focus waits after "Try again" (never a tab stop).
        ++ """
.klar-table__scroll:focus { outline: none; }
.klar-table__scroll:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-table__edge {
  position: absolute;
  top: 0;
  bottom: 0;
  z-index: calc(var(--klar-z-sticky) + 4);
  width: 12px;
  pointer-events: none;
  opacity: 0;
}
.klar-table__edge--start { left: 0; background: linear-gradient(to right, var(--_shadow), transparent); }
.klar-table__edge--end { right: 0; background: linear-gradient(to left, var(--_shadow), transparent); }
.klar-table--pinned .klar-table__edge--start { display: none; }
.klar-table--pinned-end .klar-table__edge--end { display: none; }
@keyframes klar-table-show {
  from { opacity: 0; }
  to { opacity: 1; }
}
@keyframes klar-table-hide {
  from { opacity: 1; }
  to { opacity: 0; }
}
@keyframes klar-table-head-shadow {
  from { box-shadow: 0 0 0 0 transparent; }
  to { box-shadow: 0 3px 4px -3px var(--_shadow); }
}"""
        -- Scroll-driven: shadows appear only when there is something hidden on that
        -- side. Without support the table simply has no shadows.
        ++ """
@supports (animation-timeline: scroll()) {
  .klar-table__edge--start {
    animation: klar-table-show linear both;
    animation-timeline: --klar-table-x;
    animation-range: 0px 24px;
  }
  .klar-table__edge--end {
    animation: klar-table-hide linear both;
    animation-timeline: --klar-table-x;
    animation-range: calc(100% - 24px) 100%;
  }
  .klar-table__cell--pin-edge::after {
    animation: klar-table-show linear both;
    animation-timeline: --klar-table-x;
    animation-range: 0px 24px;
  }
  .klar-table__cell--pin-edge-end::after {
    animation: klar-table-hide linear both;
    animation-timeline: --klar-table-x;
    animation-range: calc(100% - 24px) 100%;
  }
  .klar-table__th {
    animation: klar-table-head-shadow linear both;
    animation-timeline: --klar-table-y;
    animation-range: 0px 16px;
  }
}"""
        -- ---- Table -------------------------------------------------------------
        ++ """
.klar-table__table {
  width: 100%;
  table-layout: fixed;
  border-collapse: separate;
  border-spacing: 0;
  font-size: var(--_font);
}
.klar-table__th {
  position: sticky;
  top: 0;
  z-index: calc(var(--klar-z-sticky) + 2);
  height: var(--_head-h);
  padding: 0 var(--_cell-px);
  background: var(--klar-gray-50);
  border-bottom: 1px solid var(--klar-border);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-bold);
  line-height: var(--klar-leading-tight);
  text-align: left;
  white-space: nowrap;
  vertical-align: middle;
}
.klar-table__th--right { text-align: right; }
.klar-table__th--center { text-align: center; }"""
        -- Short separators between header cells make clear which icons belong to
        -- which column.
        ++ """
.klar-table__th + .klar-table__th::before {
  content: "";
  position: absolute;
  top: 25%;
  bottom: 25%;
  left: 0;
  width: 1px;
  background: var(--klar-border);
  pointer-events: none;
}
.klar-table__th--select + .klar-table__th::before,
.klar-table__th--expand + .klar-table__th::before,
.klar-table__th--menu::before { display: none; }"""
        -- A header with an open popup is lifted above everything, so its popup and
        -- click-away layer are not trapped under other sticky cells.
        ++ """
.klar-table__th--open,
.klar-table__th:has(.klar-layer),
.klar-table__cell--pinned:has(.klar-layer),
.klar-table__cell--pinned-end:has(.klar-layer) {
  z-index: var(--klar-z-popup);
}
.klar-table__heading {
  display: flex;
  align-items: center;
  gap: 2px;
  min-width: 0;
}
.klar-table__heading--right { justify-content: flex-end; }
.klar-table__heading--center { justify-content: center; }
.klar-table__sort {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
  max-width: 100%;
  height: var(--_btn);
  margin: 0 -6px;
  padding: 0 6px;
  border: 0;
  border-radius: var(--klar-radius);
  background: transparent;
  color: inherit;
  font: inherit;
  text-align: inherit;
  cursor: pointer;
}
.klar-table__sort:hover { background: var(--klar-gray-150); color: var(--klar-text); }
.klar-table__sort:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-table__title,
.klar-table__label {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-table__label { display: block; }
.klar-table__sort-icon {
  display: inline-flex;
  align-items: center;
  gap: 1px;
  flex: none;
  color: var(--klar-text-muted);
  opacity: 0.45;
}
.klar-table__sort:hover .klar-table__sort-icon,
.klar-table__sort:focus-visible .klar-table__sort-icon { opacity: 0.85; }
.klar-table__sort-icon--active,
.klar-table__sort:hover .klar-table__sort-icon--active {
  color: var(--klar-primary);
  opacity: 1;
}
.klar-table__sort-order {
  font-size: var(--klar-text-2xs);
  font-weight: var(--klar-weight-bold);
  line-height: 1;
  font-variant-numeric: tabular-nums;
}
.klar-table__filter { flex: none; }
.klar-table__filter-button {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: var(--_btn);
  height: var(--_btn);
  padding: 0;
  border: 0;
  border-radius: var(--klar-radius);
  background: transparent;
  color: var(--klar-text-muted);
  cursor: pointer;
}
.klar-table__filter-button:hover,
.klar-table__filter-button[aria-expanded="true"] {
  background: var(--klar-gray-150);
  color: var(--klar-text);
}
.klar-table__filter-button:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-table__filter-button--active,
.klar-table__filter-button--active:hover {
  background: var(--klar-primary-subtle);
  color: var(--klar-primary);
}
.klar-table__filter-button--active::after {
  content: "";
  position: absolute;
  top: 2px;
  right: 2px;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--klar-primary);
  box-shadow: 0 0 0 1.5px var(--klar-gray-50);
}"""
        -- ---- Body cells --------------------------------------------------------
        ++ """
.klar-table__td {
  height: var(--_row-h);
  padding: 0 var(--_cell-px);
  background: var(--klar-surface);
  border-bottom: 1px solid var(--klar-border-subtle);
  color: var(--klar-text);
  line-height: var(--klar-leading-tight);
  vertical-align: middle;
}
.klar-table__td--right { text-align: right; }
.klar-table__td--center { text-align: center; }
.klar-table__cell {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-table__td--wrap .klar-table__cell {
  padding: 6px 0;
  white-space: normal;
  overflow-wrap: anywhere;
  line-height: var(--klar-leading);
}
.klar-table__td--right .klar-skeleton { margin-left: auto; }
.klar-table__td--center .klar-skeleton { margin-inline: auto; }
.klar-table__empty { color: var(--klar-text-disabled); }"""
        -- The link of a Table.link column: the cell clips overflow, so its focus ring is drawn inside.
        ++ """
.klar-table__link:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; border-radius: var(--klar-radius); }
.klar-table__body > tr:last-child > .klar-table__td { border-bottom-color: transparent; }"""
        -- ---- Rows: zebra < hover < selected ------------------------------------
        ++ """
.klar-table--zebra .klar-table__row--alt > .klar-table__td { background: var(--klar-gray-50); }
.klar-table__row { touch-action: manipulation; }
@media (hover: hover) {
  .klar-table__row:hover > .klar-table__td { background: var(--klar-surface-hover); }
  .klar-table--zebra .klar-table__row:hover > .klar-table__td { background: var(--klar-gray-100); }
}
.klar-table__row--selected > .klar-table__td { background: var(--klar-primary-subtle); }
@media (hover: hover) {
  .klar-table__row--selected:hover > .klar-table__td { background: var(--klar-primary-subtle-hover); }
  .klar-table__row--skeleton:hover > .klar-table__td { background: var(--klar-surface); }
}
.klar-table__row--clickable { cursor: pointer; }"""
        -- a row of a block of a server table that could not be loaded
        ++ """
.klar-table__failed-cell { color: var(--klar-text-muted); }
.klar-table__row--failed .klar-table__failed-cell { white-space: nowrap; }
.klar-table__failed-text { margin-inline-end: var(--klar-space-2); }
.klar-table__row--disabled > .klar-table__td { color: var(--klar-text-disabled); }
.klar-table__row--disabled .klar-badge,
.klar-table__row--disabled .klar-status { opacity: 0.6; }"""
        -- The focus ring is drawn on the cells: an outline on the row would be
        -- painted under the sticky (pinned) cells.
        ++ """
.klar-table__row:focus-visible { outline: none; }
.klar-table__row:focus-visible > .klar-table__td {
  box-shadow: inset 0 2px 0 var(--klar-focus-color), inset 0 -2px 0 var(--klar-focus-color);
}
.klar-table__row:focus-visible > .klar-table__td:first-child {
  box-shadow: inset 2px 0 0 var(--klar-focus-color), inset 0 2px 0 var(--klar-focus-color), inset 0 -2px 0 var(--klar-focus-color);
}
.klar-table__row:focus-visible > .klar-table__td:last-child {
  box-shadow: inset -2px 0 0 var(--klar-focus-color), inset 0 2px 0 var(--klar-focus-color), inset 0 -2px 0 var(--klar-focus-color);
}
.klar-table__row--expanded > .klar-table__td { border-bottom-color: var(--klar-border-subtle); }
.klar-table__row--tone > .klar-table__td:first-child { box-shadow: inset 3px 0 0 var(--_tone); }
.klar-table__row--neutral { --_tone: var(--klar-gray-400); }
.klar-table__row--primary,
.klar-table__row--info { --_tone: var(--klar-primary); }
.klar-table__row--success { --_tone: var(--klar-green-500); }
.klar-table__row--warning { --_tone: var(--klar-amber-500); }
.klar-table__row--danger { --_tone: var(--klar-red-500); }"""
        -- The row whose details are open elsewhere (Table.currentRow): under the
        -- selection, over hover and zebra (the .klar-table prefix outweighs their
        -- three classes), with a bar at its start. A toned row that is current shows
        -- both bars: the tone at the edge, the current bar inside it.
        ++ """
.klar-table .klar-table__row--current > .klar-table__td { background: var(--klar-surface-active); }
.klar-table .klar-table__row--current > .klar-table__td:first-child { box-shadow: inset 3px 0 0 var(--klar-primary); }
.klar-table .klar-table__row--current.klar-table__row--tone > .klar-table__td:first-child {
  box-shadow: inset 3px 0 0 var(--_tone), inset 6px 0 0 var(--klar-primary);
}
.klar-table .klar-table__row--current.klar-table__row--selected > .klar-table__td { background: var(--klar-primary-subtle-hover); }"""
        -- Windows high contrast drops backgrounds and box-shadows: the focused,
        -- selected, current and toned rows and the active sort and filter are drawn
        -- with system colors instead (the progress line is below).
        ++ """
@media (forced-colors: active) {
  .klar-table__row:focus-visible > .klar-table__td {
    outline: 2px solid Highlight;
    outline-offset: -2px;
  }
  .klar-table__row--selected > .klar-table__td {
    background: Highlight;
    color: HighlightText;
  }
  .klar-table__row--selected:focus-visible > .klar-table__td { outline-color: CanvasText; }
  .klar-table__link:focus-visible { outline-color: Highlight; }
  .klar-table__row--selected .klar-table__link { color: HighlightText; }
  .klar-table__row--selected .klar-table__link:focus-visible { outline-color: CanvasText; }
  .klar-table__row--tone > .klar-table__td:first-child { border-inline-start: 3px solid CanvasText; }"""
        -- the current bar (over a tone bar); on a selected row, whose background is
        -- Highlight, it is drawn in HighlightText
        ++ """
  .klar-table .klar-table__row--current > .klar-table__td:first-child { border-inline-start: 3px solid Highlight; }
  .klar-table .klar-table__row--current.klar-table__row--selected > .klar-table__td:first-child { border-inline-start-color: HighlightText; }
  .klar-table__row--disabled > .klar-table__td { color: GrayText; }"""
        -- Table.progress and Table.trend keep their palette colors (forced-color-adjust:
        -- none); on the Highlight of a selected row they are drawn in HighlightText
        ++ """
  .klar-table__row--selected .klar-chart__line,
  .klar-table__row--selected .klar-chart__point,
  .klar-table__row--selected .klar-progress__bar { background: HighlightText; }
  .klar-table__row--selected .klar-progress__track { outline-color: HighlightText; }
  .klar-table__sort-icon--active {
    color: Highlight;
    opacity: 1;
  }
  .klar-table__filter-button--active {
    outline: 1px solid Highlight;
    outline-offset: -1px;
  }
  .klar-table__filter-button--active::after {
    forced-color-adjust: none;
    background: Highlight;
    box-shadow: none;
  }
}"""
        -- ---- Pinned columns -----------------------------------------------------
        --
        -- Each pinned cell gets its offset from its edge (--_pin-left, --_pin-right):
        -- the system columns and the pinned columns between it and the edge. The
        -- innermost pinned cell of each side carries the shadow (pin-edge).
        ++ """
.klar-table__cell--pinned {
  position: sticky;
  left: var(--_pin-left, 0px);
  z-index: var(--klar-z-sticky);
}
.klar-table__cell--pinned-end {
  position: sticky;
  right: var(--_pin-right, 0px);
  z-index: var(--klar-z-sticky);
}
.klar-table__th.klar-table__cell--pinned,
.klar-table__th.klar-table__cell--pinned-end { z-index: calc(var(--klar-z-sticky) + 3); }
.klar-table__cell--pin-edge-end::after {
  content: "";
  position: absolute;
  top: 0;
  bottom: -1px;
  left: -12px;
  width: 12px;
  pointer-events: none;
  background: linear-gradient(to left, var(--_shadow), transparent);
  opacity: 0;
}"""
        -- The end-pinned columns carry the shadow for the row menu after them.
        ++ """
.klar-table--pinned-end .klar-table__td--menu::after,
.klar-table--pinned-end .klar-table__th--menu::after { display: none; }
.klar-table__cell--pin-edge::after {
  content: "";
  position: absolute;
  top: 0;
  bottom: -1px;
  right: -12px;
  width: 12px;
  pointer-events: none;
  background: linear-gradient(to right, var(--_shadow), transparent);
  opacity: 0;
}"""
        -- In a narrow table (a phone, a side panel) the pinned column with the select
        -- and expand columns would cover nearly all of the scroll area, and the other
        -- columns could not be seen at all: there it scrolls with the rest.
        ++ """
@container klar-table (max-width: 480px) {
  .klar-table__cell--pinned { left: auto; }
  .klar-table__cell--pinned-end { right: auto; }
  .klar-table__cell--pin-edge::after,
  .klar-table__cell--pin-edge-end::after { display: none; }
  .klar-table--pinned .klar-table__edge--start { display: block; }
  .klar-table--pinned-end .klar-table__edge--end { display: block; }
  .klar-table--pinned-end .klar-table__td--menu::after,
  .klar-table--pinned-end .klar-table__th--menu::after { display: block; }
  .klar-table__scroll {
    scroll-padding-inline-start: 0px;
    scroll-padding-inline-end: var(--_menu-w, 0px);
  }
}"""
        -- ---- System columns: select, expand, row menu ---------------------------
        ++ """
.klar-table__td--select,
.klar-table__th--select,
.klar-table__td--expand,
.klar-table__th--expand {
  padding: 0;
  text-align: center;
}
.klar-table__td--select > .klar-check,
.klar-table__th--select > .klar-check {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 100%;
  min-height: calc(var(--_row-h) - 1px);
}
.klar-table__th--select > .klar-check { min-height: calc(var(--_head-h) - 1px); }
.klar-table__expand {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: var(--_btn);
  height: var(--_btn);
  padding: 0;
  border: 0;
  border-radius: var(--klar-radius);
  background: transparent;
  color: var(--klar-text-secondary);
  vertical-align: middle;
  cursor: pointer;
}
.klar-table__expand:hover { background: var(--klar-gray-150); color: var(--klar-text); }
.klar-table__expand:disabled,
.klar-table__expand:disabled:hover { background: transparent; color: var(--klar-text-disabled); cursor: default; }
.klar-table__expand .klar-icon { transition: transform var(--klar-dur) var(--klar-ease); }
.klar-table__expand--open .klar-icon { transform: rotate(90deg); }"""
        -- A group row of a grouped table (groupBy): one cell over every column, with the toggle,
        -- the group's name and its number of rows, one line high (a table that scrolls counts it as
        -- a row of the row height).
        ++ """
.klar-table__group-row { background: var(--klar-surface-subtle); cursor: pointer; }
.klar-table__group { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.klar-table__group-inner { display: flex; align-items: center; gap: var(--klar-space-2); min-width: 0; }
.klar-table__group-title { font-weight: var(--klar-weight-bold); overflow: hidden; text-overflow: ellipsis; }
.klar-table__group-count { color: var(--klar-text-secondary); }
.klar-table__group-aggregate { color: var(--klar-text-secondary); }"""
        -- the aggregate of a first column with a footer, at the end of the name cell
        ++ """
.klar-table__group-aggregate--inline { margin-inline-start: auto; flex-shrink: 0; white-space: nowrap; }"""
        -- The subtotal row at the end of an open group (groupSubtotals): the cells of a group
        -- row, below the group's rows, with a line above it; one line high like any row.
        ++ """
.klar-table__subtotal-row { background: var(--klar-surface-subtle); }"""
        -- a line drawn inside the cells, so the row keeps the row height a table that scrolls counts on
        ++ """
.klar-table__subtotal-row > .klar-table__td { box-shadow: inset 0 1px 0 var(--klar-border); }
.klar-table__subtotal-row .klar-table__group-aggregate { color: var(--klar-text); font-weight: var(--klar-weight-bold); }
.klar-table__group-toggle {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: var(--_btn);
  height: var(--_btn);
  padding: 0;
  border: 0;
  border-radius: var(--klar-radius);
  background: transparent;
  color: var(--klar-text-secondary);
  cursor: pointer;
}
.klar-table__group-toggle:hover { background: var(--klar-gray-150); color: var(--klar-text); }
.klar-table__group-toggle .klar-icon { transform: rotate(90deg); transition: transform var(--klar-dur) var(--klar-ease); }
.klar-table__group-row--collapsed .klar-table__group-toggle .klar-icon { transform: none; }
.klar-table__td--menu,
.klar-table__th--menu {
  padding: 0 var(--klar-space-1);
  text-align: center;
}
.klar-table__td--menu .klar-menu { vertical-align: middle; }"""
        -- The row menu stays at the right edge while the columns scroll sideways: in
        -- a wide table it would otherwise be a long scroll away. A shadow on its left
        -- edge shows that columns continue underneath. Like the pinned column, the
        -- cell is lifted while its menu is open, so the popup is not painted under
        -- the sticky cells of the rows below.
        ++ """
.klar-table__td--menu,
.klar-table__th--menu {
  position: sticky;
  right: 0;
}
.klar-table__td--menu { z-index: var(--klar-z-sticky); }
.klar-table__th--menu { z-index: calc(var(--klar-z-sticky) + 3); }
.klar-table__td--menu:has(.klar-layer) { z-index: var(--klar-z-popup); }
.klar-table__td--menu::after,
.klar-table__th--menu::after {
  content: "";
  position: absolute;
  top: 0;
  bottom: -1px;
  left: -12px;
  width: 12px;
  pointer-events: none;
  background: linear-gradient(to left, var(--_shadow), transparent);
  opacity: 0;
}
.klar-table__frame:has(.klar-table__th--menu) .klar-table__edge--end { display: none; }
@supports (animation-timeline: scroll()) {
  .klar-table__td--menu::after,
  .klar-table__th--menu::after {
    animation: klar-table-hide linear both;
    animation-timeline: --klar-table-x;
    animation-range: calc(100% - 24px) 100%;
  }
}
.klar-table__controls {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  vertical-align: middle;
}
.klar-table__bool { display: inline-flex; align-items: center; vertical-align: middle; }
.klar-table__bool--yes { color: var(--klar-success); }
.klar-table__bool--no { color: var(--klar-text-disabled); }"""
        -- Table.progress: a small Klar.Progress bar (its own colors and high-contrast
        -- outline) and the percentage, which keeps a fixed slot so the bars line up.
        ++ """
.klar-table__meter {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  min-width: 0;
}
.klar-table__meter-bar { flex: 1 1 auto; min-width: 0; }
.klar-table__meter-value {
  flex: none;
  min-width: 5.5ch;
  text-align: right;
  color: var(--klar-text-secondary);
}"""
        -- ---- Expanded detail ----------------------------------------------------
        ++ """
.klar-table__detail {
  padding: 0;
  background: var(--klar-surface-subtle);
  border-bottom: 1px solid var(--klar-border);
}"""
        -- The detail spans every column, but is laid out in the visible width of the
        -- scroll area and stays there while the columns scroll sideways; otherwise
        -- its fields spread over a wide table and half of them are out of view.
        ++ """
.klar-table__detail-inner {
  position: sticky;
  left: 0;
  width: 100cqw;
  max-width: 100%;
  padding: var(--klar-space-3) var(--_cell-px) var(--klar-space-4) calc(var(--_indent, 0px) + var(--_cell-px));
  box-shadow: inset 3px 0 0 var(--klar-primary-border);
  white-space: normal;
  animation: klar-fade-in var(--klar-dur) var(--klar-ease);
}"""
        -- ---- Loading, empty and error states -----------------------------------
        ++ """
.klar-table__state-cell {
  padding: 0;
  background: var(--klar-surface);
}"""
        -- Centered in the visible part of the scroll area, even when the table is
        -- wider: sticky insets are relative to the scroll area.
        ++ """
.klar-table__state {
  position: sticky;
  left: 50%;
  width: max-content;
  max-width: min(560px, 92vw);
  transform: translateX(-50%);
  white-space: normal;
}
.klar-table--refreshing .klar-table__body .klar-table__cell,
.klar-table--refreshing .klar-table__body .klar-check,
.klar-table--refreshing .klar-table__body .klar-table__expand {
  opacity: 0.8;
  transition: opacity var(--klar-dur) var(--klar-ease);
}
.klar-table__progress {
  position: absolute;
  top: calc(var(--_head-h) - 1px);
  left: 0;
  right: 0;
  z-index: calc(var(--klar-z-sticky) + 3);
  height: 2px;
  overflow: hidden;
  background: var(--klar-primary-subtle);
  pointer-events: none;
}
.klar-table__progress::after {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  width: 25%;
  background: var(--klar-primary);
  animation: klar-table-progress 1.2s var(--klar-ease) infinite;
}
@keyframes klar-table-progress {
  from { transform: translateX(-100%); }
  to { transform: translateX(400%); }
}
@media (forced-colors: active) {
  .klar-table__progress { background: Canvas; }
  .klar-table__progress::after {
    forced-color-adjust: none;
    background: Highlight;
  }
}"""
        -- ---- Footer row (totals) and footer bar ---------------------------------
        ++ """
.klar-table__foot .klar-table__td {
  position: sticky;
  bottom: 0;
  z-index: calc(var(--klar-z-sticky) + 1);
  background: var(--klar-gray-50);
  border-top: 1px solid var(--klar-border);
  border-bottom: 0;
  font-weight: var(--klar-weight-medium);
}
.klar-table__foot .klar-table__cell--pinned { z-index: calc(var(--klar-z-sticky) + 3); }"""
        -- A total is never cut with an ellipsis: when a sum does not fit next to its label
        -- the label stays on one line and the sum on the next (and a number wider than
        -- the column breaks only as the last resort).
        ++ """
.klar-table__foot .klar-table__cell {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  column-gap: 6px;
  overflow: visible;
  text-overflow: clip;
  white-space: nowrap;
  padding-block: var(--klar-space-1);
  line-height: var(--klar-leading-tight);
}
.klar-table__foot .klar-table__td--right .klar-table__cell { justify-content: flex-end; }
.klar-table__foot .klar-table__td--center .klar-table__cell { justify-content: center; }
.klar-table__foot .klar-table__aggregate { max-width: 100%; overflow-wrap: anywhere; }
.klar-table__aggregate-label {
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-bold);
  letter-spacing: 0.04em;
  text-transform: uppercase;
  color: var(--klar-text-muted);
}
.klar-table__aggregate { font-variant-numeric: tabular-nums; }
.klar-table__footer {
  display: flex;
  align-items: center;
  flex: none;
  min-height: calc(var(--klar-control-sm) + var(--klar-space-4));
  padding: var(--klar-space-2) var(--klar-space-3);
  border-top: 1px solid var(--klar-border);
  background: var(--klar-surface);
}
.klar-table__footer-loading {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}"""
        -- The rows in view of a long table, in the place of the page controls.
        ++ """
.klar-table__footer-range {
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}"""
        -- ---- A table that scrolls (Table.virtual) -------------------------------
        --
        -- Only the rows in view are drawn, and the room of the others is one empty row
        -- above and one below. For that to be exact, every row is as high as the table
        -- says (--_row-h is set on the table), so a long value is cut, not wrapped.
        ++ """
.klar-table__spacer-body td {
  padding: 0;
  border: 0;
  background: transparent;
}"""
        -- Every chunk of rows is a body of its own, and each of them has a last row.
        ++ """
.klar-table--virtual .klar-table__body > tr:last-child > .klar-table__td {
  border-bottom-color: var(--klar-border-subtle);
}
.klar-table--virtual .klar-table__td--wrap .klar-table__cell {
  padding: 0;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  line-height: var(--klar-leading-tight);
}"""
        -- ---- Popovers (filters, columns, export) --------------------------------
        ++ """
.klar-table__popover {
  display: flex;
  flex-direction: column;
  width: 288px;
  max-width: calc(100vw - 16px);
  padding: 0;
  overflow: hidden;
  outline: none;
  color: var(--klar-text);
  font-size: var(--klar-text-md);
  font-weight: var(--klar-weight);
  line-height: var(--klar-leading);
  text-align: left;
  white-space: normal;
  cursor: default;
}"""
        -- A long list of values or columns makes the popover taller than the room
        -- below or above a header in the middle of the window, and then neither the
        -- base position nor the flips fit and it would be cut off at the bottom and
        -- the right. Here it opens on the side with the most room and shrinks to fit:
        -- the list scrolls, the title and "Ferdig" stay. On a phone it may also be
        -- centred on its button.
        ++ """
@position-try --klar-table-pop-below {
  position-area: bottom span-all;
  margin: 4px 0;
}
@position-try --klar-table-pop-above {
  position-area: top span-all;
  margin: 4px 0;
}
@supports (position-area: bottom) and (position-try-order: most-height) {
  .klar-table__popover,
  .klar-table__popover.klar-popup--end {
    top: auto;
    right: auto;
    bottom: auto;
    left: auto;
    margin: 4px 0;
    max-height: calc(100% - 8px);
    position-area: bottom span-right;
    position-try-order: most-height;
    position-try-fallbacks: flip-block, flip-inline, flip-block flip-inline, --klar-table-pop-below, --klar-table-pop-above;
  }
  .klar-table__popover.klar-popup--end { position-area: bottom span-left; }
}
.klar-table__popover-title,
.klar-table__popover-foot,
.klar-table__popover-note--foot { flex: none; }
.klar-table__popover-body {
  flex: 0 1 auto;
  min-height: 0;
  overflow-y: auto;
}
.klar-table__popover-body > .klar-table__options {
  flex: 0 1 auto;
  min-height: 84px;
}
.klar-table__popover-title {
  padding: var(--klar-space-3) var(--klar-space-3) 0;
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-bold);
  color: var(--klar-text);
}
.klar-table__popover-body {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  padding: var(--klar-space-2) var(--klar-space-3) var(--klar-space-3);
}
.klar-table__popover-body--flush { gap: 0; padding: var(--klar-space-2) var(--klar-space-1) var(--klar-space-1); }
.klar-table__popover-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-2);
  padding: var(--klar-space-2) var(--klar-space-3);
  border-top: 1px solid var(--klar-border-subtle);
  background: var(--klar-surface-subtle);
}
.klar-table__popover-note {
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}
.klar-table__popover-note--foot {
  padding: var(--klar-space-2) var(--klar-space-3);
  border-top: 1px solid var(--klar-border-subtle);
  background: var(--klar-surface-subtle);
}
.klar-table__options {
  display: flex;
  flex-direction: column;
}
.klar-table__options--scroll {
  max-height: 252px;
  margin: 0 calc(-1 * var(--klar-space-3));
  padding: 0 var(--klar-space-3);
  overflow: auto;
  overscroll-behavior: contain;
}
.klar-table__option {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  min-height: 28px;
}
.klar-table__option > .klar-check {
  flex: 1 1 auto;
  min-width: 0;
  padding: 5px 0;
}
.klar-table__option .klar-check__text { min-width: 0; }
.klar-table__option .klar-check__label {
  display: block;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-table__option-count {
  flex: none;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}
.klar-table__option-actions {
  display: flex;
  gap: var(--klar-space-3);
  font-size: var(--klar-text-sm);
}
.klar-table__option-actions .klar-button--link { font-size: var(--klar-text-sm); }
.klar-table__range {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: var(--klar-space-2);
  align-items: start;
}
.klar-table__chips {
  display: flex;
  flex-wrap: wrap;
  gap: var(--klar-space-1);
}
.klar-table__chips .klar-tag { max-width: 100%; }
.klar-table__export-option {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  width: 100%;
  height: 34px;
  padding: 0 var(--klar-space-2);
  border: 0;
  border-radius: var(--klar-radius);
  background: transparent;
  color: var(--klar-text);
  font: inherit;
  text-align: start;
  text-decoration: none;
  cursor: pointer;
}
.klar-table__export-option:hover,
.klar-table__export-option:focus-visible {
  background: var(--klar-gray-100);
  text-decoration: none;
}
.klar-table__export-option:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-table__export-option .klar-icon { color: var(--klar-text-secondary); }
.klar-table__export-label { flex: 1 1 auto; }
.klar-table__export-count {
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}"""
        -- ==========================================================================
        -- Pagination
        -- ==========================================================================
        ++ """
.klar-pagination {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-2) var(--klar-space-4);
  width: 100%;
  min-width: 0;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-secondary);
}
.klar-pagination__summary {
  color: var(--klar-text);
  white-space: nowrap;
}
.klar-pagination__size,
.klar-pagination__jump {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  white-space: nowrap;
}
.klar-pagination__select {
  position: relative;
  display: inline-flex;
  align-items: center;
}
.klar-pagination__select-control {
  height: var(--klar-control-sm);
  padding: 0 24px 0 8px;
  border: 1px solid var(--klar-border-strong);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
  color: var(--klar-text);
  font-size: var(--klar-text-sm);
  -webkit-appearance: none;
  appearance: none;
  cursor: pointer;
}
.klar-pagination__select-control:hover { border-color: var(--klar-gray-400); }
.klar-pagination__select-control:focus-visible,
.klar-pagination__jump-input:focus {
  outline: none;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}
.klar-pagination__select-control:disabled,
.klar-pagination__select-control[aria-disabled="true"],
.klar-pagination__jump-input:disabled,
.klar-pagination__jump-input[aria-disabled="true"] {
  background: var(--klar-gray-50);
  color: var(--klar-text-disabled);
  cursor: not-allowed;
}
.klar-pagination__select-icon {
  position: absolute;
  right: 6px;
  display: flex;
  color: var(--klar-text-muted);
  pointer-events: none;
}
.klar-pagination__nav {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-end;
  gap: var(--klar-space-2) var(--klar-space-4);
  margin-left: auto;
}
.klar-pagination__controls {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  align-items: center;
  gap: 2px;
}
.klar-pagination__pages {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px;
}"""
        -- Narrow places (a phone, a side panel, a narrow table): only the current
        -- page stays between the arrows, so first / previous / next / last always fit
        -- and are never cut off; "Go to page" reaches any other page.
        ++ """
.klar-pagination:not(.klar-pagination--compact) { container: klar-pagination / inline-size; }
@container klar-pagination (max-width: 400px) {
  .klar-pagination__pages > li:not(:has(.klar-pagination__page--current)) { display: none; }
}
.klar-pagination__page {
  min-width: var(--klar-control-sm);
  height: var(--klar-control-sm);
  padding: 0 6px;
  border: 1px solid transparent;
  border-radius: var(--klar-radius);
  background: transparent;
  color: var(--klar-text);
  font-size: var(--klar-text-sm);
  font-variant-numeric: tabular-nums;
  line-height: 1;
  cursor: pointer;
}
.klar-pagination__page:hover { background: var(--klar-gray-100); }
.klar-pagination__page:focus-visible {
  outline: none;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}
.klar-pagination__page--current,
.klar-pagination__page--current:hover {
  background: var(--klar-primary-subtle);
  border-color: var(--klar-primary-border);
  color: var(--klar-blue-700);
  font-weight: var(--klar-weight-bold);
  cursor: default;
}"""
        -- Windows high contrast: the current page is a tint and a border color; outline it.
        ++ """
@media (forced-colors: active) {
  .klar-pagination__page--current { outline: 2px solid Highlight; outline-offset: -2px; }
}
.klar-pagination__page:disabled,
.klar-pagination__page[aria-disabled="true"] {
  opacity: 0.5;
  cursor: not-allowed;
}
.klar-pagination__gap {
  min-width: 18px;
  color: var(--klar-text-muted);
  text-align: center;
  -webkit-user-select: none;
  user-select: none;
}
.klar-pagination__jump-input {
  width: 64px;
  height: var(--klar-control-sm);
  padding: 0 6px;
  border: 1px solid var(--klar-border-strong);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
  color: var(--klar-text);
  font-size: var(--klar-text-sm);
  text-align: center;
  -moz-appearance: textfield;
  appearance: textfield;
}
.klar-pagination__jump-input::-webkit-inner-spin-button,
.klar-pagination__jump-input::-webkit-outer-spin-button {
  -webkit-appearance: none;
  margin: 0;
}
.klar-pagination--compact {
  width: auto;
  gap: var(--klar-space-2);
}"""
        -- ---- Resizable columns --------------------------------------------------
        --
        -- The handle sits at the right edge of the header cell (which is sticky, so it
        -- is the positioned parent), over the separator line, and does not sort.
        ++ """
.klar-table__resize {
  position: absolute;
  top: 0;
  bottom: 0;
  right: 0;
  width: 8px;
  cursor: col-resize;
  touch-action: none;
  -webkit-user-select: none;
  user-select: none;
}"""
        -- A column pinned at the end keeps its right edge where it is, so its handle
        -- is on its left edge and moving left widens it.
        ++ """
.klar-table__resize--start { right: auto; left: 0; }
.klar-table__resize::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  right: 0;
  width: 1px;
  background: transparent;
  transition: background var(--klar-dur-fast) var(--klar-ease), width var(--klar-dur-fast) var(--klar-ease);
}
.klar-table__resize--start::before { right: auto; left: 0; }
.klar-table__resize:hover::before,
.klar-table__resize:focus-visible::before,
.klar-table__resize--active::before {
  width: 2px;
  background: var(--klar-primary);
}
.klar-table__resize:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}"""
        -- A finger needs more to aim at than a mouse.
        ++ """
@media (any-pointer: coarse) {
  .klar-table__resize { width: 24px; }
}
.klar-table--resizing {
  -webkit-user-select: none;
  user-select: none;
  cursor: col-resize;
}"""
        -- While the mouse drags, a layer over the window keeps the cursor, keeps text from
        -- being selected and keeps the mouse from reaching what is below.
        ++ """
.klar-table__layer {
  position: fixed;
  inset: 0;
  z-index: var(--klar-z-tooltip);
  background: transparent;
  cursor: col-resize;
  -webkit-user-select: none;
  user-select: none;
}
@media (forced-colors: active) {
  .klar-table__resize:hover::before,
  .klar-table__resize:focus-visible::before,
  .klar-table__resize--active::before {
    background: Highlight;
  }
}"""
        -- ---- Movable columns (columnMenu) ----------------------------------------
        --
        -- A header label is pressed to drag its column: no text selection on the way.
        ++ """
.klar-table__th--movable .klar-table__label {
  -webkit-user-select: none;
  user-select: none;
}
.klar-table__th--lifted {
  background: var(--klar-primary-subtle);
  color: var(--klar-text);
}"""
        -- The line where the dragged column will land: at the start or the end of the
        -- header it would come before or after (the header cell is sticky, so it is the
        -- positioned parent). A border, so forced colors keep it.
        ++ """
.klar-table__drop-marker {
  position: absolute;
  top: 0;
  bottom: 0;
  left: -1px;
  width: 0;
  border-left: 3px solid var(--klar-primary);
  pointer-events: none;
}
.klar-table__drop-marker--after { left: auto; right: -2px; }
.klar-table--moving {
  -webkit-user-select: none;
  user-select: none;
  cursor: grabbing;
}
.klar-table__layer--move { cursor: grabbing; }
@media (forced-colors: active) {
  .klar-table__th--lifted { outline: 2px dashed CanvasText; outline-offset: -2px; }
  .klar-table__drop-marker { border-left-color: Highlight; forced-color-adjust: none; }
}
"""
