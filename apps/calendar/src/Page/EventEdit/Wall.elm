module Page.EventEdit.Wall exposing (dateOf, endOf, orHour, orTime, startOf, timeOf, timedText, wallOf)

{-| The editor's times as text: a stored event gives a wall clock (`2027-03-10T10:00`) in its
zone, or inclusive dates when it is all-day; the form keeps a date and a time apart.
-}

import Api.EventEdit exposing (Editor)
import Klar.Date as Date exposing (Date)
import Klar.TimePicker as TimePicker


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
