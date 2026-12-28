module Api.Notifications exposing (Feed, feedDecoder)

{-| The ticker's feed (`GET /api/changes`). The bell itself is `Klar.Api.inbox`.
-}

import Json.Decode as D exposing (Decoder)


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
