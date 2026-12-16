module Klar.Internal.Css.Review exposing (css)

{-| The rules of `review`, part of the stylesheet of the package. Edit the CSS here;
`Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Diff and compare (Klar.Diff, Klar.Compare) - owned by the review group
    --
    -- Structure of a diff:
    --   .klar-diff                      frame: border, radius
    --     .klar-diff__toolbar           counts, layout choice, previous / next change
    --     .klar-diff__notes             "white space is ignored" and the like
    --     .klar-diff__scroll            the box that scrolls (a tab stop in the viewer)
    --       table.klar-diff__table      one tbody for each change and for each run of lines
    --       ul.klar-diff__entries       the changes of a JSON value or the fields of a record
    --     .klar-diff__footer            "Showing 200 of 1,340 changes" and its buttons
    --
    -- Kinds of change are shown by a sign and by hidden text as well as by color:
    -- the colors are only the third cue.
    -- ==========================================================================
    """
.klar-diff {
  --_added-bg: var(--klar-green-50);
  --_added-num: var(--klar-green-100);
  --_added-ink: var(--klar-green-700);
  --_added-mark: color-mix(in srgb, var(--klar-green-500) 34%, var(--klar-green-50));
  --_removed-bg: var(--klar-red-50);
  --_removed-num: var(--klar-red-100);
  --_removed-ink: var(--klar-red-700);
  --_removed-mark: color-mix(in srgb, var(--klar-red-500) 30%, var(--klar-red-50));
  --_changed-ink: var(--klar-amber-700);
  min-width: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  color: var(--klar-text);
  font-size: var(--klar-text-sm);
  overflow: clip;
}"""
        -- ---- Toolbar ------------------------------------------------------------
        ++ """
.klar-diff__toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-1) var(--klar-space-3);
  min-height: var(--klar-control);
  padding: var(--klar-space-1) var(--klar-space-2);
  background: var(--klar-surface-subtle);
  border-bottom: 1px solid var(--klar-border);
}
.klar-diff__stats {
  display: flex;
  align-items: center;
  gap: var(--klar-space-3);
  font-family: var(--klar-font-mono);
  font-weight: var(--klar-weight-bold);
  font-variant-numeric: tabular-nums;
}
.klar-diff__stat {
  display: inline-flex;
  align-items: baseline;
  white-space: nowrap;
}
.klar-diff__stat--added { color: var(--_added-ink); }
.klar-diff__stat--removed { color: var(--_removed-ink); }
.klar-diff__stat--changed { color: var(--_changed-ink); }
.klar-diff__tools {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1) var(--klar-space-3);
  margin-inline-start: auto;
}
.klar-diff__layout,
.klar-diff__nav {
  display: inline-flex;
  align-items: center;
  gap: 2px;
}
.klar-diff__layout {
  height: var(--klar-control);
  padding: 0 2px;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  background: var(--klar-surface);
}
.klar-diff__layout .klar-button[aria-pressed="true"],
.klar-diff__layout .klar-button[aria-pressed="true"]:hover {
  background: var(--klar-primary-subtle);
  color: var(--klar-primary);
}
.klar-diff__counter {
  margin-inline-end: var(--klar-space-1);
  color: var(--klar-text-secondary);
  white-space: nowrap;
}
.klar-diff__notes {
  display: flex;
  flex-wrap: wrap;
  gap: 2px var(--klar-space-4);
  margin: 0;
  padding: var(--klar-space-1) var(--klar-space-3);
  background: var(--klar-warning-subtle);
  border-bottom: 1px solid var(--klar-warning-border);
  list-style: none;
}
.klar-diff__note {
  color: var(--klar-text);
  font-size: var(--klar-text-xs);
}"""
        -- ---- The box that scrolls ----------------------------------------------------
        ++ """
.klar-diff__scroll {
  overflow: auto;
  overscroll-behavior-x: contain;
}
.klar-diff__scroll:focus-visible { outline-offset: -2px; }"""
        -- ---- A text diff -------------------------------------------------------------
        ++ """
.klar-diff__table {
  width: max-content;
  min-width: 100%;
  border-collapse: separate;
  border-spacing: 0;
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-sm);
  line-height: 20px;
}
.klar-diff--wrap .klar-diff__table { width: 100%; }"""
        -- The headings of the columns are for screen readers only.
        ++ """
.klar-diff__head th {
  height: 0;
  padding: 0;
  border: 0;
  line-height: 0;
}
.klar-diff__num,
.klar-diff__mark,
.klar-diff__code,
.klar-diff__filler {
  padding: 0;
  vertical-align: top;
}
.klar-diff__num {
  width: calc(var(--_digits, 3) * 1ch + 14px);
  min-width: calc(var(--_digits, 3) * 1ch + 14px);
  padding: 0 var(--klar-space-1h);
  color: var(--klar-text-muted);
  text-align: end;
  background: var(--klar-surface-subtle);
  -webkit-user-select: none;
  user-select: none;
}
.klar-diff__mark {
  width: 2.2ch;
  min-width: 2.2ch;
  text-align: center;
  font-weight: var(--klar-weight-bold);
  -webkit-user-select: none;
  user-select: none;
}
.klar-diff__code {
  padding: 0 var(--klar-space-2);
  white-space: pre;
  tab-size: 4;
}
.klar-diff--wrap .klar-diff__code {
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.klar-diff__table--unified .klar-diff__code { width: 100%; }
.klar-diff__table--split .klar-diff__code { width: 50%; }"""
        -- In the side-by-side layout each text keeps room for a readable line.
        ++ """
.klar-diff--split .klar-diff__code { min-width: 28ch; }"""
        -- The line itself, at least as tall as a line of text so that an empty line shows.
        ++ """
.klar-diff__text {
  display: block;
  min-height: 20px;
}"""
        -- The columns of a diff are the line numbers, the signs and the text, from the left,
        -- whatever the direction of the page (as in every diff tool); each line of text is
        -- laid out in its own direction.
        ++ """
.klar-diff__scroll { direction: ltr; }
.klar-diff__text { unicode-bidi: plaintext; }"""
        -- A change is a cell of the kind added or removed in every column it spans.
        ++ """
.klar-diff__cell--added { background: var(--_added-bg); }
.klar-diff__cell--removed { background: var(--_removed-bg); }
.klar-diff__num.klar-diff__cell--added { background: var(--_added-num); }
.klar-diff__num.klar-diff__cell--removed { background: var(--_removed-num); }
.klar-diff__mark.klar-diff__cell--added { color: var(--_added-ink); }
.klar-diff__mark.klar-diff__cell--removed { color: var(--_removed-ink); }"""
        -- The side that has no line at this height.
        ++ """
.klar-diff__filler {
  background-color: var(--klar-surface-sunken);
  background-image: repeating-linear-gradient(135deg, transparent 0 5px, var(--klar-border-subtle) 5px 6px);
}"""
        -- The old and the new text are told apart by a line between them.
        ++ """
.klar-diff__table--split .klar-diff__row > :nth-child(4) { border-inline-start: 1px solid var(--klar-border); }
.klar-diff__row { background: var(--klar-surface); }"""
        -- Unchanged lines are a little quieter than the lines that changed.
        ++ """
.klar-diff__code.klar-diff__cell--context { color: var(--klar-text-secondary); }
.klar-diff__context .klar-diff__mark { background: var(--klar-surface); }"""
        -- A change is set off from the lines around it by a hairline.
        ++ """
.klar-diff__hunk > .klar-diff__row:first-child > td { border-top: 1px solid var(--klar-border); }
.klar-diff__hunk > .klar-diff__row:last-child > td { border-bottom: 1px solid var(--klar-border); }"""
        -- What changed inside a line: an insertion is underlined and a deletion struck
        -- through, so that it does not depend on the color.
        ++ """
.klar-diff__ins,
.klar-diff__del {
  border-radius: var(--klar-radius-sm);
  text-decoration-thickness: 1px;
}
.klar-diff__ins {
  background: var(--_added-mark);
  text-decoration: underline;
  text-underline-offset: 2px;
}
.klar-diff__del {
  background: var(--_removed-mark);
  text-decoration: line-through;
}
.klar-diff__ins--whole,
.klar-diff__del--whole {
  text-decoration: none;
}"""
        -- Trailing white space is invisible, so it is shown in the lines that changed.
        ++ """
.klar-diff__trailing {
  background: color-mix(in srgb, var(--klar-red-500) 28%, transparent);
  border-radius: var(--klar-radius-sm);
}
.klar-diff__noeol {
  display: block;
  color: var(--klar-text-muted);
  font-family: var(--klar-font);
  font-size: var(--klar-text-xs);
  font-style: italic;
  line-height: 16px;
  white-space: normal;
  -webkit-user-select: none;
  user-select: none;
}"""
        -- The change the user went to last has a bar on its left side.
        ++ """
.klar-diff__hunk--current > .klar-diff__row > :first-child { box-shadow: inset 3px 0 0 var(--klar-focus-color); }
.klar-diff__mark:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}"""
        -- ---- Folded unchanged lines --------------------------------------------------
        ++ """
.klar-diff__fold,
.klar-diff__fold-row { background: var(--klar-primary-subtle); }
.klar-diff__fold--open .klar-diff__fold-row:first-child .klar-diff__fold-cell { border-bottom-color: var(--klar-border); }
.klar-diff__fold-cell {
  padding: 0;
  background: var(--klar-primary-subtle);
  border-top: 1px solid var(--klar-primary-border);
  border-bottom: 1px solid var(--klar-primary-border);
  font-family: var(--klar-font);
  line-height: 20px;
}"""
        -- The row stays in view while a wide table scrolls sideways.
        ++ """
.klar-diff__fold-button {
  position: sticky;
  inset-inline-start: 0;
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  min-height: 24px;
  padding: 2px var(--klar-space-3);
  background: transparent;
  border: 0;
  color: var(--klar-blue-700);
  font: inherit;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-diff__fold-button:hover { text-decoration: underline; }
}
.klar-diff__fold-button:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-diff__fold-button--static {
  color: var(--klar-text-secondary);
  cursor: default;
}
@media (hover: hover) {
  .klar-diff__fold-button--static:hover { text-decoration: none; }
}
.klar-diff__fold-label {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
}
.klar-diff__fold-icon {
  display: inline-flex;
  color: var(--klar-gray-500);
}"""
        -- "Showing 500 of 20,000 changed lines" and the button that draws more of them.
        ++ """
.klar-diff__fold-cell--more {
  display: table-cell;
  color: var(--klar-text-secondary);
}
.klar-diff__fold-note {
  position: sticky;
  inset-inline-start: 0;
  display: inline-block;
  padding: 2px var(--klar-space-3);
}"""
        -- ---- The changes of JSON and the fields of a record ---------------------------
        ++ """
.klar-diff__entries {
  margin: 0;
  padding: 0;
  list-style: none;
}
.klar-diff__entry {
  display: grid;
  grid-template-columns: 1.4em minmax(8ch, 24ch) minmax(0, 1fr);
  align-items: baseline;
  gap: 0 var(--klar-space-2);
  padding-block: var(--klar-space-1);
  padding-inline: var(--klar-space-2) var(--klar-space-3);
  border-bottom: 1px solid var(--klar-border-subtle);
  line-height: var(--klar-leading);
}
.klar-diff__entry:last-child { border-bottom: 0; }
.klar-diff__entry--added { background: var(--_added-bg); }
.klar-diff__entry--removed { background: var(--_removed-bg); }
.klar-diff__entry--unchanged { color: var(--klar-text-muted); }
.klar-diff__entry--current { box-shadow: inset 3px 0 0 var(--klar-focus-color); }
.klar-diff__entry:focus-visible { outline-offset: -2px; }
.klar-diff__entry-mark {
  font-family: var(--klar-font-mono);
  font-weight: var(--klar-weight-bold);
  text-align: center;
}
.klar-diff__entry--added .klar-diff__entry-mark { color: var(--_added-ink); }
.klar-diff__entry--removed .klar-diff__entry-mark { color: var(--_removed-ink); }
.klar-diff__entry--changed .klar-diff__entry-mark { color: var(--_changed-ink); }
.klar-diff__entry-label {
  font-weight: var(--klar-weight-medium);
  overflow-wrap: anywhere;
}
.klar-diff__entry-label--path {
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight);
}
.klar-diff__entry-values { overflow-wrap: anywhere; }
.klar-diff__entries--fields .klar-diff__value { overflow-wrap: anywhere; }
.klar-diff__entries--json .klar-diff__value {
  font-family: var(--klar-font-mono);
  white-space: pre-wrap;
}
.klar-diff__value--empty,
.klar-diff__value--note {
  color: var(--klar-text-muted);
  font-family: var(--klar-font);
  font-style: italic;
}
.klar-diff__arrow {
  display: inline-block;
  margin-inline: var(--klar-space-2);
  color: var(--klar-text-muted);
}"""
        -- "from → to" reads from the old value to the new one in a page written from right to left too.
        ++ """
:dir(rtl) .klar-diff__arrow { transform: scaleX(-1); }
.klar-diff__cut {
  margin-inline-start: var(--klar-space-1);
  color: var(--klar-text-muted);
  font-family: var(--klar-font);
  font-size: var(--klar-text-xs);
}"""
        -- ---- No changes, too large, more changes -------------------------------------
        ++ """
.klar-diff__empty-text {
  margin: 0;
  padding: var(--klar-space-4) var(--klar-space-3);
  color: var(--klar-text-secondary);
}
.klar-diff__empty .klar-diff__notes { border-top: 1px solid var(--klar-warning-border); }
.klar-diff__summary {
  display: grid;
  gap: var(--klar-space-3);
  padding: var(--klar-space-3);
}
.klar-diff__summary-note {
  margin: 0;
  color: var(--klar-text-muted);
  font-size: var(--klar-text-xs);
}
.klar-diff__footer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1) var(--klar-space-3);
  padding: var(--klar-space-1) var(--klar-space-3);
  background: var(--klar-surface-subtle);
  border-top: 1px solid var(--klar-border);
}
.klar-diff__footer-text { color: var(--klar-text-secondary); }"""
        -- ==========================================================================
        -- Compare (Klar.Compare)
        --
        -- Structure:
        --   .klar-compare                   frame: border, radius, density variables
        --     .klar-compare__toolbar        the switch "Show only differences" and the count
        --     .klar-compare__frame          positioning context for the progress line
        --       .klar-compare__scroll       the box that scrolls (a tab stop)
        --         table.klar-compare__table th[scope=col] for records, th[scope=row] for fields
        -- A cell that differs from the baseline has a sign (a not-equal sign) and hidden
        -- text as well as its color.
        -- ==========================================================================
        ++ """
.klar-compare {
  --_row-h: var(--klar-row);
  --_cell-px: var(--klar-space-3);
  --_cell-py: var(--klar-space-2);
  --_font: var(--klar-text-md);
  min-width: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  color: var(--klar-text);
  font-size: var(--_font);
  overflow: clip;
}
.klar-compare--compact,
:where([data-klar-density="compact"]) .klar-compare:where(:not(.klar-compare--compact, .klar-compare--comfortable)) {
  --_row-h: var(--klar-row-compact);
  --_cell-px: var(--klar-space-2);
  --_cell-py: var(--klar-space-1);
  --_font: var(--klar-text-sm);
}
.klar-compare--comfortable,
:where([data-klar-density="comfortable"]) .klar-compare:where(:not(.klar-compare--compact, .klar-compare--comfortable)) {
  --_row-h: var(--klar-row-comfortable);
  --_cell-px: var(--klar-space-4);
  --_cell-py: var(--klar-space-3);
}
.klar-compare__toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-1) var(--klar-space-4);
  min-height: calc(var(--klar-control) + var(--klar-space-2));
  padding: var(--klar-space-1) var(--klar-space-3);
  border-bottom: 1px solid var(--klar-border);
}
.klar-compare__summary {
  margin-inline-start: auto;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}
.klar-compare__frame {
  position: relative;
  min-height: 0;
}
.klar-compare__scroll {
  overflow: auto;
  overscroll-behavior-x: contain;
}
.klar-compare__scroll:focus-visible { outline-offset: -2px; }
.klar-compare__table {
  width: 100%;
  border-collapse: separate;
  border-spacing: 0;
  table-layout: auto;
}"""
        -- ---- Headings of the columns: the records -------------------------------------
        ++ """
.klar-compare__corner,
.klar-compare__head {
  position: sticky;
  top: 0;
  z-index: calc(var(--klar-z-sticky) + 2);
  padding: var(--klar-space-2) var(--_cell-px);
  background: var(--klar-gray-50);
  border-bottom: 1px solid var(--klar-border);
  color: var(--klar-text);
  font-size: var(--klar-text-md);
  font-weight: var(--klar-weight-bold);
  line-height: var(--klar-leading-tight);
  text-align: start;
  vertical-align: bottom;
}
.klar-compare__head {
  min-width: 11rem;
  max-width: 22rem;
  border-inline-start: 1px solid var(--klar-border-subtle);
}
.klar-compare__corner {
  inset-inline-start: 0;
  z-index: calc(var(--klar-z-sticky) + 3);
  min-width: 8rem;
  max-width: 14rem;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}
.klar-compare__head--baseline { background: var(--klar-primary-subtle); }
.klar-compare__title { overflow-wrap: anywhere; }
.klar-compare__tag {
  display: inline-block;
  margin-top: var(--klar-space-1);
  padding: 0 var(--klar-space-1);
  background: var(--klar-surface);
  border: 1px solid var(--klar-primary-border);
  border-radius: var(--klar-radius-sm);
  color: var(--klar-blue-700);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  line-height: 16px;
}"""
        -- The button that makes a record the baseline (onBaseline); the baseline's own looks
        -- like the tag and cannot be pressed.
        ++ """
.klar-compare__pick {
  display: inline-block;
  margin-top: var(--klar-space-1);
  padding: 0 var(--klar-space-1);
  background: transparent;
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-sm);
  color: var(--klar-text-secondary);
  font: inherit;
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
  line-height: 16px;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-compare__pick:hover { background: var(--klar-surface-hover); color: var(--klar-text); }
}
.klar-compare__pick:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: 1px; }
.klar-compare__pick--baseline,
.klar-compare__pick--baseline:hover {
  background: var(--klar-surface);
  border-color: var(--klar-primary-border);
  color: var(--klar-blue-700);
  cursor: default;
}"""
        -- ---- Rows: the fields ---------------------------------------------------------
        ++ """
.klar-compare__label {
  position: sticky;
  inset-inline-start: 0;
  z-index: var(--klar-z-sticky);
  min-width: 8rem;
  max-width: 14rem;
  padding: var(--_cell-py) var(--_cell-px);
  background: var(--klar-surface);
  border-bottom: 1px solid var(--klar-border-subtle);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-medium);
  line-height: var(--klar-leading);
  text-align: start;
  vertical-align: top;
  overflow-wrap: anywhere;
}
.klar-compare__cell {
  min-width: 11rem;
  max-width: 22rem;
  height: var(--_row-h);
  padding: var(--_cell-py) var(--_cell-px);
  border-bottom: 1px solid var(--klar-border-subtle);
  border-inline-start: 1px solid var(--klar-border-subtle);
  line-height: var(--klar-leading);
  vertical-align: top;
  overflow-wrap: anywhere;
}
.klar-compare__group:last-child .klar-compare__row:last-child > * { border-bottom: 0; }
.klar-compare__cell--baseline { background: var(--klar-surface-subtle); }"""
        -- A cell that differs: a sign, an amber bar at the start and a tint.
        ++ """
.klar-compare__cell--differs {
  background: var(--klar-warning-subtle);
  box-shadow: inset calc(3px * var(--_dir, 1)) 0 0 var(--klar-amber-500);
}"""
        -- The bar and the animation of the progress line run the other way in a page that
        -- is written from right to left.
        ++ """
:dir(rtl) .klar-compare { --_dir: -1; }
.klar-compare__sign {
  margin-inline-end: var(--klar-space-1);
  color: var(--klar-amber-700);
  font-weight: var(--klar-weight-bold);
}"""
        -- A row where every record is equal is quieter than the rows that differ.
        ++ """
.klar-compare__row--equal > .klar-compare__cell,
.klar-compare__row--equal > .klar-compare__label {
  color: var(--klar-text-muted);
}
.klar-compare__value { overflow-wrap: anywhere; }
.klar-compare__none-mark { color: var(--klar-text-muted); }
@media (hover: hover) {
  .klar-compare__row:hover > .klar-compare__cell--same,
  .klar-compare__row:hover > .klar-compare__cell--alone { background: var(--klar-surface-hover); }
}
@media (hover: hover) {
  .klar-compare__row:hover > .klar-compare__label { background: var(--klar-surface-hover); }
}
.klar-compare__heading-row { background: var(--klar-gray-50); }
.klar-compare__heading {
  padding: var(--klar-space-1) var(--_cell-px);
  background: var(--klar-gray-50);
  border-top: 1px solid var(--klar-border);
  border-bottom: 1px solid var(--klar-border);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-bold);
  letter-spacing: 0.04em;
  text-align: start;
  text-transform: uppercase;
}"""
        -- The text stays in view while the table scrolls sideways.
        ++ """
.klar-compare__heading-text {
  position: sticky;
  inset-inline-start: var(--_cell-px);
  display: inline-block;
}"""
        -- Long text and its word diff.
        ++ """
.klar-compare__cell--long { white-space: pre-wrap; }
.klar-compare__ins,
.klar-compare__del {
  border-radius: var(--klar-radius-sm);
  text-decoration-thickness: 1px;
}
.klar-compare__ins {
  background: color-mix(in srgb, var(--klar-green-500) 34%, var(--klar-green-50));
  text-decoration: underline;
  text-underline-offset: 2px;
}
.klar-compare__del {
  background: color-mix(in srgb, var(--klar-red-500) 30%, var(--klar-red-50));
  text-decoration: line-through;
}"""
        -- ---- Without differences, refreshing --------------------------------------------
        ++ """
.klar-compare__none { padding: 0; }
.klar-compare--alone .klar-compare__summary { color: var(--klar-text-muted); }
.klar-compare--refreshing .klar-compare__table {
  opacity: 0.55;
  transition: opacity var(--klar-dur) var(--klar-ease);
}
.klar-compare__progress {
  position: absolute;
  top: 0;
  inset-inline: 0;
  z-index: calc(var(--klar-z-sticky) + 4);
  height: 2px;
  overflow: hidden;
  background: var(--klar-primary-subtle);
  pointer-events: none;
}
.klar-compare__progress::after {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  inset-inline-start: 0;
  width: 25%;
  background: var(--klar-primary);
  animation: klar-compare-progress 1.2s var(--klar-ease) infinite;
}
@keyframes klar-compare-progress {
  from { transform: translateX(calc(-100% * var(--_dir, 1))); }
  to { transform: translateX(calc(400% * var(--_dir, 1))); }
}"""
        -- The skeleton is drawn in the same table, without the sticky headings.
        ++ """
.klar-compare--loading .klar-compare__corner,
.klar-compare--loading .klar-compare__head { position: static; }"""
        -- ==========================================================================
        -- Forced colors (Windows high contrast): the tints and the bars are gone, so the
        -- marks that carry the meaning are drawn with system colors. The signs, the hidden
        -- text, the underline of an insertion and the strike-through of a deletion are
        -- there already.
        -- ==========================================================================
        ++ """
@media (forced-colors: active) {
  .klar-diff__hunk--current > .klar-diff__row > :first-child,
  .klar-diff__entry--current {
    box-shadow: none;
    outline: 3px solid Highlight;
    outline-offset: -3px;
  }
  .klar-diff__ins,
  .klar-compare__ins { text-decoration: underline 2px; }
  .klar-diff__del,
  .klar-compare__del { text-decoration: line-through 2px; }
  .klar-diff__trailing { outline: 1px solid CanvasText; }
  .klar-compare__cell--differs {
    box-shadow: none;
    border-inline-start: 3px solid Highlight;
  }
  .klar-compare__head--baseline { border-bottom: 3px solid Highlight; }
  .klar-compare__pick { border-color: ButtonText; color: ButtonText; }
  .klar-compare__pick--baseline,
  .klar-compare__pick--baseline:hover { border: 2px solid Highlight; color: CanvasText; }
  .klar-compare__pick:focus-visible { outline-color: Highlight; }
  .klar-compare__progress::after { background: Highlight; }
}
"""
