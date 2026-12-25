module Api.Suppliers exposing (Supplier, supplierDecoder)

{-| A supplier as the server sends it: the row of the list and the record of the form (S25).
-}

import Api.Json exposing (andMap, req)
import Json.Decode as Decode exposing (Decoder)


type alias Supplier =
    { id : Int
    , number : String
    , name : String
    , orgNo : String
    , email : String
    , address : String
    , postalCode : String
    , city : String
    , country : String
    , currency : String
    , bankAccountNo : String
    , iban : String
    , paymentDays : Int
    , defaultAccountId : Maybe Int
    , defaultAccount : String
    , defaultAccountNb : String
    , defaultVatCode : String
    , active : Bool
    , revision : Int
    , postings : Int
    , lastPosting : String
    }


supplierDecoder : Decoder Supplier
supplierDecoder =
    Decode.succeed Supplier
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "name" Decode.string
        |> req "orgNo" Decode.string
        |> req "email" Decode.string
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "country" Decode.string
        |> req "currency" Decode.string
        |> req "bankAccountNo" Decode.string
        |> req "iban" Decode.string
        |> req "paymentDays" Decode.int
        |> andMap (Decode.field "defaultAccountId" (Decode.nullable Decode.int))
        |> req "defaultAccount" Decode.string
        |> req "defaultAccountNb" Decode.string
        |> req "defaultVatCode" Decode.string
        |> req "active" Decode.bool
        |> req "version" Decode.int
        |> req "postings" Decode.int
        |> req "lastPosting" Decode.string
