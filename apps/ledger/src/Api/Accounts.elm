module Api.Accounts exposing (Account, accountDecoder)

{-| The chart of accounts as the server sends it.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Account =
    { id : Int
    , code : String
    , name : String
    , kind : String
    , parentId : Maybe Int
    , parentName : String
    , postable : Bool
    , active : Bool
    , revision : Int
    , balance : Money
    , children : Int
    }


accountDecoder : Decoder Account
accountDecoder =
    Decode.succeed Account
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "kind" Decode.string
        |> req "parentId" (Decode.nullable Decode.int)
        |> req "parentName" Decode.string
        |> req "postable" Decode.bool
        |> req "active" Decode.bool
        |> req "revision" Decode.int
        |> andMap (nokMoney "balance")
        |> req "children" Decode.int
