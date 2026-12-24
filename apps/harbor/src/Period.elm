module Period exposing (changed, settle)

{-| A `DateRangePicker` as a filter of a page: when the page asks again, and how the picker follows
the address. Both leave a period alone while a person is typing it, because answers keep coming in
between (the live updates, a block of a long list).
-}

import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker


{-| The new period when the page is to ask with it; `Just Nothing` is a period that was cleared.
Half a period, or one chosen in an open calendar, waits.
-}
changed : DateRangePicker.State -> DateRangePicker.State -> Maybe (Maybe ( Date.Date, Date.Date ))
changed before after =
    if DateRangePicker.value before == DateRangePicker.value after && not (unfinished before) || unfinished after then
        Nothing

    else
        Just (DateRangePicker.value after)


{-| The picker with the period of the address or the answer.
-}
settle : Maybe ( Date.Date, Date.Date ) -> DateRangePicker.State -> DateRangePicker.State
settle period state =
    if DateRangePicker.isOpen state || unfinished state then
        state

    else
        DateRangePicker.setValue period state


unfinished : DateRangePicker.State -> Bool
unfinished state =
    let
        text =
            DateRangePicker.text state
    in
    (DateRangePicker.value state == Nothing)
        && (DateRangePicker.isOpen state
                || (text.from /= "" || text.to /= "")
                || (DateRangePicker.from state /= Nothing || DateRangePicker.to state /= Nothing)
           )
