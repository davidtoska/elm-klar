module Api.Vat exposing (Line, LineList, Return, Row, Version, lineListDecoder, returnDecoder, termsDecoder)

{-| The VAT terms and the return of one term (S20). Amounts are NOK minor units.
-}

import Api.Json exposing (andMap, nokMoney, optional, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)
import Time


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


{-| One filed revision of a return: what it said, and the change it settled.
-}
type alias Version =
    { revision : Int
    , filedAt : Time.Posix
    , filedBy : String
    , reason : String
    , entryId : Int
    , entryNumber : String
    , payable : Money
    , amount : Money
    , paid : Bool
    , rows : List Row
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
    , revision : Int
    , reason : String
    , versions : List Version
    }


type alias Line =
    { id : Int
    , entryId : Int
    , number : String
    , date : String
    , memo : String
    , memoNb : String
    , account : String
    , basis : Maybe Money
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
        |> req "revision" Decode.int
        |> req "reason" Decode.string
        |> andMap
            (Decode.maybe (Decode.field "versions" Decode.value)
                |> Decode.andThen
                    (\found ->
                        if found == Nothing then
                            Decode.succeed []

                        else
                            Decode.field "versions" (Decode.list versionDecoder)
                    )
            )


versionDecoder : Decoder Version
versionDecoder =
    Decode.succeed Version
        |> req "revision" Decode.int
        |> req "filedAt" (Decode.map Time.millisToPosix Decode.int)
        |> req "filedBy" Decode.string
        |> req "reason" Decode.string
        |> req "entryId" Decode.int
        |> req "entryNumber" Decode.string
        |> andMap (nokMoney "payable")
        |> andMap (nokMoney "amount")
        |> req "paid" Decode.bool
        |> req "rows" (Decode.list rowDecoder)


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
                    |> optional "memoNb" Decode.string ""
                    |> req "account" Decode.string
                    |> andMap (Decode.maybe (nokMoney "basis"))
                    |> andMap (nokMoney "tax")
                )
            )
