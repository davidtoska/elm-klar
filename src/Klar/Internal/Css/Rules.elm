module Klar.Internal.Css.Rules exposing (css)

{-| The rules of `rules`, part of the stylesheet of the package. Edit the CSS here;
`Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Rules group: rule builder, filter bar, saved views
    -- Thin gray lines: the rule tree is drawn with 1px gray connector
    -- lines - a vertical trunk under each group and a small right-angle elbow
    -- into every child - made with borders on pseudo-elements, no images.
    -- ==========================================================================
    --
    -- ---- Condition editor (shared by builder and filter bar) -------------
    --
    -- Field and operator pickers are Klar.Select, values are Klar.TextInput,
    -- Klar.DatePicker, Klar.Select or Klar.MultiSelect.
    """
.klar-rule-editor__field,
.klar-rule-editor__operator,
.klar-rule-editor__value { min-width: 0; }
.klar-rule-editor__values {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  gap: var(--klar-space-1h);
  min-width: 0;
}"""
        -- "og" travels with the second value when a range wraps
        ++ """
.klar-rule-editor__range-end {
  display: flex;
  align-items: flex-start;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-rule-editor__and {
  display: inline-flex;
  flex: none;
  align-items: center;
  height: var(--klar-control);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}"""
        -- The pickers keep their own error text for screen readers; the node shows
        -- one visible message under the whole line.
        ++ """
.klar-rule-editor__field .klar-field__error,
.klar-rule-editor__operator .klar-field__error,
.klar-rule-editor__value .klar-field__error {
  position: absolute;
  width: 1px;
  height: 1px;
  margin: -1px;
  padding: 0;
  overflow: hidden;
  clip: rect(0, 0, 0, 0);
  white-space: nowrap;
  border: 0;
}"""
        -- ---- Rule builder -----------------------------------------------------
        ++ """
.klar-rules {
  --_line: var(--klar-gray-300);
  --_trunk: 13px;   /* x of the trunk inside a group: the centre of its chevron */
  --_indent: 18px;  /* from the trunk to the child: elbow + air */
  --_gap: 18px;     /* between siblings, room for the quiet "og" / "eller" */
  --_lead: 5px;     /* from the chevron's lower edge to the first child */
  --_nest: var(--klar-space-1);  /* the top and left padding of a nested group */
  min-width: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
}
.klar-rules__group {
  --_bg: var(--klar-surface);
  position: relative;
  min-width: 0;
  background: var(--_bg);
}
.klar-rules__group--root {
  padding: var(--klar-space-2h) var(--klar-space-3) var(--klar-space-3) var(--klar-space-2h);
  border-radius: var(--klar-radius-lg) var(--klar-radius-lg) 0 0;
}
.klar-rules__group--nested {
  padding: var(--_nest) calc(var(--_nest) + var(--klar-space-1)) calc(var(--_nest) + var(--klar-space-1)) var(--_nest);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
}
.klar-rules__group--odd { --_bg: var(--klar-gray-50); }
.klar-rules__group--collapsed { padding-bottom: var(--klar-space-1); }
.klar-rules__group--root.klar-rules__group--collapsed { padding-bottom: var(--klar-space-2h); }
.klar-rules__group--invalid { border-color: var(--klar-danger); }"""
        -- Group header: chevron, combinator, "of the following", Not ... count, menu
        ++ """
.klar-rules__head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1) var(--klar-space-2);
  min-height: max(28px, var(--klar-control-sm));
  min-width: 0;
}"""
        -- "Alle" / "Minst én": a small Klar.SegmentedControl
        ++ """
.klar-rules__combinator { display: inline-flex; }
.klar-rules__phrase {
  color: var(--klar-text-secondary);
  white-space: nowrap;
}
.klar-rules__negate {
  display: inline-flex;
  align-items: center;
  margin-left: var(--klar-space-1h);
  color: var(--klar-text-secondary);
}
.klar-rules__group--negated > .klar-rules__head .klar-rules__negate { color: var(--klar-text); }
.klar-rules__peek {
  flex: 1 1 140px;
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}
.klar-rules__head-end {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  margin-left: auto;
}
.klar-rules__count {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
  white-space: nowrap;
}"""
        -- The tree: trunk + elbows
        ++ """
.klar-rules__body { min-width: 0; }
.klar-rules__children {
  position: relative;
  margin: 0 0 0 var(--_trunk);
  padding: 0;
  list-style: none;
}
.klar-rules__child {
  position: relative;
  min-width: 0;
  padding-left: var(--_indent);
}
.klar-rules__child:first-child { margin-top: var(--_lead); }
.klar-rules__child + .klar-rules__child { margin-top: var(--_gap); }
.klar-rules__child--condition { --_elbow: calc(var(--klar-control) / 2); }  /* middle of a control, at every density */
.klar-rules__child--group { --_elbow: calc(1px + var(--_nest) + max(28px, var(--klar-control-sm)) / 2); } /* middle of a nested group's header: border, padding, half the header */
.klar-rules__child--add { --_elbow: calc(var(--klar-control-sm) / 2); }     /* middle of a small button */"""
        -- the trunk piece next to a child: up to its previous sibling (or the
        -- chevron), down to the next sibling, or only to the elbow for the last
        ++ """
.klar-rules__child::before {
  content: "";
  position: absolute;
  top: calc(-1 * var(--_gap));
  bottom: 0;
  left: 0;
  border-left: 1px solid var(--_line);
}
.klar-rules__child:first-child::before { top: calc(-1 * var(--_lead)); }
.klar-rules__child:last-child::before {
  bottom: auto;
  height: calc(var(--_gap) + var(--_elbow));
}
.klar-rules__child:first-child:last-child::before { height: calc(var(--_lead) + var(--_elbow)); }"""
        -- the right-angle elbow into the child
        ++ """
.klar-rules__child::after {
  content: "";
  position: absolute;
  top: var(--_elbow);
  left: 0;
  width: calc(var(--_indent) - 5px);
  border-top: 1px solid var(--_line);
}"""
        -- "og" / "eller" sits on the trunk between two siblings; it comes after the
        -- trunk piece of its own child in the page, so it is drawn over the line
        ++ """
.klar-rules__joiner {
  position: absolute;
  top: calc(var(--_gap) / -2);
  left: 0;
  padding: 0 3px;
  background: var(--_bg);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-xs);
  line-height: 13px;
  white-space: nowrap;
  transform: translate(-50%, -50%);
  -webkit-user-select: none;
  user-select: none;
}"""
        -- A condition: [field] [operator] [value(s)] ........ [up][down][copy][x]
        ++ """
.klar-rules__condition {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto;
  align-items: start;
  column-gap: var(--klar-space-2);
  min-width: 0;
}
.klar-rules__editor {
  container: klar-rule-line / inline-size;
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-rules__editor > .klar-rule-editor__field { flex: 0 1 180px; min-width: 128px; }
.klar-rules__editor > .klar-rule-editor__operator { flex: 0 1 150px; min-width: 96px; }
.klar-rules__editor > .klar-rule-editor__values { flex: 1 1 220px; }
.klar-rules__editor .klar-rule-editor__value--text { flex: 1 1 200px; max-width: 360px; }
.klar-rules__editor .klar-rule-editor__value--choice { flex: 1 1 200px; max-width: 300px; }
.klar-rules__editor .klar-rule-editor__value--many { flex: 1 1 260px; }
.klar-rules__editor .klar-rule-editor__value--number,
.klar-rules__editor .klar-rule-editor__value--days { flex: 0 1 120px; min-width: 90px; }
.klar-rules__editor .klar-rule-editor__value--date { flex: 0 1 168px; min-width: 150px; }"""
        -- Not room for field, operator and value on one line: the field and the
        -- operator share the first line at equal width and the value fills the second,
        -- so the edges line up instead of making a ragged one. Less than two pickers
        -- side by side (about 270px, a side panel, a phone): one per line, full width.
        -- min-width 0: in a very narrow builder the pickers shrink with the line
        -- instead of running into the move / copy / remove buttons.
        ++ """
@container klar-rule-line (max-width: 560px) {
  .klar-rules__editor > .klar-rule-editor__field,
  .klar-rules__editor > .klar-rule-editor__operator { flex: 1 1 130px; min-width: 0; }
  .klar-rules__editor > .klar-rule-editor__values { flex: 1 1 100%; min-width: 0; }
  .klar-rules__editor .klar-rule-editor__value,
  .klar-rules__editor .klar-rule-editor__range-end { flex: 1 1 130px; max-width: none; }
}
.klar-rules__actions {
  display: flex;
  align-items: center;
  height: var(--klar-control);
}
.klar-rules__issue {
  grid-column: 1 / -1;
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  margin-top: var(--klar-space-1);
  color: var(--klar-danger);
  font-size: var(--klar-text-sm);
  line-height: 1.35;
}
.klar-rules__issue .klar-icon { --klar-icon-size: 13px; }
.klar-rules__issue--inline { margin: 0 0 0 var(--klar-space-1h); }"""
        -- The last line of a group: + Regel  + Gruppe
        ++ """
.klar-rules__add {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px var(--klar-space-1);
  min-height: 26px;
  margin-left: calc(var(--klar-space-1h) * -1);
}
.klar-rules__empty {
  margin-left: var(--klar-space-1h);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}"""
        -- Footer: summary sentence, match count, toolbar, JSON
        ++ """
.klar-rules__footer {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1h);
  padding: var(--klar-space-2) var(--klar-space-3);
  background: var(--klar-surface-subtle);
  border-top: 1px solid var(--klar-border);
  border-radius: 0 0 var(--klar-radius-lg) var(--klar-radius-lg);
}
.klar-rules__summary {
  display: flex;
  align-items: flex-start;
  gap: var(--klar-space-2);
  min-width: 0;
}
.klar-rules__summary-icon {
  display: flex;
  padding-top: 2px;
  color: var(--klar-text-muted);
}
.klar-rules__sentence {
  flex: 1 1 auto;
  min-width: 0;
  line-height: 20px;
  color: var(--klar-text);
  overflow-wrap: anywhere;
}
.klar-rules__matches {
  display: inline-flex;
  flex: none;
  align-items: center;
  gap: var(--klar-space-1h);
  line-height: 20px;
  color: var(--klar-text-secondary);
  white-space: nowrap;
}
.klar-rules__matches strong {
  color: var(--klar-text);
  font-weight: var(--klar-weight-bold);
}
.klar-rules__toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px var(--klar-space-1);
  margin-left: calc(var(--klar-space-2) * -1);
}
.klar-rules__undo {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  margin-left: auto;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}
.klar-rules__panel {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1h);
  padding-top: 2px;
}
.klar-rules__panel-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-2);
}
.klar-rules__panel-title {
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-bold);
  letter-spacing: 0.06em;
  text-transform: uppercase;
  color: var(--klar-text-muted);
}
.klar-rules__json {
  max-height: 280px;
  margin: 0;
  padding: var(--klar-space-2) var(--klar-space-2h);
  overflow: auto;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius);
  color: var(--klar-gray-800);
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-sm);
  line-height: 1.5;
  white-space: pre;
}
.klar-rules__json:focus-visible {
  outline: none;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}
.klar-rules__import {
  display: block;
  width: 100%;
  min-height: 120px;
  padding: var(--klar-space-1h) var(--klar-control-px);
  resize: vertical;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border-strong);
  border-radius: var(--klar-radius);
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-sm);
  line-height: 1.5;
}
@media (hover: hover) {
  .klar-rules__import:hover { border-color: var(--klar-gray-400); }
}
.klar-rules__import:focus {
  outline: none;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}
.klar-rules__import::placeholder { color: var(--klar-text-muted); }
.klar-rules__import--invalid { border-color: var(--klar-danger); }
.klar-rules__import--invalid:focus { border-color: var(--klar-danger); box-shadow: 0 0 0 3px var(--klar-danger-border); }
.klar-rules__panel .klar-rules__issue { margin-top: 0; }
.klar-rules__hint {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}
.klar-rules__panel-actions {
  display: flex;
  gap: var(--klar-space-1h);
}"""
        -- Density: the tree, the header lines and the footer follow the application
        ++ """
:where([data-klar-density="compact"]) .klar-rules {
  --_gap: calc(var(--klar-space-3) + var(--klar-space-1) / 2);
  --_lead: calc(var(--klar-space-1) * 0.75);
  --_nest: calc(var(--klar-space-1) / 2);
}
:where([data-klar-density="compact"]) .klar-rules__group--root { padding: var(--klar-space-2) var(--klar-space-2) var(--klar-space-2) calc(var(--klar-space-1) * 1.5); }
:where([data-klar-density="compact"]) .klar-rules__footer { gap: var(--klar-space-1); padding: calc(var(--klar-space-1) * 1.5) calc(var(--klar-space-1) * 2.5); }
:where([data-klar-density="comfortable"]) .klar-rules {
  --_gap: calc(var(--klar-space-5) + var(--klar-space-1) / 2);
  --_lead: calc(var(--klar-space-1) * 1.75);
  --_nest: calc(var(--klar-space-1) * 1.5);
}
:where([data-klar-density="comfortable"]) .klar-rules__group--root { padding: calc(var(--klar-space-3) + var(--klar-space-1) / 2) var(--klar-space-4) var(--klar-space-4) calc(var(--klar-space-3) + var(--klar-space-1) / 2); }
:where([data-klar-density="comfortable"]) .klar-rules__footer { gap: var(--klar-space-2); padding: calc(var(--klar-space-1) * 2.5) var(--klar-space-4); }"""
        -- Forced colors: the states that are only a color or a shadow get a system color
        ++ """
@media (forced-colors: active) {
  .klar-rules__group--invalid { border: 2px dashed CanvasText; }
  .klar-rules__json:focus-visible,
  .klar-rules__import:focus { outline: 2px solid Highlight; outline-offset: 1px; }
  .klar-rules__import--invalid { border: 2px dashed CanvasText; }
  .klar-rules__issue { color: CanvasText; }
}"""
        -- ---- Filter bar ---------------------------------------------------------
        ++ """
.klar-filterbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-filterbar__presets {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
}
.klar-filterbar__quick {
  display: inline-flex;
  flex-wrap: wrap;
  gap: var(--klar-space-1);
}
.klar-filterbar__pill {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  height: var(--klar-control-sm);
  padding: 0 var(--klar-space-2h);
  background: var(--klar-surface);
  border: 1px solid var(--klar-border-strong);
  border-radius: var(--klar-radius-full);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-medium);
  line-height: 1;
  white-space: nowrap;
  transition: background-color var(--klar-dur-fast) var(--klar-ease), border-color var(--klar-dur-fast) var(--klar-ease);
}
@media (hover: hover) {
  .klar-filterbar__pill:hover {
    border-color: var(--klar-gray-400);
    color: var(--klar-text);
  }
}
.klar-filterbar__pill:focus-visible {
  outline: none;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}
.klar-filterbar__pill-check {
  display: inline-flex;
  width: 12px;
  color: var(--klar-gray-400);
}
.klar-filterbar__pill:not(.klar-filterbar__pill--on) .klar-filterbar__pill-check { display: none; }
.klar-filterbar__pill--on {
  padding-left: var(--klar-space-2);
  background: var(--klar-primary-subtle);
  border-color: var(--klar-blue-300);
  color: var(--klar-blue-700);
}
.klar-filterbar__pill--on .klar-filterbar__pill-check { color: var(--klar-blue-600); }
@media (hover: hover) {
  .klar-filterbar__pill--on:hover { border-color: var(--klar-blue-400); color: var(--klar-blue-800); }
}"""
        -- A preset that does not fit the fields: drawn, but it cannot be turned on
        ++ """
.klar-filterbar__pill--invalid,
.klar-filterbar__pill--invalid:hover {
  border-style: dashed;
  border-color: var(--klar-border-strong);
  color: var(--klar-text-muted);
  cursor: not-allowed;
}
.klar-filterbar__divider {
  width: 1px;
  height: 18px;
  margin: 0 2px;
  background: var(--klar-border);
}
.klar-filterbar__prefix,
.klar-filterbar__joiner {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
  white-space: nowrap;
}
.klar-filterbar__chips {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-filterbar__item {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
  max-width: 100%;
}
.klar-filterbar__anchor { min-width: 0; }
.klar-filterbar__chip {
  display: inline-flex;
  align-items: stretch;
  max-width: 100%;
  height: var(--klar-control-sm);
  background: var(--klar-blue-50);
  border: 1px solid var(--klar-blue-200);
  border-radius: var(--klar-radius);
  color: var(--klar-gray-800);
  font-size: var(--klar-text-sm);
  line-height: 1;
}
.klar-filterbar__chip-main {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  min-width: 0;
  max-width: 340px;
  padding: 0 var(--klar-space-1h) 0 var(--klar-space-2);
  background: transparent;
  border: 0;
  border-radius: var(--klar-radius) 0 0 var(--klar-radius);
  color: inherit;
  font: inherit;
  white-space: nowrap;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-filterbar__chip-main:hover { background: var(--klar-blue-100); }
}
.klar-filterbar__chip-main:focus-visible,
.klar-filterbar__chip-remove:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -1px;
}
.klar-filterbar__chip-main--static { cursor: default; }
@media (hover: hover) {
  .klar-filterbar__chip-main--static:hover { background: transparent; }
}
.klar-filterbar__chip-field { color: var(--klar-gray-700); flex: none; }
.klar-filterbar__chip-op { color: var(--klar-text-muted); flex: none; }
.klar-filterbar__chip-value {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  color: var(--klar-text);
  font-weight: var(--klar-weight-medium);
}
.klar-filterbar__chip-remove {
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  width: 24px;
  padding: 0;
  background: transparent;
  border: 0;
  border-left: 1px solid var(--klar-blue-200);
  border-radius: 0 var(--klar-radius) var(--klar-radius) 0;
  color: var(--klar-gray-600);
}
@media (hover: hover) {
  .klar-filterbar__chip-remove:hover { background: var(--klar-blue-100); color: var(--klar-text); }
}
.klar-filterbar__chip--open {
  border-color: var(--klar-blue-400);
  box-shadow: 0 0 0 1px var(--klar-blue-400);
}
.klar-filterbar__chip--incomplete {
  background: var(--klar-surface);
  border-style: dashed;
  border-color: var(--klar-gray-400);
}
.klar-filterbar__chip--incomplete .klar-filterbar__chip-remove { border-left-color: var(--klar-gray-300); }
@media (hover: hover) {
  .klar-filterbar__chip--incomplete .klar-filterbar__chip-main:hover,
  .klar-filterbar__chip--incomplete .klar-filterbar__chip-remove:hover { background: var(--klar-gray-50); }
}
.klar-filterbar__chip--incomplete .klar-filterbar__chip-value { color: var(--klar-text-muted); }
.klar-filterbar__chip--group {
  background: var(--klar-gray-50);
  border-color: var(--klar-border-strong);
}
.klar-filterbar__chip--group .klar-filterbar__chip-remove { border-left-color: var(--klar-border); }
@media (hover: hover) {
  .klar-filterbar__chip--group .klar-filterbar__chip-remove:hover { background: var(--klar-gray-100); }
}
.klar-filterbar__chip--group .klar-filterbar__chip-value { font-weight: var(--klar-weight); }
.klar-filterbar__add .klar-button { border-style: dashed; box-shadow: none; }
.klar-filterbar__add .klar-button:focus-visible { border-style: solid; }
.klar-filterbar__count {
  margin-left: auto;
  padding-left: var(--klar-space-2);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
  white-space: nowrap;
}
.klar-filterbar__count strong {
  color: var(--klar-text);
  font-weight: var(--klar-weight-bold);
}"""
        -- The offer to undo a removal, in a status region that is always in the page
        ++ """
.klar-filterbar__undo {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}"""
        -- The editor popover
        --
        -- The popup starts at its button, a page gutter in from the edge: on a phone it
        -- is narrowed so that it ends inside the screen too.
        ++ """
.klar-filterbar__popup {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2h);
  width: 340px;
  max-width: calc(100vw - var(--klar-space-12));
  padding: var(--klar-space-3) var(--klar-space-3) var(--klar-space-2h);
  outline: none;
}
.klar-filterbar__popup-title {
  font-size: var(--klar-text-md);
  font-weight: var(--klar-weight-bold);
}
.klar-filterbar__row {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1);
  min-width: 0;
}
.klar-filterbar__caption {
  color: var(--klar-gray-700);
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-medium);
  line-height: 1.3;
}
.klar-filterbar__popup .klar-rule-editor__values { flex-wrap: nowrap; }
.klar-filterbar__popup .klar-rule-editor__value { flex: 1 1 0; }
.klar-filterbar__popup .klar-rule-editor__values--range { flex-wrap: wrap; }
.klar-filterbar__popup .klar-rule-editor__values--range > .klar-rule-editor__value,
.klar-filterbar__popup .klar-rule-editor__range-end { flex: 1 1 130px; }
.klar-filterbar__issue {
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  margin-top: -2px;
  color: var(--klar-danger);
  font-size: var(--klar-text-sm);
}
.klar-filterbar__issue .klar-icon { --klar-icon-size: 13px; }
.klar-filterbar__popup-footer {
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  margin: 2px calc(var(--klar-space-3) * -1) 0;
  padding: var(--klar-space-2h) var(--klar-space-3) 0;
  border-top: 1px solid var(--klar-border-subtle);
}
.klar-filterbar__popup-footer > .klar-button--ghost { margin-left: calc(var(--klar-space-2) * -1); }
.klar-filterbar__spacer { flex: 1 1 auto; }
:where([data-klar-density="compact"]) .klar-filterbar { gap: var(--klar-space-1); }
:where([data-klar-density="compact"]) .klar-filterbar__popup { gap: var(--klar-space-2); }
:where([data-klar-density="comfortable"]) .klar-filterbar { gap: var(--klar-space-2); }
:where([data-klar-density="comfortable"]) .klar-filterbar__popup { gap: var(--klar-space-3); }
@media (forced-colors: active) {
  .klar-filterbar__pill--on { border: 2px solid Highlight; }
  .klar-filterbar__pill--on .klar-filterbar__pill-check { color: Highlight; }
  .klar-filterbar__pill:focus-visible { outline: 2px solid Highlight; outline-offset: 1px; }
  .klar-filterbar__pill--invalid { color: GrayText; border-color: GrayText; }
  .klar-filterbar__chip--open { outline: 2px solid Highlight; outline-offset: 1px; }
  .klar-filterbar__chip-main:focus-visible,
  .klar-filterbar__chip-remove:focus-visible { outline-color: Highlight; }
  .klar-filterbar__issue { color: CanvasText; }
}"""
        -- ---- Match count (rule builder and filter bar) --------------------------
        ++ """
.klar-rule-count {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
  min-width: 0;
}
.klar-rule-count__text {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
  white-space: nowrap;
}"""
        -- the old count stays while the new one is worked out, dimmed
        ++ """
.klar-rule-count--refreshing .klar-rule-count__text > strong { opacity: 0.6; }
.klar-rule-count__problem {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  color: var(--klar-danger);
}
.klar-rule-count__problem .klar-icon { --klar-icon-size: 13px; }
.klar-rule-count__old {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-xs);
}
@media (forced-colors: active) {
  .klar-rule-count__problem { color: CanvasText; }
}"""
        -- ---- Saved views --------------------------------------------------------
        ++ """
.klar-savedviews__popup {
  width: 360px;
  max-width: calc(100vw - var(--klar-space-12));
  padding: var(--klar-space-1);
  outline: none;
}
.klar-savedviews__heading {
  padding: var(--klar-space-1h) var(--klar-space-2) var(--klar-space-1);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-bold);
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.klar-savedviews__empty {
  padding: var(--klar-space-1) var(--klar-space-2) var(--klar-space-2);
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-sm);
}"""
        -- The status, the notice of old data and the list, one tree in every state.
        ++ """
.klar-savedviews__views {
  min-width: 0;
}"""
        -- Loading the views, or a failure with its retry; empty while views are shown.
        -- It takes focus from "Try again" while the views load again.
        ++ """
.klar-savedviews__status {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-2);
}
.klar-savedviews__status:focus {
  outline: none;
}
.klar-savedviews__list {
  max-height: 300px;
  overflow-y: auto;
}
.klar-savedviews__item {
  display: flex;
  align-items: center;
  gap: 2px;
  min-height: 34px;
  padding-right: 2px;
  border-radius: var(--klar-radius);
}
.klar-savedviews__item:hover,
.klar-savedviews__item:focus-within { background: var(--klar-gray-50); }
.klar-savedviews__apply {
  display: flex;
  flex: 1 1 auto;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
  min-height: 34px;
  padding: var(--klar-space-1) var(--klar-space-1h);
  background: transparent;
  border: 0;
  border-radius: var(--klar-radius);
  color: var(--klar-text);
  font: inherit;
  text-align: left;
}
.klar-savedviews__apply:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-savedviews__check {
  display: inline-flex;
  flex: none;
  width: 16px;
  color: var(--klar-primary);
}
.klar-savedviews__text {
  display: flex;
  flex-direction: column;
  gap: 1px;
  min-width: 0;
}
.klar-savedviews__name {
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
  line-height: 1.3;
}
.klar-savedviews__item--active .klar-savedviews__name { font-weight: var(--klar-weight-medium); }
.klar-savedviews__note {
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
  line-height: 1.3;
}
.klar-savedviews__modified {
  flex: none;
  color: var(--klar-amber-700);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-medium);
}
.klar-savedviews__row-actions {
  display: inline-flex;
  flex: none;
  align-items: center;
}
.klar-savedviews__row-actions .klar-savedviews__star[aria-pressed="true"] { --_fg: var(--klar-amber-600); }"""
        -- A locked view (a team view someone else owns): a lock where rename and delete are.
        ++ """
.klar-savedviews__lock {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: var(--klar-control-sm);
  color: var(--klar-text-secondary);
}
.klar-savedviews__item--confirm {
  flex-wrap: wrap;
  gap: var(--klar-space-1h);
  padding: var(--klar-space-1h) var(--klar-space-1h) var(--klar-space-1h) var(--klar-space-2);
  background: var(--klar-danger-subtle);
}
.klar-savedviews__item--confirm:hover,
.klar-savedviews__item--confirm:focus-within { background: var(--klar-danger-subtle); }
.klar-savedviews__question {
  display: inline-flex;
  flex: 1 1 140px;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
  color: var(--klar-red-700);
}
.klar-savedviews__question .klar-icon { --klar-icon-size: 14px; flex: none; }
.klar-savedviews__confirm-actions {
  display: inline-flex;
  gap: var(--klar-space-1h);
  margin-left: auto;
}
.klar-savedviews__item--form { padding: var(--klar-space-1h); }
.klar-savedviews__item--form:hover,
.klar-savedviews__item--form:focus-within { background: var(--klar-gray-50); }
.klar-savedviews__form {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  width: 100%;
  min-width: 0;
}
.klar-savedviews__save { padding: var(--klar-space-1h) var(--klar-space-2) var(--klar-space-2); }
.klar-savedviews__form-actions {
  display: flex;
  justify-content: flex-end;
  gap: var(--klar-space-1h);
}
.klar-savedviews__separator {
  height: 1px;
  margin: var(--klar-space-1) calc(var(--klar-space-1) * -1);
  background: var(--klar-border);
}
.klar-savedviews__actions {
  display: flex;
  flex-direction: column;
}
.klar-savedviews__action {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  width: 100%;
  height: 30px;
  padding: 0 var(--klar-space-2);
  background: transparent;
  border: 0;
  border-radius: var(--klar-radius);
  color: var(--klar-text);
  font: inherit;
  text-align: left;
}
@media (hover: hover) {
  .klar-savedviews__action:hover { background: var(--klar-gray-100); }
}
.klar-savedviews__action:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-savedviews__action-icon {
  display: flex;
  flex: none;
  width: 16px;
  color: var(--klar-text-secondary);
}
.klar-savedviews__action-label { flex: 0 1 auto; }
.klar-savedviews__action-hint {
  flex: 0 1 auto;
  margin-left: auto;
  padding-left: var(--klar-space-3);
  color: var(--klar-text-muted);
  font-size: var(--klar-text-sm);
}
"""
