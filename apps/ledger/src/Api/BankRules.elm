module Api.BankRules exposing (Applied, BankRule, appliedDecoder, countDecoder, decoder, listDecoder)

{-| The bank rules as the server sends them (`GET /api/bank/rules`), and what applying them did.
-}

import Api.Json exposing (nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)
import Klar.Rule as Rule exposing (Rule)


type alias BankRule =
    { id : Int
    , name : String
    , active : Bool
    , direction : String
    , rule : Rule
    , accountId : Int
    , accountCode : String
    , vatCode : String
    , memo : String
    , autoApply : Bool
    , hits : Int
    , lastHitAt : String
    , revision : Int
    }


decoder : Decoder BankRule
decoder =
    Decode.succeed BankRule
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "active" Decode.bool
        |> req "direction" Decode.string
        |> req "rule" Rule.decoder
        |> req "accountId" Decode.int
        |> req "accountCode" Decode.string
        |> req "vatCode" Decode.string
        |> req "memo" Decode.string
        |> req "autoApply" Decode.bool
        |> req "hits" Decode.int
        |> req "lastHitAt" Decode.string
        |> req "version" Decode.int


listDecoder : Decoder (List BankRule)
listDecoder =
    Decode.field "items" (Decode.list decoder)


countDecoder : Decoder Int
countDecoder =
    Decode.field "count" Decode.int


{-| What applying the rules did: a batch that can be undone, and the lines whose posting was refused.
-}
type alias Applied =
    { batchId : Int
    , count : Int
    , sum : Money
    , refused : Int
    }


appliedDecoder : Decoder Applied
appliedDecoder =
    Decode.succeed Applied
        |> req "batchId" Decode.int
        |> req "count" Decode.int
        |> Api.Json.andMap (nokMoney "sum")
        |> req "refused" Decode.int
