module Klar.Internal.Css.DataGrid exposing (css)

{-| The rules of `Klar.DataGrid`, part of the stylesheet of the package. Edit the CSS
here; `Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Data grid (Klar.DataGrid): an editable grid of typed cells. Rows are CSS grid rows of
    -- equal columns; the focused cell carries the ring, in forced colours too.
    -- ==========================================================================
    """
.klar-data-grid {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1);
  min-width: 0;
}
.klar-data-grid__fresh {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1);
  min-width: 0;
}
.klar-data-grid__empty {
  margin: 0;
  padding: var(--klar-space-4);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
  text-align: center;
}
.klar-data-grid__skeleton {
  display: flex;
  flex-direction: column;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
}
.klar-data-grid__skeleton-row {
  display: flex;
  align-items: center;
  height: 2.25rem;
  padding: 0 var(--klar-space-3);
  border-bottom: 1px solid var(--klar-border-subtle);
}
.klar-data-grid__skeleton-row:last-child {
  border-bottom: 0;
}
.klar-data-grid__table {
  display: grid;
  min-width: 0;
  overflow: auto;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
  font-size: var(--klar-text-sm);
  color: var(--klar-text);
}"""
        -- while a pointer drag extends a range (DataGrid.pressing) the drag selects cells, not
        -- the text in them
        ++ """
.klar-data-grid__table--dragging {
  -webkit-user-select: none;
  user-select: none;
}"""
        -- the body's chunks of rows (DataGrid.viewTable) are no boxes: each row is a row of the
        -- table's grid
        ++ """
.klar-data-grid__head,
.klar-data-grid__body,
.klar-data-grid__chunk,
.klar-data-grid__foot {
  display: contents;
}"""
        -- The footer row of totals (DataGrid.footerSum, footerAverage, footerCount): read, not
        -- edited; a line above it (the stronger border token) and bold values say it is not a
        -- row of data, also in forced colours.
        ++ """
.klar-data-grid__row--foot {
  border-top: 1px solid var(--klar-border);
  border-bottom: 0;
  background: var(--klar-surface-subtle);
}"""
        -- the label gives way in a narrow column, never the value: a total cut short would
        -- say a wrong number
        ++ """
.klar-data-grid__total {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: var(--klar-space-2);
  min-width: 0;
  min-height: var(--klar-row);
  padding: var(--klar-space-2) var(--klar-space-3);
  white-space: nowrap;
  outline: none;
}
.klar-data-grid__total:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-data-grid__total--numeric {
  font-variant-numeric: tabular-nums;
}
.klar-data-grid__total-label {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  color: var(--klar-text-muted);
  font-size: var(--klar-text-xs);
}
.klar-data-grid__total-value {
  flex-shrink: 0;
  margin-inline-start: auto;
  font-weight: var(--klar-weight-bold);
}
.klar-data-grid__row {
  display: grid;
  grid-auto-flow: column;
  grid-auto-columns: minmax(8rem, 1fr);
  border-bottom: 1px solid var(--klar-border-subtle);
}
.klar-data-grid__row--last {
  border-bottom: 0;
}
.klar-data-grid__header {
  padding: var(--klar-space-2) var(--klar-space-3);
  background: var(--klar-surface-subtle);
  color: var(--klar-text-secondary);
  font-weight: var(--klar-weight-bold);
  text-align: start;
}
.klar-data-grid__cell {
  position: relative;
  min-width: 0;
  min-height: var(--klar-row);
  padding: var(--klar-space-2) var(--klar-space-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  outline: none;"""
        -- a press and drag selects cells, not their text (the press's default is not
        -- prevented, so the text would be selected before the drag's class is drawn); copy
        -- goes through the clipboard box. The editor's text box selects text again.
        ++ """
  -webkit-user-select: none;
  user-select: none;
}
.klar-data-grid__cell:focus-visible,
.klar-data-grid__cell:has(> .klar-data-grid__clipboard:focus) {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}"""
        -- The ground of a pinned cell (DataGrid.pinned): the cells scrolled under it must not
        -- show through. One class and before the tints (changed, selected, read-only, the
        -- header's ground), so they still win; the sticky rules are at the end.
        ++ """
.klar-data-grid__cell--pinned {
  background: var(--klar-surface);
}"""
        -- The clipboard box: a text box over the focused cell that holds the focus, so the
        -- browser's own copy, cut and paste reach the grid (DataGrid.viewProxy). It is not seen
        -- and takes no clicks; the cell around it shows the focus. Its font is at least 16px,
        -- or iOS zooms the page when it takes the focus.
        ++ """
.klar-data-grid__clipboard {"""
        -- its selected text is what the browser copies: never user-select none from the cell
        ++ """
  -webkit-user-select: text;
  user-select: text;
  position: absolute;
  inset: 0;
  box-sizing: border-box;
  width: 100%;
  height: 100%;
  margin: 0;
  padding: 0;
  border: 0;
  overflow: hidden;
  resize: none;
  opacity: 0;
  pointer-events: none;
  background: transparent;
  color: transparent;
  caret-color: transparent;
  font: inherit;
  font-size: max(1rem, 16px);
  outline: none;
}"""
        -- A cell whose typed text differs from the row: a tinted background and a corner
        -- mark (not colour alone; the hidden "changed" text speaks it).
        ++ """
.klar-data-grid__cell--changed {
  position: relative;
  background: var(--klar-warning-subtle);
}
.klar-data-grid__cell--changed::before {
  content: "";
  position: absolute;
  inset-block-start: 0;
  inset-inline-start: 0;
  border-block-start: 6px solid var(--klar-warning);
  border-inline-end: 6px solid transparent;
}"""
        -- A cell in the range of selected cells: a tint, and a 2px line on the outer edges of
        -- the range (not colour alone). Each edge sets one variable; the shadow stacks them.
        ++ """
.klar-data-grid__cell--selected {
  background: var(--klar-primary-subtle);
  box-shadow:
    var(--klar-data-grid-edge-top, 0 0 0 0 transparent),
    var(--klar-data-grid-edge-bottom, 0 0 0 0 transparent),
    var(--klar-data-grid-edge-start, 0 0 0 0 transparent),
    var(--klar-data-grid-edge-end, 0 0 0 0 transparent);
}
.klar-data-grid__cell--selected-top {
  --klar-data-grid-edge-top: inset 0 2px 0 0 var(--klar-primary);
}
.klar-data-grid__cell--selected-bottom {
  --klar-data-grid-edge-bottom: inset 0 -2px 0 0 var(--klar-primary);
}
.klar-data-grid__cell--selected-start {
  --klar-data-grid-edge-start: inset 2px 0 0 0 var(--klar-primary);
}
.klar-data-grid__cell--selected-end {
  --klar-data-grid-edge-end: inset -2px 0 0 0 var(--klar-primary);
}
.klar-data-grid__cell--selected-start:dir(rtl) {
  --klar-data-grid-edge-start: inset -2px 0 0 0 var(--klar-primary);
}
.klar-data-grid__cell--selected-end:dir(rtl) {
  --klar-data-grid-edge-end: inset 2px 0 0 0 var(--klar-primary);
}"""
        -- The fill handle (DataGrid.fillHandle): a small square in the corner of the range (or the
        -- focused cell), drawn while the grid holds the focus. Dragging it fills, as Mod+D and
        -- Mod+R do from the keys. A finger on it does not scroll the page (touch-action), and on
        -- a coarse pointer it is larger. Its press area reaches a little into the cell (the cell
        -- clips what is outside): kept small, as a press there is a fill and not the cell's own
        -- press (a second tap to edit, a range drag).
        ++ """
.klar-data-grid__fill-handle {
  position: absolute;
  inset-block-end: 0;
  inset-inline-end: 0;
  box-sizing: border-box;
  width: var(--klar-space-2);
  height: var(--klar-space-2);
  border: 1px solid var(--klar-surface);
  background: var(--klar-primary);
  cursor: crosshair;
  touch-action: none;
}
.klar-data-grid__fill-handle::before {
  content: "";
  position: absolute;
  inset-block: calc(-1 * var(--klar-space-1)) 0;
  inset-inline: calc(-1 * var(--klar-space-1)) 0;
}
@media (pointer: coarse) {
  .klar-data-grid__fill-handle {
    width: var(--klar-space-3);
    height: var(--klar-space-3);
  }
  .klar-data-grid__fill-handle::before {
    inset-block: calc(-1 * var(--klar-space-2)) 0;
    inset-inline: calc(-1 * var(--klar-space-2)) 0;
  }
}
.klar-data-grid__table:not(:focus-within) .klar-data-grid__fill-handle {
  display: none;
}
.klar-data-grid__table--filling,
.klar-data-grid__table--filling * {
  cursor: crosshair;
}"""
        -- the cells a fill drag would fill: a dashed line on the outer edges of their box
        ++ """
.klar-data-grid__fill-target {
  position: absolute;
  inset: 0;
  pointer-events: none;
  border: 0 dashed var(--klar-primary);
}
.klar-data-grid__fill-target--top {
  border-block-start-width: 2px;
}
.klar-data-grid__fill-target--bottom {
  border-block-end-width: 2px;
}
.klar-data-grid__fill-target--start {
  border-inline-start-width: 2px;
}
.klar-data-grid__fill-target--end {
  border-inline-end-width: 2px;
}
.klar-data-grid__cell--editing {
  padding: 0;
}
.klar-data-grid__input {
  -webkit-user-select: text;
  user-select: text;
  box-sizing: border-box;
  width: 100%;
  height: 100%;
  min-height: var(--klar-row);
  padding: var(--klar-space-2) var(--klar-space-3);
  border: 0;
  background: var(--klar-surface);
  color: inherit;
  font: inherit;
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-data-grid__cell--numeric {
  text-align: end;
  font-variant-numeric: tabular-nums;
}"""
        -- An invalid cell: an inset border and a mark, never colour alone; its problem is
        -- read through aria-describedby and shown as a bubble while the cell has focus.
        ++ """
.klar-data-grid__cell--invalid {
  position: relative;
  overflow: visible;
  box-shadow: inset 0 0 0 2px var(--klar-danger);
}
.klar-data-grid__cell--invalid::after {
  content: "!";
  position: absolute;
  inset-block-start: 0;
  inset-inline-end: var(--klar-space-1);
  color: var(--klar-danger);
  font-weight: var(--klar-weight-bold);
}
.klar-data-grid__problem {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip-path: inset(50%);
  white-space: nowrap;
}
.klar-data-grid__cell--invalid:focus-within .klar-data-grid__problem {
  inset-block-start: 100%;
  inset-inline-start: 0;"""
        -- over the pinned cells of the rows below (DataGrid.pinned)
        ++ """
  z-index: calc(var(--klar-z-sticky) + 2);
  width: auto;
  height: auto;
  clip-path: none;
  padding: var(--klar-space-1) var(--klar-space-2);
  border-radius: var(--klar-radius);
  background: var(--klar-danger);
  color: var(--klar-surface);
  font-size: var(--klar-text-sm);
}
.klar-data-grid__status {
  min-height: 1lh;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}"""
        -- A read-only column: a lock after the header and muted text in its cells, so the cue
        -- is a shape, not a colour alone (screen readers hear the cells' aria-readonly). The
        -- lock keeps to the line of the header's last word; the header wraps as any other.
        ++ """
.klar-data-grid__header-end {
  white-space: nowrap;
}
.klar-data-grid__read-only-mark {
  display: inline-flex;
  margin-inline-start: var(--klar-space-1);
  vertical-align: middle;
  color: var(--klar-text-muted);
}
.klar-data-grid__cell--read-only {
  color: var(--klar-text-secondary);
}"""
        -- A muted ground on the read-only cells (as AG Grid and Handsontable dim them). A
        -- selected or changed cell keeps its own tint, so the range and the change mark stay
        -- readable.
        ++ """
.klar-data-grid__cell--read-only:not(.klar-data-grid__cell--selected):not(.klar-data-grid__cell--changed) {
  background: var(--klar-surface-sunken);
}"""
        -- The save of a row (DataGrid.saves): an icon at the start of the row's first cell, a
        -- different shape for each state (a clock, a check mark, a warning mark) and a hidden
        -- word, never a colour alone.
        ++ """
.klar-data-grid__save-mark {
  display: inline-flex;
  margin-inline-end: var(--klar-space-1);
  vertical-align: middle;
}
.klar-data-grid__save-mark--saving {
  color: var(--klar-text-muted);
}
.klar-data-grid__save-mark--saved {
  color: var(--klar-success);
}
.klar-data-grid__save-mark--not-saved {
  color: var(--klar-danger);
}"""
        -- the polite line that counts the saves: drawn always, so it takes back the gap of the
        -- grid's column while it is empty
        ++ """
.klar-data-grid__save-status {
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}
.klar-data-grid__save-status:empty {
  margin-block-start: calc(-1 * var(--klar-space-1));
}
.klar-data-grid__save-problems {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1);
  margin: 0;
  padding: 0;
  list-style: none;
  font-size: var(--klar-text-sm);
}
.klar-data-grid__save-problem {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  padding: var(--klar-space-1) var(--klar-space-2);
  border: 1px solid var(--klar-danger-border);
  border-radius: var(--klar-radius);
  background: var(--klar-danger-subtle);
}
.klar-data-grid__save-problem > .klar-icon {
  flex: none;
  color: var(--klar-danger);
}
.klar-data-grid__save-text {
  flex: 1;
  min-width: 0;
}"""
        -- A virtual grid (DataGrid.virtual) draws only the rows in view: Elm does the arithmetic
        -- with rows of exactly --klar-row (36px, DataGrid.rowPx) in a box of 480px (boxPx, in pixels
        -- and not rem, so the arithmetic holds at any font size), so the rows are one line high and
        -- the header stays in view; the browser's own scrolling to a focused cell stops below it.
        ++ """
.klar-data-grid__table--virtual {
  max-height: 480px;
  align-content: start;
  scroll-padding-block-start: var(--klar-row);
}
.klar-data-grid__table--virtual .klar-data-grid__row {
  box-sizing: border-box;
  height: var(--klar-row);
}
.klar-data-grid__table--virtual .klar-data-grid__cell,
.klar-data-grid__table--virtual .klar-data-grid__total,
.klar-data-grid__table--virtual .klar-data-grid__input {
  min-height: 0;
}"""
        -- the header row, not its cells: a cell's sticky room would be its own row
        ++ """
.klar-data-grid__table--virtual .klar-data-grid__head .klar-data-grid__row {
  position: sticky;
  inset-block-start: 0;
  z-index: var(--klar-z-sticky);
}"""
        -- the footer row of totals stays in view at the bottom of the box, as the header at the
        -- top; the browser's scrolling to a focused cell stops above it
        ++ """
.klar-data-grid__table--virtual .klar-data-grid__row--foot {
  position: sticky;
  inset-block-end: 0;
  z-index: var(--klar-z-sticky);
}
.klar-data-grid__table--virtual.klar-data-grid__table--footed {
  scroll-padding-block-end: var(--klar-row);
}
.klar-data-grid__spacer {
  pointer-events: none;
}"""
        -- The search of a serverChoice cell being edited ("Searching…", "No matches"), before
        -- what the status line says otherwise
        ++ """
.klar-data-grid__search-note {
  margin-inline-end: var(--klar-space-2);
}"""
        -- Pinned leading columns (DataGrid.pinned), as Klar.Table's pinned columns: their
        -- headers, cells and footer cells stay at the start while the grid scrolls sideways,
        -- side by side over the other cells, with a line at the edge of the last (a shape, also
        -- in forced colours). Each is 12rem wide; the table sets how many there are
        -- (--klar-data-grid-pins) and each pinned cell its place among them
        -- (--klar-data-grid-pin-at), which sets its offset. The focus targets of the other
        -- cells (the cell, its clipboard box, its text box) keep the pinned columns' width of
        -- room at their start (scroll margin), so the browser's scrolling to a focused cell
        -- stops clear of them; the pinned cells have no such margin, so a move within the
        -- pinned columns keeps the sideways scroll. The focus ring, drawn inside the cell, is
        -- never under them. The root is a size container: in a narrow grid (under 480px, as
        -- Klar.Table: a phone, a side panel) the pinned columns scroll with the rest, or they
        -- would cover most of the grid.
        ++ """
.klar-data-grid--pinned {
  container: klar-data-grid / inline-size;
}
.klar-data-grid__table--pinned {
  --klar-data-grid-pin-w: 12rem;
  --klar-data-grid-pins-w: calc(var(--klar-data-grid-pins, 1) * var(--klar-data-grid-pin-w));
}
.klar-data-grid__table--pinned .klar-data-grid__row {
  grid-template-columns: repeat(var(--klar-data-grid-pins, 1), var(--klar-data-grid-pin-w));
}
.klar-data-grid__table--pinned :is(.klar-data-grid__cell, .klar-data-grid__total):not(.klar-data-grid__cell--pinned),
.klar-data-grid__table--pinned .klar-data-grid__cell:not(.klar-data-grid__cell--pinned) :is(.klar-data-grid__clipboard, .klar-data-grid__input) {
  scroll-margin-inline-start: var(--klar-data-grid-pins-w);
}
.klar-data-grid__table--pinned .klar-data-grid__cell--pinned {
  position: sticky;
  inset-inline-start: calc(var(--klar-data-grid-pin-at, 0) * var(--klar-data-grid-pin-w));
  z-index: var(--klar-z-sticky);
}
.klar-data-grid__table--pinned .klar-data-grid__cell--pin-edge {
  border-inline-end: 1px solid var(--klar-border);
}"""
        -- a sticky cell is a stacking context: the focused one (its problem bubble, its text
        -- box) goes over the pinned cells of the rows below
        ++ """
.klar-data-grid__table--pinned .klar-data-grid__cell--pinned:focus-within {
  z-index: calc(var(--klar-z-sticky) + 2);
}"""
        -- the header's over the body's, should a header be scrolled over them
        ++ """
.klar-data-grid__table--pinned .klar-data-grid__header.klar-data-grid__cell--pinned {
  z-index: calc(var(--klar-z-sticky) + 1);
  background: var(--klar-surface-subtle);
}"""
        -- in a virtual grid the sticky header and footer rows stay over the pinned body cells
        -- scrolled under them, the focused one included
        ++ """
.klar-data-grid__table--virtual.klar-data-grid__table--pinned .klar-data-grid__head .klar-data-grid__row,
.klar-data-grid__table--virtual.klar-data-grid__table--pinned .klar-data-grid__row--foot {
  z-index: calc(var(--klar-z-sticky) + 3);
}
.klar-data-grid__table--pinned .klar-data-grid__total.klar-data-grid__cell--pinned {
  background: var(--klar-surface-subtle);
}
@container klar-data-grid (max-width: 480px) {
  .klar-data-grid__table--pinned :is(.klar-data-grid__cell, .klar-data-grid__total):not(.klar-data-grid__cell--pinned),
  .klar-data-grid__table--pinned .klar-data-grid__cell:not(.klar-data-grid__cell--pinned) :is(.klar-data-grid__clipboard, .klar-data-grid__input) {
    scroll-margin-inline-start: 0px;
  }
  .klar-data-grid__table--pinned .klar-data-grid__cell--pinned {
    position: relative;
    inset-inline-start: auto;
    z-index: auto;
  }
}
@media (forced-colors: active) {
  .klar-data-grid__cell--invalid {
    outline: 2px solid CanvasText;
    outline-offset: -2px;
  }
  .klar-data-grid__input {
    outline-color: Highlight;
  }
  .klar-data-grid__cell--changed::before {
    border-block-start-color: CanvasText;
  }
  .klar-data-grid__cell:focus-visible,
  .klar-data-grid__cell:has(> .klar-data-grid__clipboard:focus) {
    outline-color: Highlight;
  }
  .klar-data-grid__cell--selected {
    background: Highlight;
    color: HighlightText;
  }
  .klar-data-grid__save-mark,
  .klar-data-grid__read-only-mark {
    color: CanvasText;
  }"""
        -- The muted ground is dropped in forced colors: a dotted line on the cell's start
        -- edge says "read only" without colour.
        ++ """
  .klar-data-grid__cell--read-only {
    border-inline-start: 2px dotted CanvasText;
  }
  .klar-data-grid__save-problem {
    border-color: CanvasText;
  }"""
        -- a square of the text colour in a ring of the ground (a background alone would be
        -- forced away), seen also on a selected cell's Highlight
        ++ """
  .klar-data-grid__fill-handle {
    forced-color-adjust: none;
    border-color: Canvas;
    background: CanvasText;
  }
  .klar-data-grid__fill-target {
    border-color: Highlight;
  }
}
"""
