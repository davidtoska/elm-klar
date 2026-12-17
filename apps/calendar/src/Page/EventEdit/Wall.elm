module Page.EventEdit.Wall exposing (FieldId(..), dateOf, endOf, fieldIds, orHour, orTime, queryPairs, repeatFor, startOf, timeOf, timedText, wallOf, windowOf, withRule)

{-| The editor's times as text: a stored event gives a wall clock (`2027-03-10T10:00`) in its
zone, or inclusive dates when it is all-day; the form keeps a date and a time apart.
-}

import Api.EventEdit exposing (Body, Editor)
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.TimePicker as TimePicker
import Url


{-| The rule picker for a stored event, from its first day; empty for a single event.
-}
repeatFor : Editor -> RecurrencePicker.State
repeatFor stored =
    let
        start =
            dateOf (startOf stored) |> Maybe.withDefault (Date.fromEpochDay 0)
    in
    RecurrencePicker.init "event-repeat" start
        |> RecurrencePicker.setValue
            (Recurrence.fromRRule { start = start } stored.rrule
                |> Result.toMaybe
                |> Maybe.andThen
                    (\r ->
                        if stored.rrule == "" then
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


type FieldId
    = TitleField
    | StartField
    | EndField
    | ZoneField
    | LocationField
    | DescriptionField


fieldIds : Ids.Ids FieldId
fieldIds =
    Ids.list fieldKey [ TitleField, StartField, EndField, ZoneField, LocationField, DescriptionField ]


fieldKey : FieldId -> String
fieldKey id =
    case id of
        TitleField ->
            "title"

        StartField ->
            "start"

        EndField ->
            "end"

        ZoneField ->
            "zone"

        LocationField ->
            "location"

        DescriptionField ->
            "description"


{-| The rule to save: the picker's, or the stored one the picker cannot read (kept as it was).
-}
withRule : RecurrencePicker.State -> Maybe Editor -> Body -> Body
withRule picker base body =
    case RecurrencePicker.value picker of
        Just rule ->
            { body | rrule = Recurrence.toRRule rule }

        Nothing ->
            case base of
                Just stored ->
                    case Recurrence.fromRRule { start = RecurrencePicker.start picker } stored.rrule of
                        Ok _ ->
                            { body | rrule = "" }

                        Err _ ->
                            { body | rrule = stored.rrule }

                Nothing ->
                    { body | rrule = "" }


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
