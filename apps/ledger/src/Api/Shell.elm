module Api.Shell exposing (Hit, Inbox, Note, hitRoute, hitsDecoder, inboxDecoder, unreadDecoder)

{-| What the frame asks the server: the global search (`GET /api/search?q=`) and the person's
notifications (`GET /api/notifications`). A notification carries a code and parameters; the
client words it (`Copy.Frame`).
-}

import Api.Json exposing (andMap, posixDecoder, req)
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Route exposing (Route)
import Time


{-| One search result: its kind (`account`, `customer`, `invoice`, `journal`, `bank`), the record's
id, a title and a second line. A bank line also names its account.
-}
type alias Hit =
    { kind : String
    , id : Int
    , title : String
    , subtitle : String
    , subtitleNb : String
    , account : Int
    }


type alias Note =
    { id : Int
    , at : Time.Posix
    , kind : String
    , params : Dict String String
    , entity : String
    , entityId : Int
    , unread : Bool
    }


type alias Inbox =
    { items : List Note
    , unread : Int
    }


hitsDecoder : Decoder (List Hit)
hitsDecoder =
    Decode.field "items" (Decode.list hitDecoder)


hitDecoder : Decoder Hit
hitDecoder =
    Decode.succeed Hit
        |> req "kind" Decode.string
        |> req "id" Decode.int
        |> req "title" Decode.string
        |> req "subtitle" Decode.string
        |> req "subtitleNb" Decode.string
        |> andMap (Decode.oneOf [ Decode.field "accountId" Decode.int, Decode.succeed 0 ])


{-| The screen a result opens.
-}
hitRoute : Hit -> Route
hitRoute hit =
    case hit.kind of
        "account" ->
            Route.AccountDetail hit.id

        "customer" ->
            Route.CustomerDetail hit.id

        "invoice" ->
            Route.InvoiceDetail hit.id

        "journal" ->
            Route.JournalDetail hit.id

        _ ->
            if hit.account > 0 then
                Route.Reconcile hit.account

            else
                Route.Bank


inboxDecoder : Decoder Inbox
inboxDecoder =
    Decode.map2 Inbox
        (Decode.field "items" (Decode.list noteDecoder))
        unreadDecoder


unreadDecoder : Decoder Int
unreadDecoder =
    Decode.oneOf [ Decode.field "unread" Decode.int, Decode.succeed 0 ]


noteDecoder : Decoder Note
noteDecoder =
    Decode.succeed Note
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "kind" Decode.string
        |> req "params" (Decode.dict paramText)
        |> req "entity" Decode.string
        |> req "entityId" Decode.int
        |> andMap (Decode.field "readAt" (Decode.nullable Decode.string) |> Decode.map ((==) Nothing))


paramText : Decoder String
paramText =
    Decode.oneOf
        [ Decode.string
        , Decode.map String.fromInt Decode.int
        , Decode.map String.fromFloat Decode.float
        ]
