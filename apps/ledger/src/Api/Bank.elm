module Api.Bank exposing
    ( BankAccount
    , Import
    , ImportRow
    , LastImport
    , Mapping
    , accountsDecoder
    , encodeMapping
    , importDecoder
    , importsDecoder
    , sampleUrl
    )

{-| What the bank pages read and send: the accounts with the four figures of the bank
identity, the staged and committed statement imports, and the mapping of a file's columns.
-}

import Api.Json exposing (andMap, nokMoney, posixDecoder, req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Money exposing (Money)
import Time


type alias LastImport =
    { id : Int
    , filename : String
    , at : Time.Posix
    , by : String
    , newCount : Int
    }


type alias BankAccount =
    { id : Int
    , name : String
    , nameNb : String
    , accountCode : String
    , bankAccountNo : String
    , iban : String
    , ledgerBalance : Money
    , statementBalance : Money
    , openCount : Int
    , openSum : Money
    , matchedCount : Int
    , ignoredCount : Int
    , ignoredSum : Money
    , inLedgerNotOnStatement : Money
    , reconciles : Bool
    , lastImport : Maybe LastImport
    }


{-| How a file is read: the settings of step 2. Column names are cells of the header row; an
empty text means none.
-}
type alias Mapping =
    { encoding : String
    , separator : String
    , headerRow : Int
    , dateFormat : String
    , decimal : String
    , date : String
    , text : String
    , amount : String
    , inColumn : String
    , outColumn : String
    , reference : String
    , kid : String
    , counterparty : String
    , headers : List String
    }


type alias ImportRow =
    { rowNo : Int
    , date : String
    , text : String
    , amount : Money
    , reference : String
    , kid : String
    , counterparty : String
    , problem : String
    , problemCode : String
    , duplicate : Bool
    }


type alias Import =
    { id : Int
    , bankAccountId : Int
    , bankAccountName : String
    , bankAccountNameNb : String
    , filename : String
    , status : String
    , uploadedBy : String
    , uploadedAt : Time.Posix
    , mapping : Mapping
    , rowCount : Int
    , newCount : Int
    , duplicateCount : Int
    , errorCount : Int
    , fromDate : String
    , toDate : String
    , rows : List ImportRow
    , problems : List ImportRow
    , exactCount : Int
    , acceptedCount : Maybe Int
    , rulesCount : Int
    }


{-| The sample statement of a variant (`utf8`, `cp1252`, `iso`).
-}
sampleUrl : String -> String
sampleUrl variant =
    "/api/bank/sample.csv?variant=" ++ variant


accountsDecoder : Decoder (List BankAccount)
accountsDecoder =
    Api.Json.listDecoder accountDecoder


importsDecoder : Decoder (List Import)
importsDecoder =
    Api.Json.listDecoder importDecoder


accountDecoder : Decoder BankAccount
accountDecoder =
    Decode.succeed BankAccount
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "accountCode" Decode.string
        |> req "bankAccountNo" Decode.string
        |> req "iban" Decode.string
        |> andMap (nokMoney "ledgerBalance")
        |> andMap (nokMoney "statementBalance")
        |> req "openCount" Decode.int
        |> andMap (nokMoney "openSum")
        |> req "matchedCount" Decode.int
        |> req "ignoredCount" Decode.int
        |> andMap (nokMoney "ignoredSum")
        |> andMap (nokMoney "inLedgerNotOnStatement")
        |> req "reconciles" Decode.bool
        |> req "lastImport" (Decode.nullable lastImportDecoder)


lastImportDecoder : Decoder LastImport
lastImportDecoder =
    Decode.succeed LastImport
        |> req "id" Decode.int
        |> req "filename" Decode.string
        |> req "at" posixDecoder
        |> req "by" Decode.string
        |> req "newCount" Decode.int


mappingDecoder : Decoder Mapping
mappingDecoder =
    Decode.succeed Mapping
        |> req "encoding" Decode.string
        |> req "separator" Decode.string
        |> req "headerRow" Decode.int
        |> req "dateFormat" Decode.string
        |> req "decimal" Decode.string
        |> req "date" Decode.string
        |> req "text" Decode.string
        |> req "amount" Decode.string
        |> req "in" Decode.string
        |> req "out" Decode.string
        |> req "reference" Decode.string
        |> req "kid" Decode.string
        |> req "counterparty" Decode.string
        |> req "headers" (Decode.list Decode.string)


rowDecoder : Decoder ImportRow
rowDecoder =
    Decode.succeed ImportRow
        |> req "rowNo" Decode.int
        |> req "date" Decode.string
        |> req "text" Decode.string
        |> andMap (nokMoney "amount")
        |> req "reference" Decode.string
        |> req "kid" Decode.string
        |> req "counterparty" Decode.string
        |> req "problem" Decode.string
        |> req "problemCode" Decode.string
        |> req "duplicate" Decode.bool


importDecoder : Decoder Import
importDecoder =
    Decode.succeed Import
        |> req "id" Decode.int
        |> req "bankAccountId" Decode.int
        |> req "bankAccountName" Decode.string
        |> req "bankAccountNameNb" Decode.string
        |> req "filename" Decode.string
        |> req "status" Decode.string
        |> req "uploadedBy" Decode.string
        |> req "uploadedAt" posixDecoder
        |> req "mapping" mappingDecoder
        |> req "rowCount" Decode.int
        |> req "newCount" Decode.int
        |> req "duplicateCount" Decode.int
        |> req "errorCount" Decode.int
        |> req "fromDate" Decode.string
        |> req "toDate" Decode.string
        |> req "rows" (Decode.list rowDecoder)
        |> req "problems" (Decode.list rowDecoder)
        |> req "exactCount" Decode.int
        |> req "accepted" (Decode.nullable (Decode.field "count" Decode.int))
        |> req "rules" (Decode.nullable (Decode.field "count" Decode.int) |> Decode.map (Maybe.withDefault 0))


{-| The body of `PUT /api/bank/imports/:id/mapping`. With `guess` the server reads the
columns, the date format and the decimal mark anew from the file as these settings read it.
-}
encodeMapping : Bool -> Mapping -> Encode.Value
encodeMapping guess m =
    Encode.object
        [ ( "encoding", Encode.string m.encoding )
        , ( "separator", Encode.string m.separator )
        , ( "headerRow", Encode.int m.headerRow )
        , ( "dateFormat", Encode.string m.dateFormat )
        , ( "decimal", Encode.string m.decimal )
        , ( "date", Encode.string m.date )
        , ( "text", Encode.string m.text )
        , ( "amount", Encode.string m.amount )
        , ( "in", Encode.string m.inColumn )
        , ( "out", Encode.string m.outColumn )
        , ( "reference", Encode.string m.reference )
        , ( "kid", Encode.string m.kid )
        , ( "counterparty", Encode.string m.counterparty )
        , ( "guess", Encode.bool guess )
        ]
