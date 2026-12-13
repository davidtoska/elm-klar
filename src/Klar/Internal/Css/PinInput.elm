module Klar.Internal.Css.PinInput exposing (css)

{-| The one-time code and PIN field (`Klar.PinInput`): a row of square boxes, one
character each, with the border and focus ring of the text inputs.
-}


css : String
css =
    """
.klar-pin {
  --klar-pin-box: var(--klar-control-lg);
  display: flex;
  flex-wrap: wrap;
  gap: var(--klar-space-2);
  direction: ltr;
}
.klar-pin--sm { --klar-pin-box: var(--klar-control); gap: var(--klar-space-1h); }
.klar-pin--lg { --klar-pin-box: calc(var(--klar-control-lg) + var(--klar-space-3)); gap: var(--klar-space-3); }

.klar-pin__box {
  flex: none;
  box-sizing: border-box;
  inline-size: var(--klar-pin-box);
  block-size: var(--klar-pin-box);
  margin: 0;
  padding: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border-strong);
  border-radius: var(--klar-radius);
  color: var(--klar-text);
  font: inherit;
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-lg);
  font-weight: var(--klar-weight-medium);
  font-variant-numeric: tabular-nums;
  line-height: 1;
  text-align: center;
  transition: border-color var(--klar-dur-fast) var(--klar-ease), box-shadow var(--klar-dur-fast) var(--klar-ease);
}
.klar-pin--sm .klar-pin__box { font-size: var(--klar-text-md); }
.klar-pin--lg .klar-pin__box { font-size: var(--klar-text-xl); }

@media (hover: hover) {
  .klar-pin__box:hover { border-color: var(--klar-gray-400); }
}
.klar-pin__box--filled { border-color: var(--klar-gray-400); }
.klar-pin__box:focus,
.klar-pin__box:focus:hover {
  outline: 0;
  border-color: var(--klar-focus-color);
  box-shadow: var(--klar-focus-ring);
}

.klar-pin--invalid .klar-pin__box,
.klar-pin--invalid .klar-pin__box:hover { border-color: var(--klar-danger); }
.klar-pin--invalid .klar-pin__box:focus { border-color: var(--klar-danger); box-shadow: var(--klar-focus-ring-danger); }

.klar-pin--disabled .klar-pin__box,
.klar-pin--disabled .klar-pin__box:hover {
  background: var(--klar-gray-50);
  border-color: var(--klar-border-strong);
  color: var(--klar-text-disabled);
  cursor: not-allowed;
}
.klar-pin--readonly .klar-pin__box { background: var(--klar-gray-50); }

@media (prefers-reduced-motion: reduce) {
  .klar-pin__box { transition: none; }
}

@media (forced-colors: active) {
  .klar-pin__box { border-color: CanvasText; }
  .klar-pin__box:focus { outline: 2px solid Highlight; outline-offset: 1px; }
  .klar-pin--invalid .klar-pin__box { border-width: 2px; }
  .klar-pin--disabled .klar-pin__box { border-color: GrayText; color: GrayText; }
}
"""
