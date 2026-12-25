module Api.Notifications exposing (Answer, Notification, latest, markRead, reminders)

{-| The person's own notifications: `GET api/notifications` and `POST api/notifications/read`. A
notification is a code with its data; `Copy.Notice` writes the sentence.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url.Builder as Builder


type alias Notification =
    { id : String
    , code : String
    , message : String
    , atMs : Int
    , unread : Bool
    , eventId : String
    , startMs : Int
    , title : String
    , calendarId : String
    , by : String
    , response : String
    , note : String
    , room : String
    , location : String
    , shareId : String
    }


type alias Answer =
    { items : List Notification, unread : Int, total : Int }


{-| The newest `count` of them.
-}
latest : Int -> (Result Failure Answer -> msg) -> Cmd msg
latest count =
    read [ Builder.int "pageSize" count ]


{-| The reminders nobody has opened, of meetings that are not over yet on the server's clock.
-}
reminders : (Result Failure Answer -> msg) -> Cmd msg
reminders =
    read [ Builder.string "code" "event.reminder", Builder.string "seen" "0" ]


read : List Builder.QueryParameter -> (Result Failure Answer -> msg) -> Cmd msg
read query =
    Api.call { method = "GET", path = Builder.relative [ "api", "notifications" ] query, key = Nothing, body = Nothing }
        (Decode.map3 Answer
            (Decode.field "items" (Decode.list decoder))
            (Decode.field "unread" Decode.int)
            (Decode.field "total" Decode.int)
        )


{-| Marks notifications read, as a request; the answer is the number still unread.
-}
markRead : List String -> Request Int
markRead ids =
    { method = "POST"
    , path = "api/notifications/read"
    , body = Encode.object [ ( "ids", Encode.list Encode.string ids ) ]
    , decoder = Decode.field "unread" Decode.int
    }


decoder : Decoder Notification
decoder =
    let
        and name inner =
            Decode.map2 (|>) (Decode.field name inner)

        data name =
            Decode.map2 (|>) (Decode.oneOf [ Decode.at [ "data", name ] Decode.string, Decode.succeed "" ])
    in
    Decode.succeed Notification
        |> and "id" Decode.string
        |> and "code" Decode.string
        |> and "message" Decode.string
        |> and "atMs" Decode.int
        |> and "unread" Decode.bool
        |> and "entityId" Decode.string
        |> and "startMs" Decode.int
        |> data "title"
        |> data "calendarId"
        |> data "by"
        |> data "response"
        |> Decode.map2 (|>)
            (Decode.oneOf [ Decode.at [ "data", "comment" ] Decode.string, Decode.at [ "data", "reason" ] Decode.string, Decode.succeed "" ])
        |> data "room"
        |> data "location"
        |> Decode.map2 (|>) (Decode.oneOf [ Decode.field "shareId" Decode.string, Decode.succeed "" ])
