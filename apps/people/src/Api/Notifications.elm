module Api.Notifications exposing (Answer, Feed, Item, answerDecoder, feedDecoder, unreadDecoder)

{-| The ticker's feed (`GET /api/changes`) and the notifications of the bell.
-}

import Api
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Time


{-| What changed since the id the client last saw: the newest audit id, the entities
written after it, the person's unread count and the newest notification id.
-}
type alias Feed =
    { latest : Int, entities : List String, unread : Int, newest : Int }


feedDecoder : Decoder Feed
feedDecoder =
    D.map4 Feed
        (D.field "latest" D.int)
        (D.field "entities" (D.list D.string))
        (D.field "unread" D.int)
        (D.field "newestNotification" D.int)


{-| A notification: a kind (a code the client writes a sentence for) and its params as text.
-}
type alias Item =
    { id : Int
    , kind : String
    , params : Dict String String
    , entity : String
    , entityId : Int
    , createdAt : Time.Posix
    , read : Bool
    }


type alias Answer =
    { items : List Item, more : Bool, unread : Int }


answerDecoder : Decoder Answer
answerDecoder =
    D.map3 Answer
        (D.field "items" (D.list itemDecoder))
        (D.field "more" D.bool)
        (D.field "unread" D.int)


itemDecoder : Decoder Item
itemDecoder =
    D.map7 Item
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.field "params" (D.dict paramDecoder))
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "createdAt" Api.moment)
        (D.field "read" D.bool)


paramDecoder : Decoder String
paramDecoder =
    D.oneOf [ D.string, D.map String.fromInt D.int, D.map String.fromFloat D.float ]


unreadDecoder : Decoder Int
unreadDecoder =
    D.field "unread" D.int
