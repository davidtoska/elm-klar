module Klar.ShowMore.Measure exposing (Fit(..), Outcome, overflows, measured)

{-| The pure decisions of `Klar.ShowMore` about a measurement: whether the content is
taller than the cut, and what a new measurement does to the block. Unexposed, so the
tests can reach the decisions that only a `Cmd` from the page would otherwise trigger.

Invariant: the button is drawn unless the block is known to `Fits`. When a measurement
takes the button away while it has the focus, the focus moves to the content, so it
never falls to the body.

@docs Fit, Outcome, overflows, measured

-}


{-| What the last measurement said: nothing yet, the content fits in the cut, or it is
taller than the cut.
-}
type Fit
    = Unknown
    | Fits
    | Overflows


{-| The fit after a measurement, and whether the focus must move to the content
because the focused button goes away.
-}
type alias Outcome =
    { fit : Fit
    , focusContent : Bool
    }


{-| The content is taller than the cut when its scroll height is more than the height
of the probe (an empty element as high as the cut, never higher than the content). A
pixel either way is rounding, not overflow.
-}
overflows : { scrollHeight : Float, probeHeight : Float } -> Bool
overflows { scrollHeight, probeHeight } =
    scrollHeight > probeHeight + 1


{-| A measurement came back: `True` when the content overflows.
-}
measured : { fit : Fit, buttonFocused : Bool } -> Bool -> Outcome
measured before overflowing =
    let
        fit =
            if overflowing then
                Overflows

            else
                Fits
    in
    { fit = fit
    , focusContent = before.buttonFocused && before.fit /= Fits && fit == Fits
    }
