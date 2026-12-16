module Klar.Internal.Css.Indicator exposing (css)

{-| The rules of `Klar.Indicator`, part of the stylesheet of the package. Edit the CSS
here; `Klar.Internal.Css` puts the parts together in order. It comes after the core
rules, because the count wears the badge classes and only adds its place on the corner.
-}


css : String
css =
    -- ==========================================================================
    -- Indicator: a count or a dot on a corner of another element.
    -- ==========================================================================
    """
.klar-indicator {
  position: relative;
  display: inline-flex;
  vertical-align: middle;
  max-width: 100%;
}"""
        -- The mark is centred on the corner. It comes after the element in the markup, so it
        -- is painted over it without a z-index; clicks go through it to the element.
        ++ """
.klar-indicator__mark {
  position: absolute;
  pointer-events: none;"""
        -- A ring in the surface colour keeps the mark apart from the element under it.
        ++ """
  box-shadow: 0 0 0 2px var(--klar-surface);
  -webkit-print-color-adjust: exact;
  print-color-adjust: exact;
}
.klar-indicator--top .klar-indicator__mark { top: 0; }
.klar-indicator--bottom .klar-indicator__mark { bottom: 0; }
.klar-indicator--end .klar-indicator__mark { inset-inline-end: 0; }
.klar-indicator--start .klar-indicator__mark { inset-inline-start: 0; }
.klar-indicator--top.klar-indicator--end .klar-indicator__mark { transform: translate(50%, -50%); }
.klar-indicator--top.klar-indicator--start .klar-indicator__mark { transform: translate(-50%, -50%); }
.klar-indicator--bottom.klar-indicator--end .klar-indicator__mark { transform: translate(50%, 50%); }
.klar-indicator--bottom.klar-indicator--start .klar-indicator__mark { transform: translate(-50%, 50%); }"""
        -- Right to left: the end corner is on the left, so the mark moves out the other way.
        ++ """
.klar-indicator--top.klar-indicator--end .klar-indicator__mark:dir(rtl) { transform: translate(-50%, -50%); }
.klar-indicator--top.klar-indicator--start .klar-indicator__mark:dir(rtl) { transform: translate(50%, -50%); }
.klar-indicator--bottom.klar-indicator--end .klar-indicator__mark:dir(rtl) { transform: translate(-50%, 50%); }
.klar-indicator--bottom.klar-indicator--start .klar-indicator__mark:dir(rtl) { transform: translate(50%, 50%); }"""
        -- A round element: the corner of its box is off the circle, so the mark moves in to
        -- the point of the circle at 45 degrees (1 - 1/sqrt(2) of the radius from the box).
        ++ """
.klar-indicator--round.klar-indicator--top .klar-indicator__mark { top: 14.6%; }
.klar-indicator--round.klar-indicator--bottom .klar-indicator__mark { bottom: 14.6%; }
.klar-indicator--round.klar-indicator--end .klar-indicator__mark { inset-inline-end: 14.6%; }
.klar-indicator--round.klar-indicator--start .klar-indicator__mark { inset-inline-start: 14.6%; }"""
        -- The count is a small solid badge (.klar-badge--count.klar-badge--sm) on the corner.
        ++ """
.klar-indicator .klar-indicator__count {
  --_ring: var(--_solid);
  max-width: none;
}"""
        -- The dot: the -600 steps keep 3 : 1 against the page, as the status dots do.
        ++ """
.klar-indicator__dot {
  --_c: var(--klar-gray-600);
  --_ring: var(--_c);
  width: 10px;
  height: 10px;
  border-radius: var(--klar-radius-full);
  background: var(--_c);
}
.klar-indicator__dot--primary, .klar-indicator__dot--info { --_c: var(--klar-blue-600); }
.klar-indicator__dot--success { --_c: var(--klar-green-600); }
.klar-indicator__dot--warning { --_c: var(--klar-amber-600); }
.klar-indicator__dot--danger { --_c: var(--klar-red-600); }"""
        -- Pulse: a ring in the colour of the mark (--_ring: the dot's --_c, the badge's --_solid,
        -- set on the mark itself so nothing is inherited from an ancestor) grows
        -- out of it and fades, as a second shadow outside the surface ring.
        ++ """
.klar-indicator--pulse .klar-indicator__mark {
  animation: klar-indicator-pulse 1.8s ease-out infinite;
}
@keyframes klar-indicator-pulse {
  from { box-shadow: 0 0 0 2px var(--klar-surface), 0 0 0 2px var(--_ring); }
  to { box-shadow: 0 0 0 2px var(--klar-surface), 0 0 0 9px transparent; }
}"""
        -- High contrast paints backgrounds with Canvas: the mark keeps its own colours.
        ++ """
@media (forced-colors: active) {
  .klar-indicator__mark { forced-color-adjust: none; }
}
"""
