module Api.Reports exposing (Department, Heat, Meetings, Room, RoomUse, Rooms, Site, fetch, meetings, room, roomUse, rooms)

{-| The reports (N18b): `GET api/reports/meetings`, `GET api/reports/rooms`, and the use of one room,
`GET api/rooms/<id>/utilisation`.
-}

import Api exposing (Failure)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


type alias Department =
    { name : String
    , people : Int
    , meetings : Int
    , minutes : Int
    , perPersonWeek : Float
    , repeating : Float
    , attendees : Float
    , weekMinutes : List Int
    }


type alias Meetings =
    { weeks : List Date, departments : List String, items : List Department }


type alias Heat =
    { hours : List Int, days : List { weekday : Int, cells : List (Maybe Float) } }


type alias Room =
    { id : String
    , name : String
    , site : String
    , capacity : Int
    , bookedMinutes : Int
    , bookableMinutes : Int
    , utilisation : Float
    , bookings : Int
    , attendees : Float
    , declined : Int
    , released : Int
    }


type alias Site =
    { id : String, name : String, utilisation : Float }


type alias Rooms =
    { choices : List { id : String, name : String }
    , sites : List Site
    , rooms : List Room
    , heat : Heat
    }


type alias RoomUse =
    { room : Room, thisWeekMinutes : Int, weeks : Int, heat : Heat }


{-| Asks for a report by its name over the days, both counted, with the server's own filter.
-}
fetch : String -> List ( String, String ) -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
fetch name parameters decoder =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "reports", name ] (List.map (\( key, value ) -> Builder.string key value) parameters)
        , key = Nothing
        , body = Nothing
        }
        decoder


roomUse : String -> (Result Failure RoomUse -> msg) -> Cmd msg
roomUse id =
    Api.call { method = "GET", path = Builder.relative [ "api", "rooms", id, "utilisation" ] [], key = Nothing, body = Nothing }
        (Decode.map4 RoomUse room (Decode.field "thisWeekMinutes" Decode.int) (Decode.field "weeks" Decode.int) (Decode.field "heat" heat))


and : String -> Decoder a -> Decoder (a -> b) -> Decoder b
and name decoder =
    Decode.map2 (|>) (Decode.field name decoder)


day : Decoder Date
day =
    Decode.string
        |> Decode.andThen (\text -> Date.fromIso text |> Maybe.map Decode.succeed |> Maybe.withDefault (Decode.fail ("no date: " ++ text)))


meetings : Decoder Meetings
meetings =
    Decode.map3 Meetings
        (Decode.field "weeks" (Decode.list day))
        (Decode.field "departments" (Decode.list Decode.string))
        (Decode.field "items"
            (Decode.list
                (Decode.succeed Department
                    |> and "department" Decode.string
                    |> and "people" Decode.int
                    |> and "meetings" Decode.int
                    |> and "minutes" Decode.int
                    |> and "hoursPerPersonWeek" Decode.float
                    |> and "repeating" Decode.float
                    |> and "averageAttendees" Decode.float
                    |> and "weekMinutes" (Decode.list Decode.int)
                )
            )
        )


rooms : Decoder Rooms
rooms =
    Decode.map4 Rooms
        (Decode.field "choices" (Decode.list (Decode.map2 (\id name -> { id = id, name = name }) (Decode.field "id" Decode.string) (Decode.field "name" Decode.string))))
        (Decode.field "sites" (Decode.list (Decode.map3 Site (Decode.field "id" Decode.string) (Decode.field "name" Decode.string) (Decode.field "utilisation" Decode.float))))
        (Decode.field "items" (Decode.list room))
        (Decode.field "heat" heat)


room : Decoder Room
room =
    Decode.succeed Room
        |> and "id" Decode.string
        |> and "name" Decode.string
        |> and "site" Decode.string
        |> and "capacity" Decode.int
        |> and "bookedMinutes" Decode.int
        |> and "bookableMinutes" Decode.int
        |> and "utilisation" Decode.float
        |> and "bookings" Decode.int
        |> and "averageAttendees" Decode.float
        |> and "declined" Decode.int
        |> and "released" Decode.int


heat : Decoder Heat
heat =
    Decode.map2 Heat
        (Decode.field "hours" (Decode.list Decode.int))
        (Decode.field "days"
            (Decode.list (Decode.map2 (\weekday cells -> { weekday = weekday, cells = cells }) (Decode.field "weekday" Decode.int) (Decode.field "cells" (Decode.list (Decode.nullable Decode.float)))))
        )
