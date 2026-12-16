module Api.Notifications exposing (Answer, Item, list, markRead)

{-| The bell's inbox: `GET /api/notifications` (own rows, with the unread count of all of them)
and `POST /api/notifications/read` (ids or all).
-}

import Api
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Locale exposing (Locale)
import Time


type alias Item =
    { id : Int
    , kind : String
    , staff : String
    , reason : String
    , name : String
    , tenantId : Maybe Int
    , at : Time.Posix
    , unread : Bool
    }


type alias Answer =
    { items : List Item
    , unread : Int
    }


text : String -> Decoder String
text name =
    Decode.oneOf [ Decode.at [ "params", name ] Decode.string, Decode.succeed "" ]


itemDecoder : Decoder Item
itemDecoder =
    Decode.map8 Item
        (Decode.field "id" Decode.int)
        (Decode.field "kind" Decode.string)
        (text "staff")
        (text "reason")
        (text "name")
        (Decode.field "tenantId" (Decode.nullable Decode.int))
        (Decode.field "at" (Decode.map Time.millisToPosix Decode.int))
        (Decode.field "unread" Decode.bool)


answerDecoder : Decoder Answer
answerDecoder =
    Decode.map2 Answer
        (Decode.field "items" (Decode.list itemDecoder))
        (Decode.field "unread" Decode.int)


list : Locale -> (Result Api.Failure Answer -> msg) -> Cmd msg
list locale toMsg =
    Api.request
        { locale = locale
        , method = "GET"
        , path = "/api/notifications"
        , key = ""
        , body = Nothing
        , decoder = answerDecoder
        , toMsg = toMsg
        }


{-| Mark these read; an empty list with `all` marks every row of the person.
-}
markRead : Locale -> String -> Bool -> List Int -> (Result Api.Failure Int -> msg) -> Cmd msg
markRead locale key all ids toMsg =
    Api.request
        { locale = locale
        , method = "POST"
        , path = "/api/notifications/read"
        , key = key
        , body =
            Just
                (if all then
                    Encode.object [ ( "all", Encode.bool True ) ]

                 else
                    Encode.object [ ( "ids", Encode.list Encode.int ids ) ]
                )
        , decoder = Decode.field "unread" Decode.int
        , toMsg = toMsg
        }
