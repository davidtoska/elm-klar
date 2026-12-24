module Api.Guardians exposing
    ( Child
    , Guardian
    , GuardianRow
    , guardianDecoder
    , guardianRowDecoder
    )

{-| The types and decoders of the guardians: a row of the list (with the children count) and one
guardian with the children and the audit trail.
-}

import Api.Json exposing (req)
import Api.People exposing (Trail, balanceDecoder)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias GuardianRow =
    { id : Int
    , firstName : String
    , lastName : String
    , email : String
    , phone : String
    , language : String
    , version : Int
    , children : Int
    , openBalance : List Money
    }


{-| A child of the guardian and what the guardian is to the child.
-}
type alias Child =
    { id : Int
    , number : String
    , name : String
    , yearLevel : Int
    , group : String
    , status : String
    , relation : String
    , isPrimary : Bool
    }


type alias Guardian =
    { id : Int
    , firstName : String
    , lastName : String
    , email : String
    , phone : String
    , address : String
    , postalCode : String
    , city : String
    , language : String
    , version : Int
    , children : List Child
    , trail : List Trail
    }


guardianRowDecoder : Decoder GuardianRow
guardianRowDecoder =
    Decode.succeed GuardianRow
        |> req "id" Decode.int
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "email" Decode.string
        |> req "phone" Decode.string
        |> req "language" Decode.string
        |> req "version" Decode.int
        |> req "children" Decode.int
        |> Decode.map2 (|>) (Decode.oneOf [ Decode.field "openBalance" (Decode.list balanceDecoder), Decode.succeed [] ])


guardianDecoder : Decoder Guardian
guardianDecoder =
    Decode.succeed Guardian
        |> req "id" Decode.int
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "email" Decode.string
        |> req "phone" Decode.string
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "language" Decode.string
        |> req "version" Decode.int
        |> req "children" (Decode.list childDecoder)
        |> Decode.andThen (\build -> Decode.map build Api.People.trailDecoder)


childDecoder : Decoder Child
childDecoder =
    Decode.succeed
        (\id number first last year group status relation primary ->
            { id = id
            , number = number
            , name = first ++ " " ++ last
            , yearLevel = year
            , group = group
            , status = status
            , relation = relation
            , isPrimary = primary
            }
        )
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "firstName" Decode.string
        |> req "lastName" Decode.string
        |> req "yearLevel" Decode.int
        |> req "group" Decode.string
        |> req "status" Decode.string
        |> req "relation" Decode.string
        |> req "isPrimary" Decode.bool
