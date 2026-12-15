module Klar.DateRangePicker.Helpers exposing (..)

{-| Small pure helpers of `Klar.DateRangePicker`. Not exposed.
-}

import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)


{-| The first day from `day` up to `last` that is not disabled. It stops on
`last` itself, so it ends even where a step of one day would not move the date.
-}
firstAllowed : (Date -> Bool) -> Date -> Date -> Maybe Date
firstAllowed isDisabled day last =
    if Util.after day last then
        Nothing

    else if isDisabled day then
        if day == last then
            Nothing

        else
            firstAllowed isDisabled (Date.addDays 1 day) last

    else
        Just day


{-| The last day from `day` down to `first` that is not disabled. `first` itself
is returned when every later day is disabled, so it must be a day that is
allowed.
-}
lastAllowed : (Date -> Bool) -> Date -> Date -> Date
lastAllowed isDisabled first day =
    if Util.after day first && isDisabled day then
        lastAllowed isDisabled first (Date.addDays -1 day)

    else
        day


boolString : Bool -> String
boolString given =
    if given then
        "true"

    else
        "false"
