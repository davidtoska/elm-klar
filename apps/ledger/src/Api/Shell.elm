module Api.Shell exposing (Hit, hitRoute, hitsDecoder)

{-| What the frame asks the server besides the notifications (those are in `Klar.Api`): the global
search (`GET /api/search?q=`).
-}

import Api.Json exposing (andMap, req)
import Json.Decode as Decode exposing (Decoder)
import Route exposing (Route)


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
