module Api.EventDetail exposing
    ( Change
    , Detail
    , Guest
    , Local
    , Room
    , Tally
    , TrailEntry
    , decoder
    , get
    , url
    )

{-| `GET api/events/<calendar>/<event>[?at=<start>]`: one occurrence of an event with its
guests, their replies and the time at their own place, the rooms, the tally and the trail.
The server has masked what the viewer may not read: a private event arrives as its time and
`Private`, with no guests and no text.
-}

import Api exposing (Failure)
import Api.Occurrences as Occurrences exposing (Occurrence)
import Json.Decode as Decode exposing (Decoder)
import Url.Builder as Builder


{-| A time of day at another place: the zone, the two times (`10:00`) and how many days that
date is from the date where the event is.
-}
type alias Local =
    { zone : String
    , start : String
    , end : String
    , dayShift : Int
    }


type alias Guest =
    { email : String
    , name : String
    , title : String
    , response : String
    , comment : String
    , organizer : Bool
    , optional : Bool
    , external : Bool
    , local : Maybe Local
    }


type alias Room =
    { id : String
    , name : String
    , capacity : Int
    , response : String
    , comment : String
    }


type alias Tally =
    { accepted : Int
    , tentative : Int
    , declined : Int
    , needsAction : Int
    }


type alias Change =
    { field : String
    , before : String
    , after : String
    }


type alias TrailEntry =
    { id : Int
    , atMs : Int
    , actor : String
    , action : String
    , summary : String
    , changes : List Change
    , room : String
    , reason : String
    }


{-| The rule of the series a changed date belongs to; the changed date has none of its own.
-}
type alias Series =
    { recurrence : List String, start : String }


type alias Detail =
    { occurrence : Occurrence
    , calendarName : String
    , description : String
    , recurrence : List String
    , seriesStart : String
    , series : Maybe Series
    , visibility : String
    , version : Int
    , when : Maybe Local
    , tally : Tally
    , guests : List Guest
    , rooms : List Room
    , trail : List TrailEntry
    , wallStart : String
    , wallEnd : String
    , canReply : Bool
    , comment : String
    }


optional : String -> a -> Decoder a -> Decoder a
optional name fallback inner =
    Decode.oneOf [ Decode.field name inner, Decode.succeed fallback ]


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


localDecoder : Decoder Local
localDecoder =
    Decode.map4 Local
        (Decode.field "zone" Decode.string)
        (Decode.field "start" Decode.string)
        (Decode.field "end" Decode.string)
        (Decode.field "dayShift" Decode.int)


guestDecoder : Decoder Guest
guestDecoder =
    Decode.succeed Guest
        |> andMap (Decode.field "email" Decode.string)
        |> andMap (optional "name" "" Decode.string)
        |> andMap (optional "title" "" Decode.string)
        |> andMap (Decode.field "response" Decode.string)
        |> andMap (optional "comment" "" Decode.string)
        |> andMap (optional "organizer" False Decode.bool)
        |> andMap (optional "optional" False Decode.bool)
        |> andMap (optional "external" False Decode.bool)
        |> andMap (Decode.maybe (Decode.field "local" localDecoder))


roomDecoder : Decoder Room
roomDecoder =
    Decode.map5 Room
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (optional "capacity" 0 Decode.int)
        (Decode.field "response" Decode.string)
        (optional "comment" "" Decode.string)


tallyDecoder : Decoder Tally
tallyDecoder =
    Decode.map4 Tally
        (optional "accepted" 0 Decode.int)
        (optional "tentative" 0 Decode.int)
        (optional "declined" 0 Decode.int)
        (optional "needsAction" 0 Decode.int)


changeDecoder : Decoder Change
changeDecoder =
    Decode.map3 Change
        (Decode.field "field" Decode.string)
        (optional "before" "" Decode.string)
        (optional "after" "" Decode.string)


trailDecoder : Decoder TrailEntry
trailDecoder =
    Decode.map8 TrailEntry
        (Decode.field "id" Decode.int)
        (Decode.field "atMs" Decode.int)
        (optional "actor" "" Decode.string)
        (Decode.field "action" Decode.string)
        (optional "summary" "" Decode.string)
        (optional "changes" [] (Decode.list changeDecoder))
        (optional "room" "" Decode.string)
        (optional "reason" "" Decode.string)


decoder : Decoder Detail
decoder =
    Decode.succeed Detail
        |> andMap (Decode.field "occurrence" Occurrences.occurrenceDecoder)
        |> andMap (Decode.at [ "occurrence", "calendar" ] Decode.string)
        |> andMap (optional "description" "" Decode.string)
        |> andMap (optional "recurrence" [] (Decode.list Decode.string))
        |> andMap (optional "seriesStart" "" Decode.string)
        |> andMap (Decode.maybe (Decode.field "series" (Decode.map2 Series (Decode.field "recurrence" (Decode.list Decode.string)) (Decode.field "start" Decode.string))))
        |> andMap (optional "visibility" "default" Decode.string)
        |> andMap (optional "version" 0 Decode.int)
        |> andMap (Decode.maybe (Decode.field "when" localDecoder))
        |> andMap (optional "tally" (Tally 0 0 0 0) tallyDecoder)
        |> andMap (optional "attendees" [] (Decode.list guestDecoder))
        |> andMap (optional "rooms" [] (Decode.list roomDecoder))
        |> andMap (optional "trail" [] (Decode.list trailDecoder))
        |> andMap (optional "wallStart" "" Decode.string)
        |> andMap (optional "wallEnd" "" Decode.string)
        |> andMap (optional "canReply" False Decode.bool)
        |> andMap (optional "comment" "" Decode.string)


{-| The relative address (the app is also mounted under a prefix): the names are
percent-encoded, `at` is the start of the occurrence in milliseconds.
-}
url : { calendarId : String, eventId : String, at : Maybe Int } -> String
url target =
    Builder.relative [ "api", "events", target.calendarId, target.eventId ]
        (case target.at of
            Just ms ->
                [ Builder.string "at" (String.fromInt ms) ]

            Nothing ->
                []
        )


get : { calendarId : String, eventId : String, at : Maybe Int } -> (Result Failure Detail -> msg) -> Cmd msg
get target =
    Api.call { method = "GET", path = url target, key = Nothing, body = Nothing } decoder
