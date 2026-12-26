module Page.EventEdit.Wall exposing (dateOf, endOf, orHour, orTime, queryPairs, repeatFor, repeatOn, ruleOf, startOf, timeOf, timedText, wallOf, windowOf)

{-| The editor's times as text: a stored event gives a wall clock (`2027-03-10T10:00`) in its
zone, or inclusive dates when it is all-day; the form keeps a date and a time apart.
-}

import Api.EventEdit exposing (Editor)
import Klar.Date as Date exposing (Date)
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.TimePicker as TimePicker
import Url


{-| The rule picker for a stored event, from its first day; empty for a single event.
-}
repeatFor : Editor -> RecurrencePicker.State
repeatFor stored =
    repeatOn (dateOf (startOf stored)) stored.rrule


repeatOn : Maybe Date -> String -> RecurrencePicker.State
repeatOn first rrule =
    let
        start =
            Maybe.withDefault (Date.fromEpochDay 0) first
    in
    RecurrencePicker.init "event-repeat" start
        |> RecurrencePicker.setValue
            (Recurrence.fromRRule { start = start } rrule
                |> Result.toMaybe
                |> Maybe.andThen
                    (\r ->
                        if rrule == "" then
                            Nothing

                        else
                            Just r
                    )
            )


orHour : Int -> Maybe TimePicker.Time -> Maybe TimePicker.Time
orHour hour time =
    Just (Maybe.withDefault { hour = hour, minute = 0 } time)


{-| The first day or moment of a stored event: its date when all-day, its wall clock otherwise.
-}
startOf : Editor -> String
startOf e =
    if e.allDay then
        e.from

    else
        e.start


endOf : Editor -> String
endOf e =
    if e.allDay then
        e.to

    else
        e.end


dateOf : String -> Maybe Date
dateOf wall =
    Date.fromIso (String.left 10 wall)


timeOf : String -> Maybe TimePicker.Time
timeOf wall =
    case String.split ":" (String.dropLeft 11 wall) of
        [ h, m ] ->
            Maybe.map2 (\hour minute -> { hour = hour, minute = minute }) (String.toInt h) (String.toInt m)

        _ ->
            Nothing


wallOf : Date -> TimePicker.Time -> String
wallOf date time =
    Date.toIso date ++ "T" ++ TimePicker.toString time


timedText : Bool -> Date -> Maybe TimePicker.Time -> String
timedText allDay date time =
    if allDay then
        ""

    else
        Maybe.map (wallOf date) time |> Maybe.withDefault ""


{-| A merged date of an all-day event has no time: the hidden time stays.
-}
orTime : Maybe TimePicker.Time -> Maybe TimePicker.Time -> Maybe TimePicker.Time
orTime merged kept =
    case merged of
        Just _ ->
            merged

        Nothing ->
            kept


{-| The rule in the picker as the server writes it, or the stored one when the picker cannot read it (it is
kept as it was); empty for an event that does not repeat.
-}
ruleOf : RecurrencePicker.State -> Maybe Editor -> String
ruleOf picker base =
    case RecurrencePicker.value picker of
        Just rule ->
            Recurrence.toRRule rule

        Nothing ->
            case base of
                Just stored ->
                    case Recurrence.fromRRule { start = RecurrencePicker.start picker } stored.rrule of
                        Ok _ ->
                            ""

                        Err _ ->
                            stored.rrule

                Nothing ->
                    ""


queryPairs : String -> List ( String, String )
queryPairs query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ key, value ] ->
                        Url.percentDecode value |> Maybe.map (Tuple.pair key)

                    _ ->
                        Nothing
            )


{-| The wall clock of a form date and time, empty when an all-day event or a part is missing.
-}
windowOf : Bool -> Maybe Date -> Maybe TimePicker.Time -> String
windowOf allDay date time =
    if allDay then
        ""

    else
        Maybe.map2 wallOf date time |> Maybe.withDefault ""
