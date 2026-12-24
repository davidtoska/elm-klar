module Copy.SlaAdmin exposing (changedMeanwhile, duration, hours, matches, saved, weekday)

{-| Texts of the SLA administration: weekdays, opening hours and durations in words.
-}

import Api.Sla exposing (Period, Plan)
import Copy exposing (p)
import Copy.Customers
import Klar.Locale exposing (Locale)
import Klar.TimePicker as TimePicker


weekday : Locale -> Int -> String
weekday l day =
    case day of
        1 ->
            p l "Mandag" "Monday"

        2 ->
            p l "Tirsdag" "Tuesday"

        3 ->
            p l "Onsdag" "Wednesday"

        4 ->
            p l "Torsdag" "Thursday"

        5 ->
            p l "Fredag" "Friday"

        6 ->
            p l "Lørdag" "Saturday"

        _ ->
            p l "Søndag" "Sunday"


{-| Business minutes in words. Hours are the largest unit: a day of business time is as
long as the calendar says.
-}
duration : Locale -> Int -> String
duration l minutes =
    let
        whole =
            minutes // 60

        rest =
            modBy 60 minutes

        hourText =
            String.fromInt whole ++ p l " t" " h"
    in
    if whole == 0 then
        String.fromInt rest ++ " min"

    else if rest == 0 then
        hourText

    else
        hourText ++ " " ++ String.fromInt rest ++ " min"


{-| Which tickets a plan applies to. `queueName` is the name of its queue, when it has one.
-}
matches : Locale -> Maybe String -> Plan -> String
matches l queueName plan =
    let
        parts =
            List.filterMap identity
                [ if plan.matchPlan == "" then
                    Nothing

                  else
                    Just (p l "organisasjoner på " "organisations on " ++ Copy.Customers.planName l plan.matchPlan)
                , Maybe.map (\name -> p l "køen " "the queue " ++ name) queueName
                ]
    in
    if List.isEmpty parts then
        p l "Gjelder alle saker som ikke passer en avtale over" "Applies to every ticket that no plan above it matches"

    else
        p l "Gjelder " "Applies to " ++ String.join (p l " og " " and ") parts


{-| The week in one line: days with the same hours are joined, "Monday-Friday 08:00-17:00".
-}
hours : Locale -> List Period -> String
hours l periods =
    let
        clock minute =
            if minute == 1440 then
                "24:00"

            else
                TimePicker.toString (TimePicker.fromMinutes minute)

        ofDay day =
            List.filter (\h -> h.weekday == day) periods
                |> List.map (\h -> clock h.open ++ "–" ++ clock h.close)
                |> String.join ", "

        step day groups =
            case ( ofDay day, groups ) of
                ( "", _ ) ->
                    groups

                ( text, group :: rest ) ->
                    if group.text == text && group.to == day - 1 then
                        { group | to = day } :: rest

                    else
                        { from = day, to = day, text = text } :: groups

                ( text, [] ) ->
                    [ { from = day, to = day, text = text } ]

        -- "Monday–Friday", "Mandag–fredag": weekdays are lower case inside a Norwegian text.
        lower name =
            p l (String.toLower name) name

        say group =
            (if group.from == group.to then
                weekday l group.from

             else
                weekday l group.from ++ "–" ++ lower (weekday l group.to)
            )
                ++ " "
                ++ group.text
    in
    List.foldl step [] (List.range 1 7) |> List.reverse |> List.map say |> String.join ", "


saved : Locale -> String
saved l =
    p l
        "Lagret. Endringen gjelder saker som opprettes eller får ny prioritet fra nå. Bruk «Regn ut aktive saker på nytt» for resten."
        "Saved. The change applies to tickets created or re-prioritised from now on. Use \"Recalculate active tickets\" for the rest."


changedMeanwhile : Locale -> String
changedMeanwhile l =
    p l "Noen andre lagret mens du redigerte." "Someone else saved while you were editing."
