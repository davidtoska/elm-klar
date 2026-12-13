module Klar.Internal.Css.DataGrid exposing (css)

{-| The rules of `Klar.DataGrid`, part of the stylesheet of the package. Edit the CSS
here; `Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    """
/* ==========================================================================
   Data grid (Klar.DataGrid): an editable grid of typed cells. Rows are CSS grid rows of
   equal columns; the focused cell carries the ring, in forced colours too.
   ========================================================================== */

.klar-data-grid {
  display: grid;
  min-width: 0;
  overflow: auto;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
  font-size: var(--klar-text-sm);
  color: var(--klar-text);
}

.klar-data-grid__head,
.klar-data-grid__body {
  display: contents;
}

.klar-data-grid__row {
  display: grid;
  grid-auto-flow: column;
  grid-auto-columns: minmax(8rem, 1fr);
  border-bottom: 1px solid var(--klar-border-subtle);
}

.klar-data-grid__body .klar-data-grid__row:last-child {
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
  min-width: 0;
  min-height: var(--klar-row);
  padding: var(--klar-space-2) var(--klar-space-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  outline: none;
}

.klar-data-grid__cell:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}

/* A cell whose typed text differs from the row: a tinted background and a corner
   mark (not colour alone; the hidden "changed" text speaks it). */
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
}

.klar-data-grid__cell--editing {
  padding: 0;
}

.klar-data-grid__input {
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

@media (forced-colors: active) {
  .klar-data-grid__input {
    outline-color: Highlight;
  }

  .klar-data-grid__cell--changed::before {
    border-block-start-color: CanvasText;
  }

  .klar-data-grid__cell:focus-visible {
    outline-color: Highlight;
  }
}
"""
