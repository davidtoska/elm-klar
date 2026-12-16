module Klar.Internal.Css.Kanban exposing (css)

{-| Ordered work stages with explicit accessible moving controls.
-}


css : String
css =
    """
.klar-kanban { min-inline-size: 0; color: var(--klar-text); font-size: var(--klar-text-sm); }
.klar-kanban__help { margin: 0 0 var(--klar-space-3); color: var(--klar-text-secondary); font-size: var(--klar-text-xs); line-height: var(--klar-leading); }
.klar-kanban__columns {
  display: flex;
  align-items: flex-start;
  gap: var(--klar-space-3);
  overflow-x: auto;
  padding-block-end: var(--klar-space-2);
  min-inline-size: 0;
}
.klar-kanban__columns:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: 2px; }
.klar-kanban__column { flex: 1 0 min(100%, 16rem); min-inline-size: 0; border: 1px solid var(--klar-border); border-radius: var(--klar-radius-lg); background: var(--klar-surface-subtle); }
.klar-kanban__column-head { display: flex; align-items: baseline; justify-content: space-between; gap: var(--klar-space-2); padding: var(--klar-space-3); border-block-end: 1px solid var(--klar-border); }
.klar-kanban__column-head > :first-child { flex: 1 1 auto; min-inline-size: 0; margin: 0; font-size: var(--klar-text-sm); font-weight: var(--klar-weight-bold); overflow-wrap: anywhere; }
.klar-kanban__toggle { display: inline-flex; flex: none; align-self: center; align-items: center; justify-content: center; min-inline-size: var(--klar-control-sm); min-block-size: var(--klar-control-sm); padding: 0; border: 0; border-radius: var(--klar-radius); background: transparent; color: var(--klar-text-secondary); cursor: pointer; }
.klar-kanban__toggle:disabled { color: var(--klar-text-disabled); cursor: default; }
.klar-kanban__column--collapsed { flex: none; inline-size: auto; }
.klar-kanban__strip-heading { margin: 0; font-size: var(--klar-text-sm); font-weight: var(--klar-weight-bold); }
.klar-kanban__strip { display: flex; flex-direction: column; align-items: center; gap: var(--klar-space-2); min-inline-size: var(--klar-control-lg); min-block-size: 12rem; padding: var(--klar-space-3) var(--klar-space-2); border: 0; border-radius: var(--klar-radius-lg); background: transparent; color: var(--klar-text); font: inherit; cursor: pointer; }
.klar-kanban__strip-title { writing-mode: vertical-rl; max-inline-size: 20rem; overflow: hidden; text-overflow: ellipsis; overflow-wrap: anywhere; }
:dir(rtl) .klar-kanban__strip > .klar-icon, :dir(rtl) .klar-kanban__toggle > .klar-icon { transform: scaleX(-1); }
.klar-kanban__strip > .klar-kanban__count { writing-mode: horizontal-tb; }
@media (hover: hover) {
  .klar-kanban__toggle:hover:not(:disabled), .klar-kanban__strip:hover { background: var(--klar-surface-hover); color: var(--klar-text); }
}
.klar-kanban__more { display: flex; align-items: center; flex-wrap: wrap; gap: var(--klar-space-2); padding: 0 var(--klar-space-2) var(--klar-space-2); }
.klar-kanban__hidden { color: var(--klar-text-secondary); font-size: var(--klar-text-xs); font-variant-numeric: tabular-nums; }
.klar-kanban__count { flex: none; font-family: var(--klar-font-mono); color: var(--klar-text-secondary); font-variant-numeric: tabular-nums; }
.klar-kanban__count--full { color: var(--klar-amber-700); font-weight: var(--klar-weight-bold); }
.klar-kanban__count--over { color: var(--klar-red-700); }
.klar-kanban__limit { margin: 0; padding: var(--klar-space-2) var(--klar-space-3); background: var(--klar-amber-50); color: var(--klar-amber-700); font-size: var(--klar-text-xs); }
.klar-kanban__cards { display: flex; flex-direction: column; gap: var(--klar-space-2); list-style: none; margin: 0; padding: var(--klar-space-2); }
.klar-kanban__card { min-inline-size: 0; padding: var(--klar-space-3); border: 1px solid var(--klar-border); border-radius: var(--klar-radius); background: var(--klar-surface); overflow-wrap: anywhere; }
.klar-kanban__card--moving { border-color: var(--klar-primary); background: var(--klar-primary-subtle); }
.klar-kanban__card-head { display: flex; align-items: center; gap: var(--klar-space-2); margin-block-end: var(--klar-space-2); }
.klar-kanban__handle { display: inline-flex; flex: none; align-items: center; justify-content: center; min-inline-size: var(--klar-control-sm); min-block-size: var(--klar-control-sm); border: 1px solid var(--klar-border); border-radius: var(--klar-radius); padding: var(--klar-space-1); background: var(--klar-surface); color: var(--klar-text-secondary); cursor: pointer; }
@media (hover: hover) {
  .klar-kanban__handle:hover { background: var(--klar-surface-hover); color: var(--klar-text); }
}
.klar-kanban__handle[aria-pressed="true"] { color: var(--klar-primary); border-color: var(--klar-primary); }
.klar-kanban__handle:disabled, .klar-kanban__handle[aria-disabled="true"] { color: var(--klar-text-disabled); cursor: default; }
@media (hover: hover) {
  .klar-kanban__handle[aria-disabled="true"]:hover { background: var(--klar-surface); color: var(--klar-text-disabled); }
}
.klar-kanban__strip-retry { display: flex; justify-content: center; padding: 0 var(--klar-space-1) var(--klar-space-2); }"""
        -- In a column that lost the moving card's data: the start of this animation (it does
        -- nothing visible) is the message that ends the move. Its length is not a motion token,
        -- so reduced motion does not switch it off.
        ++ """
.klar-kanban__lost { position: absolute; width: 0; height: 0; pointer-events: none; animation: klar-kanban__lost 1ms; }
@keyframes klar-kanban__lost { from { opacity: 0.99; } to { opacity: 1; } }
.klar-kanban__title { min-inline-size: 0; padding: 0; border: 0; border-radius: var(--klar-radius-sm); background: transparent; color: var(--klar-text-link); font: inherit; font-weight: var(--klar-weight-bold); text-align: start; cursor: pointer; overflow-wrap: anywhere; }
@media (hover: hover) {
  .klar-kanban__title:hover { text-decoration: underline; }
}
.klar-kanban__card-title { min-inline-size: 0; overflow-wrap: anywhere; }"""
        -- The save of a card (Kanban.saves): a clock, a check mark or a warning mark beside the
        -- title with a hidden word, never a colour alone; a card not saved gets a line saying why.
        ++ """
.klar-kanban__save-mark { display: inline-flex; flex: none; margin-inline-start: auto; }
.klar-kanban__save-mark--saving { color: var(--klar-text-muted); }
.klar-kanban__save-mark--saved { color: var(--klar-success); }
.klar-kanban__save-mark--not-saved { color: var(--klar-danger); }
.klar-kanban__card--not-saved { border-color: var(--klar-danger-border); }"""
        -- A card whose save is on its way (aria-busy): its place is not settled yet.
        ++ """
.klar-kanban__card--saving { border-style: dashed; background: var(--klar-surface-subtle); }"""
        -- The moving card over a place the application's rule refuses (Kanban.validateMove).
        ++ """
.klar-kanban__card--refused { border-color: var(--klar-danger-border); background: var(--klar-danger-subtle); }
.klar-kanban__destination--refused { color: var(--klar-danger); }
.klar-kanban__move > .klar-kanban__refusal { display: flex; align-items: center; gap: var(--klar-space-2); color: var(--klar-danger); font-weight: var(--klar-weight-medium); overflow-wrap: anywhere; }
.klar-kanban__save-problem { display: flex; flex-direction: column; align-items: flex-start; gap: var(--klar-space-2); margin-block-start: var(--klar-space-2); padding: var(--klar-space-2); border-radius: var(--klar-radius); background: var(--klar-danger-subtle); }
.klar-kanban__save-problem > p { margin: 0; overflow-wrap: anywhere; }
.klar-kanban__save-status { color: var(--klar-text-secondary); font-size: var(--klar-text-xs); }
.klar-kanban__save-status:not(:empty) { margin-block-end: var(--klar-space-2); }
.klar-kanban__empty { padding: var(--klar-space-4); margin: 0; color: var(--klar-text-secondary); }
.klar-kanban__body { min-inline-size: 0; border-radius: 0 0 var(--klar-radius-lg) var(--klar-radius-lg); }
.klar-kanban__skeleton > .klar-kanban__card { border-color: var(--klar-border-subtle); }
.klar-kanban__failed { display: flex; flex-direction: column; align-items: flex-start; gap: var(--klar-space-2); padding: var(--klar-space-3); }
.klar-kanban__problem { display: flex; align-items: center; gap: var(--klar-space-2); margin: 0; color: var(--klar-danger); font-weight: var(--klar-weight-medium); overflow-wrap: anywhere; }
.klar-kanban__detail { margin: 0; color: var(--klar-text-secondary); font-size: var(--klar-text-xs); overflow-wrap: anywhere; }
.klar-kanban__state { margin-inline-start: var(--klar-space-1); font-family: var(--klar-font); font-size: var(--klar-text-xs); }
.klar-kanban__strip > .klar-kanban__count { display: flex; flex-direction: column; align-items: center; }
.klar-kanban__move { display: flex; align-items: end; flex-wrap: wrap; gap: var(--klar-space-3); padding: var(--klar-space-3); margin-block-end: var(--klar-space-3); border: 1px solid var(--klar-primary-border); border-radius: var(--klar-radius); background: var(--klar-primary-subtle); }
.klar-kanban__move > strong { flex: 1 0 100%; overflow-wrap: anywhere; }
.klar-kanban__move > p { flex: 1 0 100%; margin: 0; }
.klar-kanban__control { display: flex; flex-direction: column; gap: var(--klar-space-1); font-weight: var(--klar-weight-medium); max-inline-size: 100%; }
.klar-kanban__control select { min-block-size: var(--klar-control-sm); max-inline-size: 100%; padding: var(--klar-space-1) var(--klar-space-2); border: 1px solid var(--klar-border-strong); border-radius: var(--klar-radius); background: var(--klar-surface); color: var(--klar-text); font: inherit; }
.klar-kanban__control select:disabled { color: var(--klar-text-disabled); }
.klar-kanban__destination { align-self: center; color: var(--klar-text-secondary); font-variant-numeric: tabular-nums; }
.klar-kanban__warning { margin: 0 0 var(--klar-space-3); padding: var(--klar-space-3); border: 1px solid var(--klar-amber-200); border-radius: var(--klar-radius); color: var(--klar-amber-700); background: var(--klar-amber-50); }
@media (forced-colors: active) {
  .klar-kanban__strip, .klar-kanban__toggle { border: 1px solid ButtonText; }
  .klar-kanban__card--moving { outline: 2px solid Highlight; outline-offset: -2px; }
  .klar-kanban__card--refused { outline-style: dashed; }
}
"""
