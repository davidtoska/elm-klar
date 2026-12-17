module Api.Vat exposing (Line, LineList, Return, Row, lineListDecoder, returnDecoder, termsDecoder)

{-| The VAT terms and the return of one term (S20). Amounts are NOK minor units.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Row =
    { code : String
    , name : String
    , nameNb : String
    , group : String
    , rateBp : Int
    , basis : Money
    , tax : Money
    , lines : Int
    , account : String
    }


type alias Return =
    { term : String
    , from : String
    , to : String
    , dueDate : String
    , status : String
    , rows : List Row
    , payable : Money
    , movement : Money
    , difference : Money
    , uncoded : Int
    , filedBy : String
    , entryId : Maybe Int
    , ended : Bool
    , canFile : Bool
    , blocked : String
    }


type alias Line =
    { id : Int
    , entryId : Int
    , number : String
    , date : String
    , memo : String
    , account : String
    , basis : Money
    , tax : Money
    }


type alias LineList =
    { code : String, rows : List Line }


rowDecoder : Decoder Row
rowDecoder =
    Decode.succeed Row
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "group" Decode.string
        |> req "rateBp" Decode.int
        |> andMap (nokMoney "basis")
        |> andMap (nokMoney "tax")
        |> req "lines" Decode.int
        |> req "account" Decode.string


returnDecoder : Decoder Return
returnDecoder =
    Decode.succeed Return
        |> req "term" Decode.string
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "dueDate" Decode.string
        |> req "status" Decode.string
        |> req "rows" (Decode.list rowDecoder)
        |> andMap (nokMoney "payable")
        |> andMap (nokMoney "movement")
        |> andMap (nokMoney "difference")
        |> req "uncodedLines" Decode.int
        |> andMap (Decode.oneOf [ Decode.field "filedBy" Decode.string, Decode.succeed "" ])
        |> andMap (Decode.maybe (Decode.field "entryId" Decode.int))
        |> req "ended" Decode.bool
        |> req "canFile" Decode.bool
        |> andMap (Decode.oneOf [ Decode.field "blocked" Decode.string, Decode.succeed "" ])


termsDecoder : Decoder (List Return)
termsDecoder =
    Decode.field "rows" (Decode.list returnDecoder)


lineListDecoder : Decoder LineList
lineListDecoder =
    Decode.succeed LineList
        |> req "code" Decode.string
        |> req "rows"
            (Decode.list
                (Decode.succeed Line
                    |> req "id" Decode.int
                    |> req "entryId" Decode.int
                    |> req "number" Decode.string
                    |> req "date" Decode.string
                    |> req "memo" Decode.string
                    |> req "account" Decode.string
                    |> andMap (nokMoney "basis")
                    |> andMap (nokMoney "tax")
                )
            )
