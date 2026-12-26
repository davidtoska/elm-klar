module Event.Carried exposing (query)

{-| "More options": everything the quick dialog holds, as the query of `#/event/new`. The editor reads it
back in `Page.EventEdit.Fields.prefill` (and the rule in `Page.EventEdit.enter`); a field that is added to
the dialog has to be added in both.
-}

import Editor exposing (Editor)
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.MultiSelect as MultiSelect
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Select as Select
import Klar.TimePicker as TimePicker
import Url


query : Editor -> String
query editor =
    let
        wall dt =
            Date.toIso dt.date ++ "T" ++ TimePicker.toString dt.time

        times =
            if editor.allDay then
                [ ( "allDay", Just "yes" )
                , ( "start", DatePicker.value editor.startDay |> Maybe.map Date.toIso )
                , ( "end", DatePicker.value editor.endDay |> Maybe.map Date.toIso )
                ]

            else
                [ ( "start", DateTimePicker.value editor.start |> Maybe.map wall )
                , ( "end", DateTimePicker.value editor.end |> Maybe.map wall )
                ]
    in
    (( "title", Just editor.summary ) :: times)
        ++ [ ( "rrule", RecurrencePicker.value editor.repeat |> Maybe.map Recurrence.toRRule )
           , ( "calendar", Select.value editor.calendar )
           , ( "color", Select.value editor.color )
           ]
        ++ List.map (\guest -> ( "guest", Just guest )) (MultiSelect.values editor.guests)
        ++ [ ( "location", Just editor.location ), ( "description", Just editor.description ) ]
        |> List.filterMap
            (\( key, value ) ->
                case Maybe.withDefault "" value of
                    "" ->
                        Nothing

                    text ->
                        Just (key ++ "=" ++ Url.percentEncode text)
            )
        |> String.join "&"
