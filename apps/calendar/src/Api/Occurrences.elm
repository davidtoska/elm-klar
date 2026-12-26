module Api.Occurrences exposing
    ( Answer
    , Mask(..)
    , Occurrence
    , Stale
    , days
    , daysDecoder
    , daysUrl
    , decoder
    , key
    , keyInRoom
    , occurrenceDecoder
    , parseKey
    , range
    , rangeFor
    , rangeUrl
    )

{-| `GET api/occurrences` and `GET api/occurrences/days`: the read model of the
calendar. Times are Unix milliseconds; an all-day occurrence carries its dates
(`to` inclusive). The server has already masked what the viewer may not read:
`masked` says so, and the title is then "Private" or "Busy" in the viewer's
language. Not used by the page yet (N8a switches the grid to it).
-}

import Api exposing (Failure)
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


{-| How much of the event the server let through.
-}
type Mask
    = Unmasked
    | PrivateMask
    | BusyMask


type alias Occurrence =
    { calendarId : String
    , eventId : String
    , startMs : Int
    , endMs : Int
    , allDay : Bool
    , from : Maybe Date
    , to : Maybe Date
    , zone : String
    , role : String
    , invited : Bool
    , response : String
    , masked : Mask
    , title : String
    , location : String
    , organizer : String
    , organizerName : String
    , attendeeCount : Int
    , status : String
    , tentative : Bool
    , transparent : Bool
    , eventType : String
    , recurring : Bool
    , moved : Bool
    , hasRoom : Bool
    , seriesId : String
    , originalStartMs : Maybe Int
    , unsupported : Bool
    , rule : String
    , holiday : String
    , color : String
    }


{-| A Google calendar whose last synchronisations failed.
-}
type alias Stale =
    { calendarId : String
    , summary : String
    , lastSyncMs : Int
    , failure : String
    }


type alias Answer =
    { items : List Occurrence
    , truncated : Bool
    , stale : List Stale
    }


maskDecoder : Decoder Mask
maskDecoder =
    Decode.string
        |> Decode.andThen
            (\text ->
                case text of
                    "none" ->
                        Decode.succeed Unmasked

                    "private" ->
                        Decode.succeed PrivateMask

                    "busy" ->
                        Decode.succeed BusyMask

                    other ->
                        Decode.fail ("unknown mask " ++ other)
            )


dateField : String -> Decoder (Maybe Date)
dateField name =
    Decode.oneOf
        [ Decode.field name (Decode.string |> Decode.map Date.fromIso)
        , Decode.succeed Nothing
        ]


optional : String -> a -> Decoder a -> Decoder a
optional name fallback inner =
    Decode.oneOf [ Decode.field name inner, Decode.succeed fallback ]


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


occurrenceDecoder : Decoder Occurrence
occurrenceDecoder =
    Decode.succeed Occurrence
        |> andMap (Decode.field "calendarId" Decode.string)
        |> andMap (Decode.field "eventId" Decode.string)
        |> andMap (Decode.field "startMs" Decode.int)
        |> andMap (Decode.field "endMs" Decode.int)
        |> andMap (Decode.field "allDay" Decode.bool)
        |> andMap (dateField "from")
        |> andMap (dateField "to")
        |> andMap (Decode.field "zone" Decode.string)
        |> andMap (Decode.field "role" Decode.string)
        |> andMap (Decode.field "invited" Decode.bool)
        |> andMap (optional "response" "" Decode.string)
        |> andMap (Decode.field "masked" maskDecoder)
        |> andMap (Decode.field "title" Decode.string)
        |> andMap (optional "location" "" Decode.string)
        |> andMap (optional "organizer" "" Decode.string)
        |> andMap (optional "organizerName" "" Decode.string)
        |> andMap (optional "attendeeCount" 0 Decode.int)
        |> andMap (optional "status" "confirmed" Decode.string)
        |> andMap (optional "tentative" False Decode.bool)
        |> andMap (optional "transparent" False Decode.bool)
        |> andMap (optional "eventType" "default" Decode.string)
        |> andMap (optional "recurring" False Decode.bool)
        |> andMap (optional "moved" False Decode.bool)
        |> andMap (optional "hasRoom" False Decode.bool)
        |> andMap (optional "seriesId" "" Decode.string)
        |> andMap (optional "originalStartMs" Nothing (Decode.map Just Decode.int))
        |> andMap (optional "unsupported" False Decode.bool)
        |> andMap (optional "rule" "" Decode.string)
        |> andMap (optional "holiday" "" Decode.string)
        |> andMap (optional "colorId" "" Decode.string)


