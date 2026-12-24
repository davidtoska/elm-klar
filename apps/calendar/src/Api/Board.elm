module Api.Board exposing (Board, Booking, Query, Request, board, decide, freeRooms, requests, requestsPage, roomDay)

{-| The rooms board and the room requests (N12): `GET api/rooms/board` (one day of up to twelve
rooms, only their bookings), `GET api/room-requests` and
`POST api/room-requests/<cal>/<id>/decide`.
-}

import Api exposing (Failure)
import Api.Occurrences as Served exposing (Occurrence)
import Api.Rooms exposing (Room)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


{-| One occurrence in one room; `waiting` is a request nobody has decided.
-}
type alias Booking =
    { occurrence : Occurrence
    , room : String
    , waiting : Bool
    }


type alias Board =
    { site : String
    , sites : List { id : String, name : String }
    , floors : List Int
    , rooms : List Room
    , bookings : List Booking
    , total : Int
    , page : Int
    , pageSize : Int
    }


type alias Query =
    { site : String
    , floor : Maybe Int
    , seats : Int
    , features : List String
    , page : Int
    , date : Date
    , zone : String
    }


type alias Request =
    { calendarId : String
    , eventId : String
    , roomId : String
    , room : String
    , siteId : String
    , site : String
    , capacity : Int
    , people : Int
    , organizerName : String
    , title : String
    , startMs : Int
    , endMs : Int
    , dates : Int
    , recurring : Bool
    , createdMs : Int
    , ageDays : Int
    , late : Bool
    , clashes : Int
    }


board : Query -> (Result Failure Board -> msg) -> Cmd msg
board query =
    read
        ([ Builder.string "date" (Date.toIso query.date)
         , Builder.string "zone" query.zone
         , Builder.string "site" query.site
         , Builder.int "minSeats" query.seats
         , Builder.string "features" (String.join "," query.features)
         , Builder.int "page" query.page
         ]
            ++ (case query.floor of
                    Just n ->
                        [ Builder.int "floor" n ]

                    Nothing ->
                        []
               )
        )


{-| The day of one room.
-}
roomDay : { room : String, date : Date, zone : String } -> (Result Failure Board -> msg) -> Cmd msg
roomDay query =
    read [ Builder.string "date" (Date.toIso query.date), Builder.string "zone" query.zone, Builder.string "room" query.room ]


read : List Builder.QueryParameter -> (Result Failure Board -> msg) -> Cmd msg
read query =
    Api.call { method = "GET", path = Builder.relative [ "api", "rooms", "board" ] query, key = Nothing, body = Nothing } boardDecoder


boardDecoder : Decoder Board
boardDecoder =
    Decode.map8 Board
        (Decode.field "site" Decode.string)
        (Decode.field "sites" (Decode.list (Decode.map2 (\id name -> { id = id, name = name }) (Decode.field "id" Decode.string) (Decode.field "name" Decode.string))))
        (Decode.field "floors" (Decode.list Decode.int))
        (Decode.field "rooms" (Decode.list Api.Rooms.roomDecoder))
        (Decode.field "items" (Decode.list bookingDecoder))
        (Decode.field "total" Decode.int)
        (Decode.field "page" Decode.int)
        (Decode.field "pageSize" Decode.int)


bookingDecoder : Decoder Booking
bookingDecoder =
    Decode.map3 Booking
        Served.occurrenceDecoder
        (Decode.field "roomId" Decode.string)
        (Decode.field "roomResponse" (Decode.map ((==) "needsAction") Decode.string))


requestsPage : Int
requestsPage =
    50


requests : Int -> (Result Failure { items : List Request, total : Int } -> msg) -> Cmd msg
requests page =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "room-requests" ] [ Builder.int "page" page, Builder.int "pageSize" requestsPage ]
        , key = Nothing
        , body = Nothing
        }
        (Decode.map2 (\items total -> { items = items, total = total })
            (Decode.field "items" (Decode.list requestDecoder))
            (Decode.field "total" Decode.int)
        )


requestDecoder : Decoder Request
requestDecoder =
    let
        and name inner =
            Decode.map2 (|>) (Decode.field name inner)
    in
    Decode.succeed Request
        |> and "calendarId" Decode.string
        |> and "eventId" Decode.string
        |> and "roomId" Decode.string
        |> and "room" Decode.string
        |> and "siteId" Decode.string
        |> and "site" Decode.string
        |> and "capacity" Decode.int
        |> and "people" Decode.int
        |> and "organizerName" Decode.string
        |> and "title" Decode.string
        |> and "startMs" Decode.int
        |> and "endMs" Decode.int
        |> and "dates" Decode.int
        |> and "recurring" Decode.bool
        |> and "createdMs" Decode.int
        |> and "ageDays" Decode.int
        |> and "late" Decode.bool
        |> and "clashes" Decode.int


{-| The decision as a request; `roomId` is the other room of a move, else empty.
-}
decide : Request -> { decision : String, reason : String, roomId : String } -> { path : String, body : Encode.Value }
decide request answer =
    { path = Builder.relative [ "api", "room-requests", request.calendarId, request.eventId, "decide" ] []
    , body =
        Encode.object
            [ ( "decision", Encode.string answer.decision )
            , ( "room", Encode.string request.roomId )
            , ( "roomId", Encode.string answer.roomId )
            , ( "reason", Encode.string answer.reason )
            ]
    }


{-| The rooms of the same site that are free then and have a seat for everybody.
-}
freeRooms : Request -> (Result Failure (List Room) -> msg) -> Cmd msg
freeRooms request =
    Api.call
        { method = "GET"
        , path =
            Builder.relative [ "api", "rooms", "free" ]
                [ Builder.int "from" request.startMs
                , Builder.int "to" request.endMs
                , Builder.int "seats" request.people
                , Builder.string "site" request.siteId
                ]
        , key = Nothing
        , body = Nothing
        }
        (Decode.field "items" (Decode.list Api.Rooms.roomDecoder))
