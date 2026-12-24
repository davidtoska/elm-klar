module Api.RoomRecords exposing (Booking, Change, Detail, Room, Site, Values, change, create, csv, deactivate, detail, fetch, recordDecoder, setActive, sites)

{-| The rooms as records (N11b): `GET api/rooms` and its file, `GET`, `POST` and `PATCH` of one room,
and `POST api/rooms/deactivate`.
-}

import Api exposing (Failure)
import Api.Csv as Csv
import Api.Occurrences exposing (Occurrence)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder as Builder


type alias Room =
    { id : String
    , name : String
    , siteId : String
    , site : String
    , floor : Int
    , capacity : Int
    , features : List String
    , policy : String
    , departments : List String
    , maxMinutes : Int
    , minNotice : Int
    , active : Bool
    , version : Int
    , coming : Int
    }


type alias Values =
    { name : String
    , siteId : String
    , floor : Int
    , capacity : Int
    , features : List String
    , policy : String
    , departments : List String
    , maxMinutes : Int
    , minNotice : Int
    }


{-| A booking with the clock on the wall of the room.
-}
type alias Booking =
    { occurrence : Occurrence, from : String, to : String, private : Bool }


type alias Change =
    { id : Int, atMs : Int, userName : String, action : String, changes : List { field : String, before : String, after : String } }


type alias Detail =
    { room : Room, date : Maybe Date, bookings : List Booking, history : List Change }


recordDecoder : Decoder Room
recordDecoder =
    let
        and name decoder =
            Decode.map2 (|>) (Decode.field name decoder)
    in
    Decode.succeed Room
        |> and "id" Decode.string
        |> and "name" Decode.string
        |> and "siteId" Decode.string
        |> and "site" Decode.string
        |> and "floor" Decode.int
        |> and "capacity" Decode.int
        |> and "features" (Decode.list Decode.string)
        |> and "policy" Decode.string
        |> and "departments" (Decode.list Decode.string)
        |> and "maxMinutes" Decode.int
        |> and "minNoticeMinutes" Decode.int
        |> and "active" Decode.bool
        |> and "version" Decode.int
        |> and "bookingsNextDays" Decode.int


parameters : List (Rule.Field Room) -> Rule.Rule -> List ( String, String )
parameters fields rule =
    List.filterMap (\name -> Rule.valuesOf fields name rule |> Maybe.map (\values -> ( name, String.join "," values )))
        [ "site", "policy", "active", "features", "minSeats" ]


fetch : List (Rule.Field Room) -> ServerList.Request -> (Result Problem (ServerList.Answer Room) -> msg) -> Cmd msg
fetch fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl "rooms" (parameters fields request.rule) request, key = Nothing, body = Nothing }
        (Decode.map2 ServerList.Answer
            (Decode.field "items" (Decode.list recordDecoder))
            (Decode.map Just (Decode.field "total" Decode.int))
        )
        (Result.mapError Api.toProblem >> toMsg)


type alias Shown =
    { query : Table.Query, rule : Rule.Rule }


csv : List (Rule.Field Room) -> Shown -> (Result Problem String -> msg) -> Cmd msg
csv fields current toMsg =
    Csv.get toMsg (Csv.url "rooms" (parameters fields current.rule) current.query)


{-| Takes rooms out of use: those named, or every room of the list as it is shown but some.
-}
deactivate : List (Rule.Field Room) -> ServerList.Target String -> Request Int
deactivate fields target =
    { method = "POST"
    , path = "api/rooms/deactivate"
    , body =
        Encode.object
            (case target of
                ServerList.Picked ids ->
                    [ ( "ids", Encode.list Encode.string ids ) ]

                ServerList.Matching all ->
                    [ ( "query", Encode.string (Csv.url "rooms" (parameters fields all.rule) all.query |> String.split "?" |> List.drop 1 |> String.join "?") )
                    , ( "except", Encode.list Encode.string all.except )
                    ]
            )
    , decoder = Decode.field "count" Decode.int
    }


detail : String -> Maybe Date -> (Result Failure Detail -> msg) -> Cmd msg
detail id date =
    Api.call
        { method = "GET"
        , path = Builder.relative [ "api", "rooms", id ] (date |> Maybe.map (\day -> [ Builder.string "date" (Date.toIso day) ]) |> Maybe.withDefault [])
        , key = Nothing
        , body = Nothing
        }
        (Decode.map4 Detail
            (Decode.field "item" recordDecoder)
            (Decode.field "date" (Decode.map Date.fromIso Decode.string))
            (Decode.field "bookings"
                (Decode.list
                    (Decode.map4 Booking
                        Api.Occurrences.occurrenceDecoder
                        (Decode.field "localStart" Decode.string)
                        (Decode.field "localEnd" Decode.string)
                        (Decode.field "private" Decode.bool)
                    )
                )
            )
            (Decode.field "history" (Decode.list changeDecoder))
        )


changeDecoder : Decoder Change
changeDecoder =
    Decode.map5 Change
        (Decode.field "id" Decode.int)
        (Decode.field "atMs" Decode.int)
        (Decode.field "userName" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.field "changes"
            (Decode.list
                (Decode.map3 (\field before after -> { field = field, before = before, after = after })
                    (Decode.field "field" Decode.string)
                    (Decode.field "before" Decode.string)
                    (Decode.field "after" Decode.string)
                )
            )
        )


{-| The sites with the floors that have rooms.
-}
type alias Site =
    { id : String, name : String, floors : List Int }


sites : (Result Failure (List Site) -> msg) -> Cmd msg
sites =
    Api.call { method = "GET", path = "api/sites", key = Nothing, body = Nothing }
        (Decode.field "items"
            (Decode.list (Decode.map3 Site (Decode.field "id" Decode.string) (Decode.field "name" Decode.string) (Decode.field "floors" (Decode.list Decode.int))))
        )


encode : Values -> List ( String, Encode.Value )
encode values =
    [ ( "name", Encode.string values.name )
    , ( "siteId", Encode.string values.siteId )
    , ( "floor", Encode.int values.floor )
    , ( "capacity", Encode.int values.capacity )
    , ( "features", Encode.list Encode.string values.features )
    , ( "policy", Encode.string values.policy )
    , ( "departments", Encode.list Encode.string values.departments )
    , ( "maxMinutes", Encode.int values.maxMinutes )
    , ( "minNoticeMinutes", Encode.int values.minNotice )
    ]


create : Values -> Request Room
create values =
    { method = "POST", path = "api/rooms", body = Encode.object (encode values), decoder = record }


{-| Changes a room at the version it was read at.
-}
change : { a | id : String, version : Int } -> Values -> Request Room
change room values =
    patch room (encode values)


{-| Puts one room back in use, or takes it out.
-}
setActive : Bool -> Room -> Request Room
setActive active room =
    patch room [ ( "active", Encode.bool active ) ]


patch : { a | id : String, version : Int } -> List ( String, Encode.Value ) -> Request Room
patch room fields =
    { method = "PATCH"
    , path = Builder.relative [ "api", "rooms", room.id ] []
    , body = Encode.object (( "version", Encode.int room.version ) :: fields)
    , decoder = record
    }


record : Decoder Room
record =
    Decode.field "item" recordDecoder
