module Klar.Internal.Css.TimeGrid exposing (css)

{-| The time grid (`Klar.TimeGrid`): day columns of slots with events placed over them.

The events layer and the slot grid share one grid area of the canvas and one column
template (the gutter, then equal columns), and every row height comes from a token, so
an event placed with `--klar-time-grid-top` and `--klar-time-grid-size` (in slots) lines
up with the cells under it. The view sets `--klar-time-grid-columns`, `-rows` and
`-lanes` on the root, and `--klar-time-grid-max-h` with `TimeGrid.maxHeight`.

-}


css : String
css =
    """
.klar-time-grid {
  --klar-time-grid-slot-h: 24px;
  --klar-time-grid-head-h: 52px;
  --klar-time-grid-lane-h: 26px;
  --klar-time-grid-gutter-w: 64px;
  --klar-time-grid-column-min-w: 88px;
  --klar-time-grid-off-bg: color-mix(in srgb, var(--klar-surface-sunken) 70%, var(--klar-surface));
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  min-inline-size: 0;
  color: var(--klar-text);
  font-size: var(--klar-text-sm);
}
:where([data-klar-density="compact"]) .klar-time-grid {
  --klar-time-grid-slot-h: 20px;
  --klar-time-grid-head-h: 44px;
  --klar-time-grid-lane-h: 22px;
}
:where([data-klar-density="comfortable"]) .klar-time-grid {
  --klar-time-grid-slot-h: 32px;
  --klar-time-grid-head-h: 60px;
  --klar-time-grid-lane-h: 30px;
}"""
        -- resources over more than one day: a row of days over a row of resources
        ++ """
.klar-time-grid--split-head { --klar-time-grid-head-h: calc(2 * var(--klar-time-grid-lane-h) + var(--klar-space-3)); }
.klar-time-grid__help { margin: 0; color: var(--klar-text-secondary); font-size: var(--klar-text-xs); line-height: var(--klar-leading); }
.klar-time-grid__warning { margin: 0; padding: var(--klar-space-2) var(--klar-space-3); border: 1px solid var(--klar-warning-border); border-radius: var(--klar-radius); background: var(--klar-warning-subtle); color: var(--klar-amber-700); font-size: var(--klar-text-xs); }
.klar-time-grid__frame { display: flex; flex-direction: column; gap: var(--klar-space-2); min-inline-size: 0; }
.klar-time-grid__status { display: flex; flex-wrap: wrap; align-items: center; gap: var(--klar-space-3); color: var(--klar-text-secondary); font-size: var(--klar-text-xs); }
.klar-time-grid__status:empty { display: none; }
.klar-time-grid__loading, .klar-time-grid__empty { color: var(--klar-text-secondary); }
.klar-time-grid__failed { color: var(--klar-danger); font-weight: var(--klar-weight-medium); }"""
        -- ---- Body: two layers in one grid area ------------------------------------
        ++ """
.klar-time-grid__body {
  overflow: auto;
  max-block-size: var(--klar-time-grid-max-h, none);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  background: var(--klar-surface);"""
        -- a slot or event the keyboard focuses is scrolled clear of the sticky header and
        -- hours, not under them
        ++ """
  scroll-padding-block-start: var(--klar-time-grid-head-h);
  scroll-padding-inline-start: var(--klar-time-grid-gutter-w);
}"""
        -- focused only by a mouse drag held into another period (to keep Escape), never by Tab
        ++ """
.klar-time-grid__body:focus { outline: none; }
.klar-time-grid__canvas {
  display: grid;
  min-inline-size: calc(var(--klar-time-grid-gutter-w) + var(--klar-time-grid-columns) * var(--klar-time-grid-column-min-w));
}
.klar-time-grid__canvas > * { grid-area: 1 / 1; min-inline-size: 0; }"""
        -- a press may become a drag: no text selection, no callout on a long press
        ++ """
.klar-time-grid__canvas {
  -webkit-user-select: none;
  user-select: none;
  -webkit-touch-callout: none;
}"""
        -- ---- Pointer drag ----------------------------------------------------------
        --
        -- While a mouse drags, a transparent layer over the window takes the moves and the
        -- release (they bubble to the body's handlers) and gives the page one cursor.
        ++ """
.klar-time-grid__layer {
  position: fixed;
  inset: 0;
  z-index: var(--klar-z-tooltip);
  background: transparent;
  cursor: grabbing;
  -webkit-user-select: none;
  user-select: none;
}
.klar-time-grid__layer--create { cursor: cell; }
.klar-time-grid__layer--resize { cursor: ns-resize; }
.klar-time-grid--dragging .klar-time-grid__event--dragged { opacity: 0.4; }
.klar-time-grid__preview {
  position: absolute;
  inset-inline: 0 var(--klar-space-1);
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  block-size: calc(var(--klar-time-grid-size) * var(--klar-time-grid-slot-h));
  box-sizing: border-box;
  overflow: hidden;
  padding: 0 var(--klar-space-1);
  border: 2px dashed var(--klar-primary);
  border-radius: var(--klar-radius-sm);
  background: var(--klar-primary-subtle);
  box-shadow: var(--klar-shadow-md);
  font-size: var(--klar-text-xs);
  line-height: var(--klar-leading-tight);
  pointer-events: none;
}"""
        -- a move held at the first or last day shown: what to do, beside the event. Over the
        -- events of the next columns, under the sticky hours and header (which come later)
        ++ """
.klar-time-grid__edge-hint {
  position: absolute;
  z-index: var(--klar-z-sticky);
  inset-inline-start: 0;
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  translate: 0 calc(-100% - var(--klar-space-1));
  box-sizing: border-box;
  inline-size: max-content;
  max-inline-size: 16em;
  padding: var(--klar-space-1) var(--klar-space-2);
  border: 1px solid var(--klar-warning-border);
  border-radius: var(--klar-radius-sm);
  background: var(--klar-warning-subtle);
  box-shadow: var(--klar-shadow-md);
  color: var(--klar-text);
  font-size: var(--klar-text-xs);
  line-height: var(--klar-leading-tight);
  pointer-events: none;
}
.klar-time-grid__edge-hint--end { inset-inline-start: auto; inset-inline-end: 0; }
.klar-time-grid__edge-hint--below {
  inset-block-start: calc((var(--klar-time-grid-top) + var(--klar-time-grid-size)) * var(--klar-time-grid-slot-h));
  translate: 0 var(--klar-space-1);
}"""
        -- the bottom edge that resizes an event's end with the pointer
        ++ """
.klar-time-grid__handle {
  position: absolute;
  inset-inline: 0;
  inset-block-end: 0;
  block-size: var(--klar-space-2);
  cursor: ns-resize;
}
@media (pointer: coarse) {"""
        -- a finger's target, but never the whole of a short event
        ++ """
  .klar-time-grid__handle { block-size: min(var(--klar-space-6), 50%); }
}"""
        -- ---- Slot grid -------------------------------------------------------------
        ++ """
.klar-time-grid__grid { display: flex; flex-direction: column; }
.klar-time-grid__head, .klar-time-grid__head-row, .klar-time-grid__row {
  display: grid;
  grid-template-columns: var(--klar-time-grid-gutter-w) repeat(var(--klar-time-grid-columns), minmax(0, 1fr));
  box-sizing: border-box;
}"""
        -- the header stays at the top and the hours at the start (inset-inline-start: the right
        -- in a right-to-left page) while the body scrolls both ways, with a day of many
        -- resources as with a week of them; the header is over the hours, both are over the
        -- events, and both have an opaque background (also in forced colors, below)
        ++ """
.klar-time-grid__head {
  position: sticky;
  inset-block-start: 0;
  z-index: calc(var(--klar-z-sticky) + 1);
  block-size: var(--klar-time-grid-head-h);
  border-block-end: 1px solid var(--klar-border);
  background: var(--klar-surface);
}
.klar-time-grid__corner {
  position: sticky;
  inset-inline-start: 0;
  min-inline-size: 0;
  background: var(--klar-surface);
}
.klar-time-grid__head--split { display: flex; flex-direction: column; }
.klar-time-grid__head-row--days {
  flex: none;
  block-size: calc(var(--klar-time-grid-head-h) - var(--klar-time-grid-lane-h));
  border-block-end: 1px solid var(--klar-border-subtle);
}
.klar-time-grid__head-row--resources { flex: 1 1 0; min-block-size: 0; }
.klar-time-grid__head-row--resources > :first-child { grid-column-start: 2; }"""
        -- the corner spans both rows (aria-rowspan), so the resources pass under it
        ++ """
.klar-time-grid__head--split .klar-time-grid__corner { align-self: start; block-size: calc(var(--klar-time-grid-head-h) - 1px); }
.klar-time-grid__resource-head {
  align-self: center;
  min-inline-size: 0;
  overflow: hidden;
  padding-inline: var(--klar-space-1);
  border-inline-start: 1px solid var(--klar-border-subtle);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  line-height: var(--klar-time-grid-lane-h);
  text-align: center;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-time-grid__resource-head--day-start { border-inline-start-color: var(--klar-border); }
.klar-time-grid__resource-head--today { color: var(--klar-primary); }
.klar-time-grid__day {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  min-inline-size: 0;
  overflow: hidden;
  border-inline-start: 1px solid var(--klar-border-subtle);
  line-height: var(--klar-leading-tight);
}
.klar-time-grid__day-name { color: var(--klar-text-secondary); font-size: var(--klar-text-xs); }
.klar-time-grid__day-number { font-size: var(--klar-text-lg); font-weight: var(--klar-weight-medium); font-variant-numeric: tabular-nums; }
.klar-time-grid__day--today .klar-time-grid__day-number { color: var(--klar-primary); font-weight: var(--klar-weight-bold); }"""
        -- a day over its resources: name and number on one line
        ++ """
.klar-time-grid__day--span { flex-direction: row; align-items: baseline; gap: var(--klar-space-1); border-inline-start-color: var(--klar-border); }
.klar-time-grid__day--span .klar-time-grid__day-number { font-size: var(--klar-text-md); }"""
        -- TimeGrid.onOpenDay: the day name and number as a button, laid out as the header lays them
        ++ """
.klar-time-grid__day-open {
  display: inherit;
  flex-direction: inherit;
  align-items: inherit;
  justify-content: inherit;
  gap: inherit;
  min-inline-size: 0;
  max-inline-size: 100%;
  margin: 0;
  padding: 0 var(--klar-space-1);
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: transparent;
  color: inherit;
  font: inherit;
  cursor: pointer;
}
.klar-time-grid__day-open:hover { background: var(--klar-surface-hover); }
.klar-time-grid__day-open:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__resource { max-inline-size: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--klar-text-secondary); font-size: var(--klar-text-xs); }
.klar-time-grid__row { block-size: var(--klar-time-grid-slot-h); }
.klar-time-grid__row--all-day {
  block-size: calc(var(--klar-time-grid-lanes) * var(--klar-time-grid-lane-h));
  border-block-end: 1px solid var(--klar-border);
}
.klar-time-grid__time {
  position: sticky;
  inset-inline-start: 0;
  z-index: var(--klar-z-sticky);
  box-sizing: border-box;
  background: var(--klar-surface);
  padding: var(--klar-space-1) var(--klar-space-2) 0 0;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  font-variant-numeric: tabular-nums;
  line-height: 1;
  text-align: end;
}
.klar-time-grid__time--minor { color: var(--klar-text-muted); }
.klar-time-grid__time--all-day { display: flex; align-items: center; justify-content: flex-end; padding-block-start: 0; }
.klar-time-grid__cell {
  box-sizing: border-box;
  min-inline-size: 0;
  border-inline-start: 1px solid var(--klar-border-subtle);
  border-block-start: 1px dashed var(--klar-border-subtle);
}
.klar-time-grid__row--hour > .klar-time-grid__cell { border-block-start: 1px solid var(--klar-border); }
.klar-time-grid__cell--all-day { border-block-start: 0; }
.klar-time-grid__cell--day-start { border-inline-start-color: var(--klar-border); }
.klar-time-grid__cell--today {
  --klar-time-grid-off-bg: color-mix(in srgb, var(--klar-surface-sunken) 70%, var(--klar-surface-subtle));
  background: var(--klar-surface-subtle);
}"""
        -- outside TimeGrid.workingHours: shaded, still a slot like any other; today's column
        -- has its own shade (above), the same for whole slots and the bands of partial ones
        ++ """
.klar-time-grid__cell--off-hours { background: var(--klar-time-grid-off-bg); }"""
        -- a slot partly outside: bands to the minute, a vertical gradient set by the view
        -- (--klar-time-grid-off-band), so the same in a right-to-left page
        ++ """
.klar-time-grid__cell--off-part { background-image: var(--klar-time-grid-off-band); }
.klar-time-grid__cell--selected { background: var(--klar-selection); }
.klar-time-grid__cell--skipped {
  background-image: repeating-linear-gradient(135deg, transparent 0 4px, var(--klar-border) 4px 5px);
}
.klar-time-grid__cell:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }"""
        -- ---- Events layer ------------------------------------------------------------
        ++ """
.klar-time-grid__events {
  position: relative;
  display: flex;
  flex-direction: column;
  padding-block-start: var(--klar-time-grid-head-h);
  padding-inline-start: var(--klar-time-grid-gutter-w);
  pointer-events: none;
}
.klar-time-grid__all-day, .klar-time-grid__columns {
  display: grid;
  grid-template-columns: repeat(var(--klar-time-grid-columns), minmax(0, 1fr));
}
.klar-time-grid__all-day {
  grid-auto-rows: var(--klar-time-grid-lane-h);
  block-size: calc(var(--klar-time-grid-lanes) * var(--klar-time-grid-lane-h));
}
.klar-time-grid__columns { block-size: calc(var(--klar-time-grid-rows) * var(--klar-time-grid-slot-h)); }
.klar-time-grid__column { position: relative; min-inline-size: 0; }
.klar-time-grid__event {
  pointer-events: auto;
  box-sizing: border-box;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  min-inline-size: 0;
  overflow: hidden;
  margin: 0;
  padding: 0 var(--klar-space-1);
  border: 1px solid var(--klar-primary-border);
  border-inline-start: 3px solid var(--klar-primary);
  border-radius: var(--klar-radius-sm);
  background: var(--klar-primary-subtle);
  color: var(--klar-text);
  font: inherit;
  font-size: var(--klar-text-xs);
  line-height: var(--klar-leading-tight);
  text-align: start;
  cursor: pointer;
}
.klar-time-grid__event:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__event--timed {
  position: absolute;
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  inset-inline-start: calc(var(--klar-time-grid-x) * 100%);
  block-size: calc(var(--klar-time-grid-size) * var(--klar-time-grid-slot-h));
  inline-size: calc(var(--klar-time-grid-w) * 100% - var(--klar-space-1));
}
.klar-time-grid__event--bar {
  flex-direction: row;
  align-items: center;
  gap: var(--klar-space-2);
  margin-block-end: var(--klar-space-1);
  margin-inline-end: var(--klar-space-1);
}
.klar-time-grid__event-title { max-inline-size: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: var(--klar-weight-medium); }
.klar-time-grid__event-time, .klar-time-grid__event-detail {
  max-inline-size: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--klar-text-secondary);
  font-variant-numeric: tabular-nums;
}
.klar-time-grid__event--neutral { border-color: var(--klar-border); border-inline-start-color: var(--klar-border-strong); background: var(--klar-surface-subtle); }
.klar-time-grid__event--primary { border-color: var(--klar-primary-border); border-inline-start-color: var(--klar-primary); background: var(--klar-primary-subtle); }
.klar-time-grid__event--info { border-color: var(--klar-info-border); border-inline-start-color: var(--klar-info); background: var(--klar-info-subtle); }
.klar-time-grid__event--success { border-color: var(--klar-success-border); border-inline-start-color: var(--klar-success); background: var(--klar-success-subtle); }
.klar-time-grid__event--warning { border-color: var(--klar-warning-border); border-inline-start-color: var(--klar-warning); background: var(--klar-warning-subtle); }
.klar-time-grid__event--danger { border-color: var(--klar-danger-border); border-inline-start-color: var(--klar-danger); background: var(--klar-danger-subtle); }
.klar-time-grid__event--category-1 { border-color: color-mix(in srgb, var(--klar-chart-1) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-1); background: color-mix(in srgb, var(--klar-chart-1) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-2 { border-color: color-mix(in srgb, var(--klar-chart-2) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-2); background: color-mix(in srgb, var(--klar-chart-2) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-3 { border-color: color-mix(in srgb, var(--klar-chart-3) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-3); background: color-mix(in srgb, var(--klar-chart-3) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-4 { border-color: color-mix(in srgb, var(--klar-chart-4) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-4); background: color-mix(in srgb, var(--klar-chart-4) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-5 { border-color: color-mix(in srgb, var(--klar-chart-5) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-5); background: color-mix(in srgb, var(--klar-chart-5) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-6 { border-color: color-mix(in srgb, var(--klar-chart-6) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-6); background: color-mix(in srgb, var(--klar-chart-6) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-7 { border-color: color-mix(in srgb, var(--klar-chart-7) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-7); background: color-mix(in srgb, var(--klar-chart-7) 14%, var(--klar-surface)); }
.klar-time-grid__event--category-8 { border-color: color-mix(in srgb, var(--klar-chart-8) 40%, var(--klar-surface)); border-inline-start-color: var(--klar-chart-8); background: color-mix(in srgb, var(--klar-chart-8) 14%, var(--klar-surface)); }"""
        -- TimeGrid.color: the application's color as the fill, the same in every theme, with
        -- the ink (black or white) chosen for contrast in Klar.TimeGrid.Ink; both are set on
        -- the element. The edge leans towards the ink.
        ++ """
.klar-time-grid__event--color {"""
        -- a little of the theme's text in the edge, so a pale fill on white or a dark one in
        -- dark mode still has a visible edge
        ++ """
  border-color: color-mix(in srgb, var(--klar-time-grid-event-color) 75%, var(--klar-text));
  border-inline-start-color: color-mix(in srgb, var(--klar-time-grid-event-color) 70%, var(--klar-time-grid-event-ink));
  background: var(--klar-time-grid-event-color);
  color: var(--klar-time-grid-event-ink);
}"""
        -- the focus ring (and the mark of an open menu) on a fill of any color: the ring in the
        -- focus color with a second ring in the ink inside it, so one of them always shows
        ++ """
.klar-time-grid__event--color:focus-visible,
.klar-time-grid__event--color.klar-time-grid__event--menu-open {
  box-shadow: inset 0 0 0 2px var(--klar-focus-color), inset 0 0 0 4px var(--klar-time-grid-event-ink);
}
.klar-time-grid__event--color:not(.klar-time-grid__event--chip):not(.klar-time-grid__event--tentative):not(.klar-time-grid__event--declined) .klar-time-grid__event-time,
.klar-time-grid__event--color:not(.klar-time-grid__event--chip):not(.klar-time-grid__event--tentative):not(.klar-time-grid__event--declined) .klar-time-grid__event-detail { color: inherit; }
.klar-time-grid__event--tentative {
  background-color: var(--klar-surface);
  background-image: repeating-linear-gradient(135deg, transparent 0 6px, var(--klar-tint-hover) 6px 8px);
}"""
        -- declined (it still takes place): outlined, no fill, the title struck through
        ++ """
.klar-time-grid__event--declined { background: var(--klar-surface); color: var(--klar-text-secondary); }
.klar-time-grid__event--declined .klar-time-grid__event-title { text-decoration: line-through; }
.klar-time-grid__event--cancelled { color: var(--klar-text-secondary); }
.klar-time-grid__event--cancelled .klar-time-grid__event-title { text-decoration: line-through; }
.klar-time-grid__event--pending { border-style: dashed; }"""
        -- a colored event that is tentative or declined has no fill: the theme's text on the
        -- surface, the color as its outline; cancelled keeps the fill and its ink
        ++ """
.klar-time-grid__event--color.klar-time-grid__event--tentative { color: var(--klar-text); }
.klar-time-grid__event--color.klar-time-grid__event--declined { color: var(--klar-text-secondary); }
.klar-time-grid__event--color.klar-time-grid__event--cancelled:not(.klar-time-grid__event--tentative):not(.klar-time-grid__event--declined) { color: var(--klar-time-grid-event-ink); }"""
        -- TimeGrid.background: a hatched tint over its minutes, behind the events and over the
        -- slots (light enough that the selection and the focus ring show through), taking no
        -- pointer (the events layer takes none). Ranges over each other add their tints. The
        -- default edge is text-secondary (border-strong would be too faint on white); a tone or
        -- a category gives the edge its own color
        ++ """
.klar-time-grid__background {
  --klar-time-grid-background-color: var(--klar-border-strong);
  --klar-time-grid-background-edge: var(--klar-text-secondary);
  position: absolute;
  inset-inline: 0;
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  block-size: calc(var(--klar-time-grid-size) * var(--klar-time-grid-slot-h));
  box-sizing: border-box;
  overflow: hidden;
  border-inline-start: 2px solid var(--klar-time-grid-background-edge);
  background-image: repeating-linear-gradient(
    135deg,
    color-mix(in srgb, var(--klar-time-grid-background-color) 16%, transparent) 0 6px,
    color-mix(in srgb, var(--klar-time-grid-background-color) 6%, transparent) 6px 12px
  );
}
.klar-time-grid__background-title {
  display: block;
  padding: 0 var(--klar-space-1);
  overflow: hidden;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  line-height: var(--klar-leading-tight);
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-time-grid__background--neutral { --klar-time-grid-background-color: var(--klar-border-strong); }
.klar-time-grid__background--primary, .klar-time-grid__background--info, .klar-time-grid__background--success,
.klar-time-grid__background--warning, .klar-time-grid__background--danger,
.klar-time-grid__background--category-1, .klar-time-grid__background--category-2,
.klar-time-grid__background--category-3, .klar-time-grid__background--category-4,
.klar-time-grid__background--category-5, .klar-time-grid__background--category-6,
.klar-time-grid__background--category-7, .klar-time-grid__background--category-8 {
  --klar-time-grid-background-edge: var(--klar-time-grid-background-color);
}
.klar-time-grid__background--primary { --klar-time-grid-background-color: var(--klar-primary); }
.klar-time-grid__background--info { --klar-time-grid-background-color: var(--klar-info); }
.klar-time-grid__background--success { --klar-time-grid-background-color: var(--klar-success); }
.klar-time-grid__background--warning { --klar-time-grid-background-color: var(--klar-warning); }
.klar-time-grid__background--danger { --klar-time-grid-background-color: var(--klar-danger); }
.klar-time-grid__background--category-1 { --klar-time-grid-background-color: var(--klar-chart-1); }
.klar-time-grid__background--category-2 { --klar-time-grid-background-color: var(--klar-chart-2); }
.klar-time-grid__background--category-3 { --klar-time-grid-background-color: var(--klar-chart-3); }
.klar-time-grid__background--category-4 { --klar-time-grid-background-color: var(--klar-chart-4); }
.klar-time-grid__background--category-5 { --klar-time-grid-background-color: var(--klar-chart-5); }
.klar-time-grid__background--category-6 { --klar-time-grid-background-color: var(--klar-chart-6); }
.klar-time-grid__background--category-7 { --klar-time-grid-background-color: var(--klar-chart-7); }
.klar-time-grid__background--category-8 { --klar-time-grid-background-color: var(--klar-chart-8); }"""
        -- TimeGrid.color: the color itself is set on the element
        ++ """
.klar-time-grid__background--color { --klar-time-grid-background-edge: var(--klar-time-grid-background-color); }
.klar-time-grid__event--locked { touch-action: auto; }
.klar-time-grid__event--grabbed { outline: 2px solid var(--klar-primary); outline-offset: 1px; box-shadow: var(--klar-shadow-md); }"""
        -- the event whose actions menu (TimeGrid.menu) is open, as a context area's
        ++ """
.klar-time-grid__event--menu-open { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__event--continues-before { border-start-start-radius: 0; border-start-end-radius: 0; border-block-start-style: dashed; }
.klar-time-grid__event--continues-after { border-end-start-radius: 0; border-end-end-radius: 0; border-block-end-style: dashed; }
.klar-time-grid__event--bar.klar-time-grid__event--continues-before { border-start-end-radius: var(--klar-radius-sm); border-end-start-radius: 0; border-block-start-style: solid; }
.klar-time-grid__event--bar.klar-time-grid__event--continues-after { border-end-start-radius: var(--klar-radius-sm); border-start-end-radius: 0; border-block-end-style: solid; border-inline-end-style: dashed; }"""
        -- a bar that goes on at both ends (a middle week of a long event): square at both ends
        ++ """
.klar-time-grid__event--bar.klar-time-grid__event--continues-before.klar-time-grid__event--continues-after { border-radius: 0; }
.klar-time-grid__event--cut-top { border-block-start-style: dotted; }
.klar-time-grid__event--cut-bottom { border-block-end-style: dotted; }
.klar-time-grid__event--mark { min-block-size: var(--klar-space-2); padding: 0; }
.klar-time-grid__event--mark > * { display: none; }
.klar-time-grid__event--above { border-start-start-radius: 0; border-start-end-radius: 0; }
.klar-time-grid__event--below { transform: translateY(-100%); border-end-start-radius: 0; border-end-end-radius: 0; }
.klar-time-grid__event--piece .klar-time-grid__event-time { display: none; }"""
        -- "+n": the last overlap column of a crowded cluster; its list is a klar-popup
        ++ """
.klar-anchor.klar-time-grid__more {
  position: absolute;
  display: block;
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  inset-inline-start: calc(var(--klar-time-grid-x) * 100%);
  block-size: calc(var(--klar-time-grid-size) * var(--klar-time-grid-slot-h));
  inline-size: calc(var(--klar-time-grid-w) * 100% - var(--klar-space-1));
  pointer-events: auto;
}
.klar-time-grid__more-button {
  box-sizing: border-box;
  inline-size: 100%;
  block-size: 100%;
  margin: 0;
  padding: 0 var(--klar-space-1);
  border: 1px dashed var(--klar-border-strong);
  border-radius: var(--klar-radius-sm);
  background: var(--klar-surface-subtle);
  color: var(--klar-text);
  font: inherit;
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  cursor: pointer;
}
.klar-time-grid__more-button:hover { background: var(--klar-tint-hover); }
.klar-time-grid__more-button:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__more-list { min-inline-size: calc(7 * var(--klar-option-h)); padding: var(--klar-space-1); }
.klar-time-grid__more-items { margin: 0; padding: 0; list-style: none; }
.klar-time-grid__more-item {
  box-sizing: border-box;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  inline-size: 100%;
  min-block-size: var(--klar-option-h);
  margin: 0;
  padding: var(--klar-space-1) var(--klar-space-2);
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: transparent;
  color: var(--klar-text);
  font: inherit;
  font-size: var(--klar-text-sm);
  text-align: start;
  cursor: pointer;
}
.klar-time-grid__more-item:hover { background: var(--klar-tint-hover); }
.klar-time-grid__more-item:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__more-item--cancelled .klar-time-grid__event-title { text-decoration: line-through; }
.klar-time-grid__all-day-toggle {
  pointer-events: auto;
  grid-column: 1 / -1;
  justify-self: start;
  align-self: center;
  margin: 0;
  padding: 0 var(--klar-space-1);
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: transparent;
  color: var(--klar-primary);
  font: inherit;
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  cursor: pointer;
}
.klar-time-grid__all-day-toggle:hover { background: var(--klar-tint-hover); }
.klar-time-grid__all-day-toggle:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: 1px; }
.klar-time-grid__now {
  position: absolute;
  inset-inline: 0;
  inset-block-start: calc(var(--klar-time-grid-top) * var(--klar-time-grid-slot-h));
  border-block-start: 2px solid var(--klar-danger);
  pointer-events: none;
}
.klar-time-grid__now-label {
  position: absolute;"""
        -- over the sticky hours (the header, later in the page, stays over it)
        ++ """
  z-index: calc(var(--klar-z-sticky) + 1);
  inset-inline-end: 100%;
  inset-block-start: 0;
  transform: translateY(-50%);
  padding-inline: var(--klar-space-1);
  background: var(--klar-surface);
  color: var(--klar-danger);
  font-size: var(--klar-text-xs);
  font-variant-numeric: tabular-nums;
}"""
        -- ---- Month (TimeGrid.month): the days and the events in one grid area -------
        --
        -- The events layer and the days share the head height and the week height, so a
        -- lane of a week lines up with the day cells under it.
        ++ """
.klar-time-grid--month {
  --klar-time-grid-month-head-h: 32px;
  --klar-time-grid-month-number-h: 26px;
  --klar-time-grid-chip-h: 22px;
  --klar-time-grid-week-h: calc(var(--klar-time-grid-month-number-h) + (var(--klar-time-grid-month-lanes) + 1) * var(--klar-time-grid-chip-h) + var(--klar-space-1));
}
:where([data-klar-density="compact"]) .klar-time-grid--month { --klar-time-grid-chip-h: 20px; --klar-time-grid-month-number-h: 22px; }
:where([data-klar-density="comfortable"]) .klar-time-grid--month { --klar-time-grid-chip-h: 26px; --klar-time-grid-month-number-h: 30px; }
.klar-time-grid__month {
  display: grid;
  min-inline-size: calc(7 * var(--klar-time-grid-column-min-w));
}
.klar-time-grid__month > * { grid-area: 1 / 1; min-inline-size: 0; }
.klar-time-grid__month-head, .klar-time-grid__month-week, .klar-time-grid__week-events {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  box-sizing: border-box;
}
.klar-time-grid__month-head {
  block-size: var(--klar-time-grid-month-head-h);
  border-block-end: 1px solid var(--klar-border);
}
.klar-time-grid__month-weekday {
  align-self: center;
  overflow: hidden;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  text-align: center;
  white-space: nowrap;
}
.klar-time-grid__month-week { block-size: var(--klar-time-grid-week-h); }
.klar-time-grid__month-week + .klar-time-grid__month-week { border-block-start: 1px solid var(--klar-border-subtle); }
.klar-time-grid__month-day {
  box-sizing: border-box;
  min-inline-size: 0;
  padding: var(--klar-space-1);
  border-inline-start: 1px solid var(--klar-border-subtle);
  color: var(--klar-text);
}
.klar-time-grid__month-day:first-child { border-inline-start: 0; }
.klar-time-grid__month-day--outside { background: var(--klar-surface-subtle); color: var(--klar-text-muted); }
.klar-time-grid__month-day:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-time-grid__month-number {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-inline-size: calc(var(--klar-time-grid-month-number-h) - var(--klar-space-2));
  block-size: calc(var(--klar-time-grid-month-number-h) - var(--klar-space-2));
  padding-inline: var(--klar-space-1);
  box-sizing: border-box;
  border-radius: var(--klar-radius-full);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  font-variant-numeric: tabular-nums;
  line-height: 1;
}"""
        -- TimeGrid.onOpenDay: the day number as a button (today keeps its fill: the rule below is stronger)
        ++ """
.klar-time-grid__month-number--open { position: relative; margin: 0; border: 0; background: transparent; color: inherit; font-family: inherit; cursor: pointer; }"""
        -- a target of at least 24px (WCAG 2.5.8) around the smaller circle, without moving it
        ++ """
.klar-time-grid__month-number--open::before {
  content: "";
  position: absolute;
  inset: min(0px, calc((var(--klar-time-grid-month-number-h) - var(--klar-space-2) - var(--klar-space-6)) / 2));
}
.klar-time-grid__month-number--open:hover { text-decoration: underline; }
.klar-time-grid__month-number--open:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: 1px; }
.klar-time-grid__month-day--today .klar-time-grid__month-number { background: var(--klar-primary); color: var(--klar-on-primary); }
.klar-time-grid__month-events {
  position: relative;
  display: flex;
  flex-direction: column;
  padding-block-start: var(--klar-time-grid-month-head-h);
  pointer-events: none;
}
.klar-time-grid__week-events {
  grid-template-rows: repeat(calc(var(--klar-time-grid-month-lanes) + 1), var(--klar-time-grid-chip-h));
  align-content: start;
  block-size: var(--klar-time-grid-week-h);
  padding-block-start: var(--klar-time-grid-month-number-h);
}
.klar-time-grid__week-events + .klar-time-grid__week-events { border-block-start: 1px solid transparent; }
.klar-time-grid__week-events > .klar-time-grid__event {
  block-size: calc(var(--klar-time-grid-chip-h) - 2px);
  margin: 0 var(--klar-space-1) 2px;
}
.klar-time-grid__event--chip {
  flex-direction: row;
  align-items: center;
  gap: var(--klar-space-1);
  border-block-color: transparent;
  border-inline-end-color: transparent;
  background: transparent;
}
.klar-time-grid__event--chip:hover { background: var(--klar-tint-hover); }"""
        -- a colored chip keeps the chip's look: the color on its leading edge only
        ++ """
.klar-time-grid__event--chip.klar-time-grid__event--color {
  border-block-color: transparent;
  border-inline-end-color: transparent;
  border-inline-start-color: var(--klar-time-grid-event-color);
  background: transparent;
  color: var(--klar-text);
}
.klar-time-grid__event--chip.klar-time-grid__event--color:hover { background: var(--klar-tint-hover); }
.klar-time-grid__event--chip.klar-time-grid__event--color.klar-time-grid__event--tentative {
  background-image: repeating-linear-gradient(135deg, transparent 0 6px, var(--klar-tint-hover) 6px 8px);
}
.klar-time-grid__event--chip.klar-time-grid__event--tentative {
  background-image: repeating-linear-gradient(135deg, transparent 0 6px, var(--klar-tint-hover) 6px 8px);
}
.klar-time-grid__event--chip .klar-time-grid__event-time { flex: none; color: var(--klar-text-secondary); }
.klar-time-grid__event--chip .klar-time-grid__event-title { font-weight: normal; }
.klar-time-grid__month-grid { display: flex; flex-direction: column; }
.klar-time-grid__more-empty { padding: var(--klar-space-1) var(--klar-space-2); color: var(--klar-text-secondary); font-size: var(--klar-text-sm); }
.klar-anchor.klar-time-grid__month-more {
  display: block;
  min-inline-size: 0;
  margin: 0 var(--klar-space-1);
  pointer-events: auto;
}
.klar-time-grid__month-more-button {
  box-sizing: border-box;
  max-inline-size: 100%;
  block-size: 100%;
  margin: 0;
  padding: 0 var(--klar-space-1);
  overflow: hidden;
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: transparent;
  color: var(--klar-text-secondary);
  font: inherit;
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
}
.klar-time-grid__month-more-button:hover { background: var(--klar-tint-hover); color: var(--klar-text); }
.klar-time-grid__month-more-button:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
@media (forced-colors: active) {
  .klar-time-grid__month-day:focus-visible, .klar-time-grid__month-more-button:focus-visible { outline: 2px solid Highlight; }
  .klar-time-grid__day-open:focus-visible, .klar-time-grid__month-number--open:focus-visible { outline: 2px solid Highlight; }"""
        -- the hover tint is gone in forced colors: underline instead
        ++ """
  .klar-time-grid__day-open:hover { text-decoration: underline; }
  .klar-time-grid__month-day--today .klar-time-grid__month-number { forced-color-adjust: none; background: Highlight; color: HighlightText; }
}
@media (forced-colors: active) {
  .klar-time-grid__event, .klar-time-grid__more-button { border-color: CanvasText; }
  .klar-time-grid__more-button:focus-visible, .klar-time-grid__more-item:focus-visible, .klar-time-grid__all-day-toggle:focus-visible { outline: 2px solid Highlight; }
  .klar-time-grid__event:focus-visible, .klar-time-grid__cell:focus-visible { outline: 2px solid Highlight; }
  .klar-time-grid__event--grabbed { outline: 2px dashed Highlight; }
  .klar-time-grid__event--menu-open { outline: 2px solid Highlight; }
  .klar-time-grid__event--color:focus-visible, .klar-time-grid__event--color.klar-time-grid__event--menu-open { box-shadow: none; }"""
        -- the sticky header, corner and hours stay opaque, so the slots and events that
        -- scroll under them do not show through
        ++ """
  .klar-time-grid__head, .klar-time-grid__corner, .klar-time-grid__time { background-color: Canvas; }"""
        -- outside working hours: one look for a whole slot and the band of a partial one, a
        -- flat GrayText tint (a pattern cannot be cut to the minute), apart from the
        -- hatching of an hour that does not exist
        ++ """
  .klar-time-grid__cell--off-hours, .klar-time-grid__cell--off-part {
    forced-color-adjust: none;
    --klar-time-grid-off-bg: color-mix(in srgb, GrayText 40%, Canvas);
  }
  .klar-time-grid__cell--off-hours { background: var(--klar-time-grid-off-bg); }
  .klar-time-grid__edge-hint { forced-color-adjust: none; border-color: Highlight; background: Canvas; color: CanvasText; }
  .klar-time-grid__cell--selected { forced-color-adjust: none; background: Highlight; }
  .klar-time-grid__cell--skipped {
    forced-color-adjust: none;
    background-image: repeating-linear-gradient(135deg, transparent 0 4px, GrayText 4px 5px);
  }
  .klar-time-grid__preview { forced-color-adjust: none; border-color: Highlight; background: Canvas; color: CanvasText; }"""
        -- tentative keeps its stripes in system colors (a declined event keeps its struck
        -- title, and the forced Canvas fill is its outline look already)
        ++ """
  .klar-time-grid__event--tentative {
    forced-color-adjust: none;
    border-color: CanvasText;
    background-color: Canvas;
    background-image: repeating-linear-gradient(135deg, transparent 0 6px, GrayText 6px 7px);
    color: CanvasText;
  }"""
        -- a background range: a GrayText hatching the other way than a skipped hour, and an
        -- edge, never a fill that would hide the slots' focus ring or selection. The hatching
        -- starts below the title's line, which stays clear (transparent, so the Highlight
        -- outline of a focused slot under it still shows) and is written in CanvasText
        ++ """
  .klar-time-grid__background {
    forced-color-adjust: none;
    border-inline-start-color: GrayText;
    background-image: repeating-linear-gradient(45deg, transparent 0 8px, GrayText 8px 9px);
    background-repeat: no-repeat;
    background-position: 0 calc(var(--klar-text-xs) * var(--klar-leading-tight));
  }
  .klar-time-grid__background-title { color: CanvasText; }
  .klar-time-grid__now { border-block-start-color: Highlight; }
  .klar-time-grid__now-label { color: Highlight; }
}
"""
