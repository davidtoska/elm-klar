module Api.Rooms exposing (Alternative, Clash, Floor, Room, Site, clashOf, roomDecoder, tree)

{-| The rooms of a meeting (N11a): `GET api/rooms/tree` gives every active room as
Site > Floor > Room with the time the room is busy until, for the time the form shows, and a
409 `roomBusy` carries the clashing dates and the rooms that are free on all of them.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Url


type alias Room =
    { id : String
    , name : String
    , capacity : Int
    , features : List String
    , policy : String
    , busyUntilMs : Maybe Int
    }


type alias Floor =
    { floor : Int
    , rooms : List Room
    }


type alias Site =
    { id : String
    , name : String
    , home : Bool
    , floors : List Floor
    }


type alias Alternative =
    { id : String
    , name : String
    , capacity : Int
    }


{-| The refusal of a booking: the room, the dates it is taken on and the rooms free on every date.
-}
type alias Clash =
    { room : String
    , dates : List String
    , alternatives : List Alternative
    }


{-| The rooms for a wall-clock window in a zone (`2027-03-10T10:00`).
-}
tree : { start : String, end : String, zone : String } -> (Result Failure (List Site) -> msg) -> Cmd msg
tree window =
    Api.call
        { method = "GET"
        , path = "api/rooms/tree?from=" ++ Url.percentEncode window.start ++ "&to=" ++ Url.percentEncode window.end ++ "&zone=" ++ Url.percentEncode window.zone
        , key = Nothing
        , body = Nothing
        }
        (Decode.field "sites" (Decode.list siteDecoder))


siteDecoder : Decoder Site
siteDecoder =
    Decode.map4 Site
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "home" Decode.bool)
        (Decode.field "floors" (Decode.list floorDecoder))


floorDecoder : Decoder Floor
floorDecoder =
    Decode.map2 Floor
        (Decode.field "floor" Decode.int)
        (Decode.field "rooms" (Decode.list roomDecoder))


roomDecoder : Decoder Room
roomDecoder =
    Decode.map6 Room
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "capacity" Decode.int)
        (Decode.field "features" (Decode.list Decode.string))
        (Decode.field "policy" Decode.string)
        (Decode.oneOf [ Decode.field "busyUntilMs" (Decode.nullable Decode.int), Decode.succeed Nothing ])


{-| The clash of a 409 `roomBusy`, `Nothing` for any other failure.
-}
clashOf : Failure -> Maybe Clash
clashOf failure =
    if failure.code == "roomBusy" then
        Decode.decodeString clashDecoder failure.current |> Result.toMaybe

    else
        Nothing


clashDecoder : Decoder Clash
clashDecoder =
    Decode.map3 Clash
        (Decode.field "room" Decode.string)
        (Decode.field "clashes" (Decode.list (Decode.field "date" Decode.string)))
        (Decode.field "alternatives"
            (Decode.list
                (Decode.map3 Alternative
                    (Decode.field "id" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "capacity" Decode.int)
                )
            )
        )