staleDecoder : Decoder Stale
staleDecoder =
    Decode.map4 Stale
        (Decode.field "calendarId" Decode.string)
        (Decode.field "summary" Decode.string)
        (Decode.field "lastSyncMs" Decode.int)
        (Decode.field "failure" Decode.string)


decoder : Decoder Answer
decoder =
    Decode.map3 Answer
        (Decode.field "items" (Decode.list occurrenceDecoder))
        (Decode.field "truncated" Decode.bool)
        (Decode.field "stale" (Decode.list staleDecoder))


daysDecoder : Decoder (Dict String Int)
daysDecoder =
    Decode.field "days" (Decode.dict Decode.int)



-- REQUESTS


query : { from : Date, to : Date, zone : String, calendars : List String, holidays : Bool } -> List Builder.QueryParameter
query r =
    [ Builder.string "from" (Date.toIso r.from)
    , Builder.string "to" (Date.toIso r.to)
    , Builder.string "zone" r.zone
    ]
        ++ (if List.isEmpty r.calendars then
                []

            else
                [ Builder.string "calendars" (String.join "," r.calendars) ]
           )
        ++ (if r.holidays then
                [ Builder.string "holidays" "1" ]

            else
                []
           )


{-| The relative address of a range question (at most 62 days, plan section 3).
-}
rangeUrl : { from : Date, to : Date, zone : String, calendars : List String, holidays : Bool } -> String
rangeUrl r =
    Builder.relative [ "api", "occurrences" ] (query r)


daysUrl : { from : Date, to : Date, zone : String, calendars : List String } -> String
daysUrl r =
    Builder.relative [ "api", "occurrences", "days" ]
        (query { from = r.from, to = r.to, zone = r.zone, calendars = r.calendars, holidays = False })


range : { from : Date, to : Date, zone : String, calendars : List String, holidays : Bool } -> (Result Failure Answer -> msg) -> Cmd msg
range r =
    Api.call { method = "GET", path = rangeUrl r, key = Nothing, body = Nothing } decoder


{-| The day of a person the caller is a delegate of: their own calendar and what they are invited to.
-}
rangeFor : String -> { from : Date, to : Date, zone : String } -> (Result Failure Answer -> msg) -> Cmd msg
rangeFor person r =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "occurrences" ] (Builder.string "for" person :: query { from = r.from, to = r.to, zone = r.zone, calendars = [], holidays = False })
        , key = Nothing
        , body = Nothing
        }
        decoder


days : { from : Date, to : Date, zone : String, calendars : List String } -> (Result Failure (Dict String Int) -> msg) -> Cmd msg
days r =
    Api.call { method = "GET", path = daysUrl r, key = Nothing, body = Nothing } daysDecoder



-- KEYS


{-| The identity of one occurrence in the grid: calendar, event and start. The
event id of the server never holds a slash; the calendar id may.
-}
key : Occurrence -> String
key o =
    o.calendarId ++ "/" ++ o.eventId ++ "/" ++ String.fromInt o.startMs


{-| The same occurrence drawn in the column of a room (the rooms board shows an
event once per room it holds).
-}
keyInRoom : String -> Occurrence -> String
keyInRoom room o =
    room ++ "~" ++ key o


{-| The parts of a key, with the room when there is one. Reads what `key` and
`keyInRoom` write; a room id holds no `~`.
-}
parseKey : String -> Maybe { room : Maybe String, calendarId : String, eventId : String, startMs : Int }
parseKey text =
    let
        ( room, rest ) =
            case String.split "~" text of
                [ r, tail ] ->
                    ( Just r, tail )

                _ ->
                    ( Nothing, text )
    in
    case List.reverse (String.split "/" rest) of
        start :: event :: calendar :: more ->
            case String.toInt start of
                Just ms ->
                    if String.isEmpty event || String.isEmpty calendar then
                        Nothing

                    else
                        Just
                            { room = room
                            , calendarId = String.join "/" (List.reverse (calendar :: more))
                            , eventId = event
                            , startMs = ms
                            }

                Nothing ->
                    Nothing

        _ ->
            Nothing
