module Api.Products exposing
    ( Account
    , Editor
    , Product
    , VatCode
    , editorDecoder
    , productDecoder
    , productsDecoder
    )

{-| Products as the server sends them (`GET /api/products`) and what the invoice editor takes from
`GET /api/meta`: the revenue accounts and the output VAT codes a line may use.
-}

import Api.Json exposing (listDecoder, req)
import Json.Decode as Decode exposing (Decoder)


type alias Product =
    { id : Int
    , sku : String
    , name : String
    , nameNb : String
    , unit : String
    , unitPrice : Int
    , accountId : Int
    , vatCode : String
    , vatBp : Int
    , kind : String
    , active : Bool
    , revision : Int
    }


productDecoder : Decoder Product
productDecoder =
    Decode.succeed Product
        |> req "id" Decode.int
        |> req "sku" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "unit" Decode.string
        |> req "unitPrice" Decode.int
        |> req "accountId" Decode.int
        |> req "vatCode" Decode.string
        |> req "vatBp" Decode.int
        |> req "kind" Decode.string
        |> req "active" Decode.bool
        |> req "version" Decode.int


productsDecoder : Decoder (List Product)
productsDecoder =
    listDecoder productDecoder


type alias VatCode =
    { code : String
    , name : String
    , nameNb : String
    , rateBp : Int
    }


type alias Account =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    }


{-| The revenue accounts and the output VAT codes a line may use, and the company's payment terms.
-}
type alias Editor =
    { accounts : List Account
    , vatCodes : List VatCode
    , termsDays : Int
    }


editorDecoder : Decoder Editor
editorDecoder =
    let
        account =
            Decode.map2 Tuple.pair
                (Decode.map3 (\kind postable active -> kind == "revenue" && postable && active)
                    (Decode.field "kind" Decode.string)
                    (Decode.field "postable" Decode.bool)
                    (Decode.field "active" Decode.bool)
                )
                (Decode.map4 Account
                    (Decode.field "id" Decode.int)
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                )

        vat =
            Decode.map2 Tuple.pair
                (Decode.map2 (\direction active -> (direction == "output" || direction == "none") && active)
                    (Decode.field "direction" Decode.string)
                    (Decode.field "active" Decode.bool)
                )
                (Decode.map4 VatCode
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                    (Decode.field "rateBp" Decode.int)
                )

        kept =
            List.filter Tuple.first >> List.map Tuple.second
    in
    Decode.map3 Editor
        (Decode.field "chart" (Decode.list account) |> Decode.map kept)
        (Decode.field "vatCodes" (Decode.list vat) |> Decode.map kept)
        (Decode.at [ "company", "invoiceTermsDays" ] Decode.int)
