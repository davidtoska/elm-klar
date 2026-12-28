module Klar.RecurrencePicker.Types exposing (Anchor(..), By(..), EndKind(..), Frequency(..))

{-| The small choice types of `Klar.RecurrencePicker`, shared by the field and by its
words.

Not for application code.

-}

import Klar.Recurrence.Spec as Spec


{-| How often the rule repeats.
-}
type Frequency
    = Once
    | Daily
    | Weekly
    | Monthly
    | Yearly


{-| How the rule ends.
-}
type EndKind
    = EndNever
    | EndAfter
    | EndOn


{-| How a monthly or yearly rule finds its day. The first three follow the start
date; `Own` is a day that a rule loaded with `setValue` has, which the start does
not give.
-}
type By
    = ByDay
    | ByNth
    | ByLast
    | ByLastDay
    | Own Anchor


{-| One way to name the day of a monthly or yearly rule.
-}
type Anchor
    = AnchorDay Int Int
    | AnchorNth Spec.Ordinal Int Int
    | AnchorLastDay Int
