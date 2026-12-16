module Klar.Internal.Css.ShowMore exposing (css)

{-| The rules of `Klar.ShowMore`, part of the stylesheet of the package. Edit the CSS
here; `Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Show more: long content cut to a few lines, with a button for the rest.
    -- ==========================================================================
    """
.klar-show-more {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: var(--klar-space-1);
  min-width: 0;
}"""
        -- The content box. --klar-show-more-max is the cut: a pixel height set on the element,
        -- or else a number of lines (--klar-show-more-lines, set on the element) times 1lh, the
        -- line height of this box. A browser without lh counts lines of the leading token.
        ++ """
.klar-show-more__content {
  --klar-show-more-max: calc(var(--klar-show-more-lines, 4) * 1lh);
  position: relative;
  align-self: stretch;
  min-width: 0;
}
@supports not (height: 1lh) {
  .klar-show-more__content {
    --klar-show-more-max: calc(var(--klar-show-more-lines, 4) * var(--klar-leading) * 1em);
  }
}"""
        -- Closed and taller than the cut: cut it and fade the last part out. A mask fades to
        -- whatever is behind the block (a page, a card, a selected row), so no background colour
        -- has to be guessed. The box is a scroll container with no scroll bar: only the focus and
        -- find-in-page scroll it, and the component opens the block when they do. The fade
        -- takes at most the lower half, so a cut of one or two lines stays readable.
        ++ """
.klar-show-more--clipped .klar-show-more__content {
  max-height: var(--klar-show-more-max);
  overflow: hidden;
  -webkit-mask-image: linear-gradient(to bottom, #000 max(50%, calc(100% - var(--klar-space-8))), transparent);
  mask-image: linear-gradient(to bottom, #000 max(50%, calc(100% - var(--klar-space-8))), transparent);
}"""
        -- The probe: an empty box exactly as high as the cut, but never higher than the content,
        -- so that it never makes the page longer. The content is taller than the cut when its
        -- scroll height is more than the height of the probe.
        ++ """
.klar-show-more__probe {
  position: absolute;
  top: 0;
  inset-inline-start: 0;
  width: 0;
  height: var(--klar-show-more-max);
  max-height: 100%;
  visibility: hidden;
  pointer-events: none;"""
        -- Does nothing visible: its start, each time the probe is put in the page or a hidden
        -- ancestor is shown, tells the component to measure. Not a motion, so it also runs
        -- under reduced motion.
        ++ """
  animation: klar-show-more-inserted 1ms;
}
@keyframes klar-show-more-inserted {
  from { opacity: 0.99; }
  to { opacity: 1; }
}"""
        -- High contrast shows every pixel at full strength: no fade, just the cut.
        ++ """
@media (forced-colors: active) {
  .klar-show-more--clipped .klar-show-more__content {
    -webkit-mask-image: none;
    mask-image: none;
  }
}
@media print {
  .klar-show-more--clipped .klar-show-more__content {
    max-height: none;
    -webkit-mask-image: none;
    mask-image: none;
  }
  .klar-show-more__footer { display: none; }
}
"""
