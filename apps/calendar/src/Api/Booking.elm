module Api.Booking exposing (Booking, Change, Detail, Page, Values, bookings, change, create, detail, fetch, pageDecoder, remove, rooms, setActive)

{-| Booking pages as their owner keeps them (E1): `api/booking-pages` and the bookings made on one.
-}

import Api exposing (Failure)
import Api.People exposing (Hour)
import Api.RoomRecords as RoomRecords exposing (Room)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Url.Builder as Builder


type alias Page =
    { id : String
    , ownerName : String
    , mine : Bool
    , slug : String
    , title : String
    , description : String
    , location : String
    , zone : String
    , roomId : String
    , roomName : String
    , minutes : Int
    , step : Int
    , before : Int
    , after : Int
    , notice : Int
    , daysAhead : Int
    , dailyCap : Int
    , windows : List Hour
    , active : Bool
    , ownerActive : Bool
    , version : Int
    , upcoming : Int
    , problem : String
    }


type alias Values =
    { slug : String
    , title : String
    , description : String
    , location : String
    , zone : String
    , roomId : String
    , minutes : Int
    , step : Int
    , before : Int
    , after : Int
    , notice : Int
    , daysAhead : Int
    , dailyCap : Int
    , windows : List Hour
    }


type alias Change =
    { id : Int, atMs : Int, userName : String, action : String, guest : String, startMs : Int }


type alias Detail =
    { page : Page, upcoming : Int, held : Int, cancelled : Int, recent : Int, history : List Change }


{-| A time somebody booked, with the event it became.
-}
type alias Booking =
    { id : String, calendarId : String, eventId : String, guest : String, email : String, note : String, zone : String, startMs : Int, endMs : Int, status : String }


and : String -> Decoder a -> Decoder (a -> b) -> Decoder b
and name decoder =
    Decode.map2 (|>) (Decode.field name decoder)


pageDecoder : Decoder Page
pageDecoder =
    Decode.succeed Page
        |> and "id" Decode.string
        |> and "ownerName" Decode.string
        |> and "mine" Decode.bool
        |> and "slug" Decode.string
        |> and "title" Decode.string
        |> and "description" Decode.string
        |> and "location" Decode.string
        |> and "zone" Decode.string
        |> and "roomId" Decode.string
        |> and "roomName" Decode.string
        |> and "minutes" Decode.int
        |> and "stepMinutes" Decode.int
        |> and "bufferBefore" Decode.int
        |> and "bufferAfter" Decode.int
        |> and "noticeMinutes" Decode.int
        |> and "daysAhead" Decode.int
        |> and "dailyCap" Decode.int
        |> and "windows" (Decode.list (Decode.map3 Hour (Decode.field "weekday" Decode.int) (Decode.field "from" Decode.string) (Decode.field "to" Decode.string)))
        |> and "active" Decode.bool
        |> and "ownerActive" Decode.bool
        |> and "version" Decode.int
        |> and "upcoming" Decode.int
        |> and "problem" Decode.string


answer : Decoder row -> Decoder (ServerList.Answer row)
answer row =
    Decode.map2 ServerList.Answer
        (Decode.field "items" (Decode.list row))
        (Decode.map Just (Decode.field "total" Decode.int))


chosen : List String -> List (Rule.Field row) -> Rule.Rule -> List ( String, String )
chosen names fields rule =
    List.filterMap (\name -> Rule.valuesOf fields name rule |> Maybe.map (\values -> ( name, String.join "," values ))) names


fetch : List (Rule.Field Page) -> ServerList.Request -> (Result Problem (ServerList.Answer Page) -> msg) -> Cmd msg
fetch fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl "booking-pages" (chosen [ "owner", "active" ] fields request.rule) request, key = Nothing, body = Nothing }
        (answer pageDecoder)
        (Result.mapError Api.toProblem >> toMsg)


