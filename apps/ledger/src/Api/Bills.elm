module Api.Bills exposing (Bill, Line, Meta, VatCode, billDecoder, metaDecoder)

{-| A supplier bill as the server sends it (S26): the row of the list and the record of the page,
and the accounts and input VAT codes a bill line may use (from `/api/meta`).
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Line =
    { index : Int
    , description : String
    , accountId : Int
    , accountCode : String
    , vatCode : String
    , net : Money
    , vat : Money
    }


type alias Bill =
    { id : Int
    , number : String
    , supplierId : Int
    , supplierName : String
    , supplierRef : String
    , billDate : String
    , dueDate : String
    , memo : String
    , net : Money
    , vat : Money
    , gross : Money
    , status : String
    , enteredBy : Int
    , entryId : Maybe Int
    , revision : Int
    , lines : List Line
    }


lineDecoder : Decoder Line
lineDecoder =
    Decode.succeed (Line 0)
        |> req "description" Decode.string
        |> req "accountId" Decode.int
        |> req "accountCode" Decode.string
        |> req "vatCode" Decode.string
        |> andMap (nokMoney "net")
        |> andMap (nokMoney "vat")


billDecoder : Decoder Bill
billDecoder =
    Decode.succeed Bill
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "supplierId" Decode.int
        |> req "supplierName" Decode.string
        |> req "supplierRef" Decode.string
        |> req "billDate" Decode.string
        |> req "dueDate" Decode.string
        |> req "memo" Decode.string
        |> andMap (nokMoney "net")
        |> andMap (nokMoney "vat")
        |> andMap (nokMoney "gross")
        |> req "status" Decode.string
        |> req "enteredBy" Decode.int
        |> andMap (Decode.field "entryId" (Decode.nullable Decode.int))
        |> req "version" Decode.int
        |> andMap (Decode.oneOf [ Decode.field "lines" (Decode.list lineDecoder |> Decode.map (List.indexedMap (\i l -> { l | index = i }))), Decode.succeed [] ])


type alias VatCode =
    { code : String
    , name : String
    , nameNb : String
    }


{-| What a bill line chooses from: postable expense accounts and input VAT codes.
-}
type alias Meta =
    { accounts : List { id : Int, code : String, name : String, nameNb : String }
    , vatCodes : List VatCode
    }


metaDecoder : Decoder Meta
metaDecoder =
    let
        keep wanted decoder =
            Decode.map2 Tuple.pair wanted decoder

        account =
            keep
                (Decode.map3 (\kind postable active -> kind == "expense" && postable && active)
                    (Decode.field "kind" Decode.string)
                    (Decode.field "postable" Decode.bool)
                    (Decode.field "active" Decode.bool)
                )
                (Decode.map4 (\id code name nameNb -> { id = id, code = code, name = name, nameNb = nameNb })
                    (Decode.field "id" Decode.int)
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                )

        vat =
            keep
                (Decode.map2 (\direction active -> direction == "input" && active)
                    (Decode.field "direction" Decode.string)
                    (Decode.field "active" Decode.bool)
                )
                (Decode.map3 VatCode
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                )

        kept =
            List.filter Tuple.first >> List.map Tuple.second
    in
    Decode.map2 Meta
        (Decode.field "chart" (Decode.list account) |> Decode.map kept)
        (Decode.field "vatCodes" (Decode.list vat) |> Decode.map kept)
