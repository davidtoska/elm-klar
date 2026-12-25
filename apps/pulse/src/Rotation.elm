module Rotation exposing (Handoff, Layer, Problem(..), daily, firstDayFits, handoffs, periodDays, problemText)

{-| A layer's repeat rule as the server understands it: every so many days, or every so many weeks on one weekday, with
no end of its own (a layer has its own last day). The rest of what `Klar.RecurrencePicker` offers is refused here, next
to the picker, before Save.
-}

import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale exposing (Locale)
import Klar.Recurrence as Recurrence exposing (Rule)


type Problem
    = NotDailyOrWeekly
    | SeveralWeekdays
    | HasEnd
    | TooLong


{-| What a new layer starts with: a new person every day, which any first day fits.
-}
daily : Maybe Rule
daily =
    Recurrence.rule Recurrence.daily [] |> Result.toMaybe


{-| The days between two handoffs, or why the rule is no rotation.
-}
periodDays : Rule -> Result Problem Int
periodDays rule =
    let
        parts =
            Recurrence.toRRule rule |> String.split ";" |> List.map (String.split "=")

        part name =
            List.filterMap
                (\p ->
                    case p of
                        [ key, value ] ->
                            if key == name then
                                Just value

                            else
                                Nothing

                        _ ->
                            Nothing
                )
                parts
                |> List.head

        interval =
            part "INTERVAL" |> Maybe.andThen String.toInt |> Maybe.withDefault 1

        within days =
            if interval > 52 then
                Err TooLong

            else
                Ok (days * interval)
    in
    if not (Recurrence.isEndless rule) || not (List.isEmpty (Recurrence.exceptions rule)) then
        Err HasEnd

    else
        case ( part "FREQ", part "BYDAY" ) of
            ( Just "DAILY", _ ) ->
                within 1

            ( Just "WEEKLY", Just day ) ->
                if String.contains "," day then
                    Err SeveralWeekdays

                else
                    within 7

            _ ->
                Err NotDailyOrWeekly


problemText : Locale -> Problem -> String
problemText l problem =
    case problem of
        NotDailyOrWeekly ->
            Locale.pick l { en = "A rotation is daily or weekly. Choose Daily or Weekly.", nb = "En rotasjon er daglig eller ukentlig. Velg Daglig eller Ukentlig." }

        SeveralWeekdays ->
            Locale.pick l { en = "Choose one weekday: the day the shift changes.", nb = "Velg én ukedag: dagen vakten skifter." }

        HasEnd ->
            Locale.pick l { en = "Leave the repeat without an end; use \"Last day\" to end the layer.", nb = "La gjentakelsen være uten slutt; bruk \"Siste dag\" for å avslutte laget." }

        TooLong ->
            Locale.pick l { en = "Change the shift at least every 52 days or weeks.", nb = "Skift vakt minst hver 52. dag eller uke." }


{-| The first day must be a day the rule gives, or the rotation would start in the middle of a shift.
-}
firstDayFits : Rule -> Date -> Bool
firstDayFits rule first =
    Recurrence.isOccurrence { start = first, date = first } rule


type alias Layer =
    { name : String, startsOn : Date, endsOn : Maybe Date, rule : Rule, members : List Int }


type alias Handoff =
    { date : Date, member : Int }


{-| The handoffs of a layer from one day to another, both included, each with the person who takes over: handoff
number k goes to member k modulo the number of members, as on the server.
-}
handoffs : { from : Date, to : Date } -> Layer -> List Handoff
handoffs range layer =
    case ( periodDays layer.rule, firstDayFits layer.rule layer.startsOn ) of
        ( Ok period, True ) ->
            Recurrence.between { start = layer.startsOn, from = range.from, to = range.to } layer.rule
                |> .dates
                |> List.filter (\d -> Maybe.map (\end -> Date.compare d end /= GT) layer.endsOn |> Maybe.withDefault True)
                |> List.filterMap
                    (\d ->
                        List.drop (modBy (max 1 (List.length layer.members)) (Date.diffDays layer.startsOn d // period)) layer.members
                            |> List.head
                            |> Maybe.map (Handoff d)
                    )

        _ ->
            []
