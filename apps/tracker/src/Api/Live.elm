module Api.Live exposing
    ( Changes
    , Inbox
    , Item
    , Profile
    , changesDecoder
    , inboxDecoder
    , itemKey
    , profileDecoder
    , profileEncoder
    , settingsDecoder
    )

{-| The wire shapes of the live parts: the change poll, the grouped notifications, the
notification settings and the profile.
-}

import Api exposing (momentDecoder)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Time


{-| What `GET /api/changes?since=` answers: the newest audit id, the entities written since the
asked id, and the caller's unread items (one per issue).
-}
type alias Changes =
    { latest : Int, entities : List String, unread : Int, untriaged : Int }


{-| One issue's notifications. `id` is the newest row; `issue` is missing for a notification
that belongs to no issue (a sprint). `to` is the status a "change" moved the issue to, by its name.
-}
type alias Item =
    { id : Int
    , issue : Maybe Int
    , key : String
    , kind : String
    , title : String
    , at : Time.Posix
    , unread : Int
    , count : Int
    , actors : List String
    , to : String
    }


type alias Inbox =
    { items : List Item, unread : Int }


type alias Profile =
    { name : String, title : String, color : String, version : Int }


changesDecoder : Decoder Changes
changesDecoder =
    D.map4 Changes (D.field "latest" D.int) (D.field "entities" (D.list D.string)) (D.field "unread" D.int) (D.field "untriaged" D.int)


itemDecoder : Decoder Item
itemDecoder =
    D.succeed Item
        |> Api.andMap (D.field "id" D.int)
        |> Api.andMap (D.field "issue" (D.nullable D.int))
        |> Api.andMap (D.field "key" D.string)
        |> Api.andMap (D.field "kind" D.string)
        |> Api.andMap (D.field "title" D.string)
        |> Api.andMap (D.field "at" momentDecoder)
        |> Api.andMap (D.field "unread" D.int)
        |> Api.andMap (D.field "count" D.int)
        |> Api.andMap (D.field "actors" (D.list D.string))
        |> Api.andMap (D.field "to" D.string)


inboxDecoder : Decoder Inbox
inboxDecoder =
    D.map2 Inbox (D.field "items" (D.list itemDecoder)) (D.field "unread" D.int)


{-| The id a `NotificationCenter` item carries: the issue id, or the negative row id for an item
without an issue.
-}
itemKey : Item -> Int
itemKey item =
    case item.issue of
        Just issue ->
            issue

        Nothing ->
            negate item.id


settingsDecoder : Decoder (Dict String Bool)
settingsDecoder =
    D.dict D.bool


profileDecoder : Decoder Profile
profileDecoder =
    D.map4 Profile (D.field "name" D.string) (D.field "title" D.string) (D.field "color" D.string) (D.field "version" D.int)


profileEncoder : Profile -> E.Value
profileEncoder p =
    E.object [ ( "name", E.string p.name ), ( "title", E.string p.title ), ( "color", E.string p.color ), ( "version", E.int p.version ) ]
