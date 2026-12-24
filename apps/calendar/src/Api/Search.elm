module Api.Search exposing (Hits, Person, Room, fetch, isEmpty, minimum)

{-| `GET api/search?q=`: events, people and rooms, at most ten of each, only what the person
may read.
-}

import Api exposing (Failure)
import Api.Occurrences as Occurrences exposing (Occurrence)
import Json.Decode as Decode exposing (Decoder)
import Url.Builder as Builder


type alias Hits =
    { events : List Occurrence
    , people : List Person
    , rooms : List Room
    }


type alias Person =
    { email : String, name : String, title : String }


type alias Room =
    { id : String, name : String, siteId : String, site : String, floor : Int, capacity : Int }


{-| The fewest characters the server searches for.
-}
minimum : Int
minimum =
    2


isEmpty : Hits -> Bool
isEmpty hits =
    List.isEmpty hits.events && List.isEmpty hits.people && List.isEmpty hits.rooms


fetch : String -> (Result Failure Hits -> msg) -> Cmd msg
fetch text toMsg =
    Api.call { method = "GET", path = Builder.relative [ "api", "search" ] [ Builder.string "q" text ], key = Nothing, body = Nothing }
        decoder
        toMsg


decoder : Decoder Hits
decoder =
    Decode.map3 Hits
        (Decode.field "events" (Decode.list Occurrences.occurrenceDecoder))
        (Decode.field "people" (Decode.list (Decode.map3 Person (Decode.field "email" Decode.string) (Decode.field "name" Decode.string) (Decode.field "title" Decode.string))))
        (Decode.field "rooms"
            (Decode.list
                (Decode.map6 Room
                    (Decode.field "id" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "siteId" Decode.string)
                    (Decode.field "site" Decode.string)
                    (Decode.field "floor" Decode.int)
                    (Decode.field "capacity" Decode.int)
                )
            )
        )
