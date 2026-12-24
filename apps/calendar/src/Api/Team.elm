module Api.Team exposing (Block, Day, Person, Query, day)

{-| The day of a team (E4): `GET api/team-day`, eight people at a time. Without names the server
answers for the reader and their own team.
-}

import Api exposing (Failure)
import Api.Occurrences as Served
import Api.Schedule as Schedule
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


type alias Query =
    { date : Date
    , zone : String
    , people : List String
    , page : Int
    }


{-| `own` when nobody was named, and `team` is the reader's own team ("" without one).
-}
type alias Day =
    { team : String
    , own : Bool
    , people : List Person
    , total : Int
    , page : Int
    , pageSize : Int
    }


type alias Person =
    { id : String
    , name : String
    , me : Bool
    , hasCalendar : Bool
    , holiday : Bool
    , working : List { startMs : Int, endMs : Int }
    , blocks : List Block
    }


{-| Hours that are taken, with the meeting when the reader may read it.
-}
type alias Block =
    { startMs : Int
    , endMs : Int
    , allDay : Bool
    , kind : Schedule.Status
    , occurrence : Maybe Served.Occurrence
    }


day : Query -> (Result Failure Day -> msg) -> Cmd msg
day query =
    Api.call
        { method = "GET"
        , path =
            Builder.relative [ "api", "team-day" ]
                [ Builder.string "date" (Date.toIso query.date)
                , Builder.string "zone" query.zone
                , Builder.string "people" (String.join "," query.people)
                , Builder.int "page" query.page
                ]
        , key = Nothing
        , body = Nothing
        }
        (Decode.map6 Day
            (Decode.field "team" Decode.string)
            (Decode.field "own" Decode.bool)
            (Decode.field "items" (Decode.list personDecoder))
            (Decode.field "total" Decode.int)
            (Decode.field "page" Decode.int)
            (Decode.field "pageSize" Decode.int)
        )


personDecoder : Decoder Person
personDecoder =
    Decode.map7 Person
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "me" Decode.bool)
        (Decode.field "hasCalendar" Decode.bool)
        (Decode.field "holiday" Decode.bool)
        (Decode.field "working"
            (Decode.list
                (Decode.map2 (\from to -> { startMs = from, endMs = to })
                    (Decode.field "startMs" Decode.int)
                    (Decode.field "endMs" Decode.int)
                )
            )
        )
        (Decode.field "busy" (Decode.list blockDecoder))


blockDecoder : Decoder Block
blockDecoder =
    Decode.map5 Block
        (Decode.field "startMs" Decode.int)
        (Decode.field "endMs" Decode.int)
        (Decode.field "allDay" Decode.bool)
        (Decode.field "kind" (Decode.map Schedule.statusFrom Decode.string))
        (Decode.maybe (Decode.field "occurrence" Served.occurrenceDecoder))