bookings : String -> List (Rule.Field Booking) -> ServerList.Request -> (Result Problem (ServerList.Answer Booking) -> msg) -> Cmd msg
bookings id fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl ("booking-pages/" ++ id ++ "/bookings") (chosen [ "status" ] fields request.rule) request, key = Nothing, body = Nothing }
        (answer
            (Decode.succeed Booking
                |> and "id" Decode.string
                |> and "calendarId" Decode.string
                |> and "eventId" Decode.string
                |> and "guest" Decode.string
                |> and "email" Decode.string
                |> and "note" Decode.string
                |> and "zone" Decode.string
                |> and "startMs" Decode.int
                |> and "endMs" Decode.int
                |> and "status" Decode.string
            )
        )
        (Result.mapError Api.toProblem >> toMsg)


detail : String -> (Result Failure Detail -> msg) -> Cmd msg
detail id =
    Api.call { method = "GET", path = pathOf id, key = Nothing, body = Nothing }
        (Decode.map6 Detail
            (Decode.field "item" pageDecoder)
            (Decode.at [ "numbers", "upcoming" ] Decode.int)
            (Decode.at [ "numbers", "held" ] Decode.int)
            (Decode.at [ "numbers", "cancelled" ] Decode.int)
            (Decode.at [ "numbers", "recent" ] Decode.int)
            (Decode.field "history"
                (Decode.list
                    (Decode.map6 Change
                        (Decode.field "id" Decode.int)
                        (Decode.field "atMs" Decode.int)
                        (Decode.field "userName" Decode.string)
                        (Decode.field "action" Decode.string)
                        (Decode.field "guest" Decode.string)
                        (Decode.field "startMs" (Decode.nullable Decode.int) |> Decode.map (Maybe.withDefault 0))
                    )
                )
            )
        )


pathOf : String -> String
pathOf id =
    Builder.relative [ "api", "booking-pages", id ] []


encode : Values -> List ( String, Encode.Value )
encode values =
    [ ( "slug", Encode.string values.slug )
    , ( "title", Encode.string values.title )
    , ( "description", Encode.string values.description )
    , ( "location", Encode.string values.location )
    , ( "zone", Encode.string values.zone )
    , ( "roomId", Encode.string values.roomId )
    , ( "minutes", Encode.int values.minutes )
    , ( "stepMinutes", Encode.int values.step )
    , ( "bufferBefore", Encode.int values.before )
    , ( "bufferAfter", Encode.int values.after )
    , ( "noticeMinutes", Encode.int values.notice )
    , ( "daysAhead", Encode.int values.daysAhead )
    , ( "dailyCap", Encode.int values.dailyCap )
    , ( "windows", Encode.list (\hour -> Encode.object [ ( "weekday", Encode.int hour.weekday ), ( "from", Encode.string hour.from ), ( "to", Encode.string hour.to ) ]) values.windows )
    ]


create : Values -> Request Page
create values =
    { method = "POST", path = "api/booking-pages", body = Encode.object (encode values), decoder = record }


{-| Changes a page at the version it was read at.
-}
change : { a | id : String, version : Int } -> Values -> Request Page
change page values =
    patch page (encode values)


{-| Opens a page for visitors, or closes it.
-}
setActive : Bool -> Page -> Request Page
setActive active page =
    patch page [ ( "active", Encode.bool active ) ]


patch : { a | id : String, version : Int } -> List ( String, Encode.Value ) -> Request Page
patch page fields =
    { method = "PATCH", path = pathOf page.id, body = Encode.object (( "version", Encode.int page.version ) :: fields), decoder = record }


remove : String -> Request ()
remove id =
    { method = "DELETE", path = pathOf id, body = Encode.object [], decoder = Decode.succeed () }


record : Decoder Page
record =
    Decode.field "item" pageDecoder


{-| The rooms in use that anybody may book without asking: a page can hold one of them.
-}
rooms : (Result Failure (List Room) -> msg) -> Cmd msg
rooms =
    Api.call { method = "GET", path = "api/rooms?page=1&pageSize=200&sort=name&dir=asc&active=yes&policy=open", key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list RoomRecords.recordDecoder))
