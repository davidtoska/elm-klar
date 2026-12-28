module Klar.RecurrencePicker.Internal exposing (Inner, State(..), withoutStartCheck)

{-| The state of `Klar.RecurrencePicker`, kept here so that `Klar.Form` can set
what the public API does not offer.

Not for application code.

-}

import Klar.Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.NumberInput as NumberInput
import Klar.Recurrence.Spec as Spec
import Klar.RecurrencePicker.Types exposing (By, EndKind, Frequency)


{-| Everything the field keeps; see `Klar.RecurrencePicker.State`.
-}
type State
    = State Inner


{-| `checksStart`: whether an end date before the start date is a problem
(`EndBeforeStart`). It is `True` from `init`; `Klar.Form` turns it off, since a
form does not know where the series starts and leaves that check to the
application.
-}
type alias Inner =
    { id : String
    , start : Date
    , checksStart : Bool
    , frequency : Frequency
    , interval : NumberInput.State
    , weekdays : List Int
    , weekdaysChosen : Bool
    , refusals : Int
    , by : By
    , missing : Spec.Missing
    , end : EndKind
    , count : NumberInput.State
    , endDate : DatePicker.State
    , endDateVisited : Bool
    , exceptions : List Date
    }


{-| The field without the check that the end date is not before the start date:
the start still gives the choices of the day and the next dates, and nothing else
changes.
-}
withoutStartCheck : State -> State
withoutStartCheck (State s) =
    State { s | checksStart = False }
