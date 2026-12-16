module Api.Statements exposing
    ( BalanceSheet
    , ProfitLoss
    , Row
    , Totals
    , Trial
    , TrialRow
    , balanceSheetDecoder
    , profitLossDecoder
    , trialDecoder
    )

{-| What the three statements read (S19): the trial balance, profit and loss and the balance sheet.
Every amount is NOK minor units; a row carries both names and the page picks one.
-}

import Api.Json exposing (nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias TrialRow =
    { accountId : Int
    , code : String
    , name : String
    , nameNb : String
    , kind : String
    , opening : Money
    , debit : Money
    , credit : Money
    , closing : Money
    }


type alias Trial =
    { from : String
    , to : String
    , rows : List TrialRow
    , debit : Money
    , credit : Money
    , balanced : Bool
    , difference : Money
    }


{-| One account of profit and loss or of the balance sheet; `compare` is the amount of the
comparison range, zero without one.
-}
type alias Row =
    { accountId : Int
    , code : String
    , name : String
    , nameNb : String
    , section : String
    , amount : Money
    , compare : Money
    }


type alias Totals =
    { revenue : Money
    , goods : Money
    , grossProfit : Money
    , payroll : Money
    , other : Money
    , operatingResult : Money
    , financial : Money
    , result : Money
    }


type alias ProfitLoss =
    { from : String
    , to : String
    , rows : List Row
    , compared : Bool
    , compareFrom : String
    , compareTo : String
    , totals : Totals
    , compareTotals : Totals
    }


type alias BalanceSheet =
    { at : String
    , rows : List Row
    , compared : Bool
    , compareAt : String
    , retainedPrior : Money
    , resultYear : Money
    , compareRetainedPrior : Money
    , compareResultYear : Money
    , assets : Money
    , liabilities : Money
    , equity : Money
    , compareAssets : Money
    , compareLiabilities : Money
    , compareEquity : Money
    , balanced : Bool
    , difference : Money
    }


trialRowDecoder : Decoder TrialRow
trialRowDecoder =
    Decode.succeed TrialRow
        |> req "accountId" Decode.int
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "kind" Decode.string
        |> nokField "opening"
        |> nokField "debit"
        |> nokField "credit"
        |> nokField "closing"


nokField : String -> Decoder (Money -> b) -> Decoder b
nokField name =
    Api.Json.andMap (nokMoney name)


trialDecoder : Decoder Trial
trialDecoder =
    Decode.succeed Trial
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "rows" (Decode.list trialRowDecoder)
        |> nokField "debit"
        |> nokField "credit"
        |> req "balanced" Decode.bool
        |> nokField "difference"


rowDecoder : Decoder Row
rowDecoder =
    Decode.succeed Row
        |> req "accountId" Decode.int
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "section" Decode.string
        |> nokField "amount"
        |> nokField "compare"


totalsDecoder : Decoder Totals
totalsDecoder =
    Decode.succeed Totals
        |> nokField "revenue"
        |> nokField "goods"
        |> nokField "grossProfit"
        |> nokField "payroll"
        |> nokField "other"
        |> nokField "operatingResult"
        |> nokField "financial"
        |> nokField "result"


optionalString : String -> Decoder String
optionalString name =
    Decode.oneOf [ Decode.field name Decode.string, Decode.succeed "" ]


profitLossDecoder : Decoder ProfitLoss
profitLossDecoder =
    Decode.succeed ProfitLoss
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "rows" (Decode.list rowDecoder)
        |> req "compared" Decode.bool
        |> Api.Json.andMap (optionalString "compareFrom")
        |> Api.Json.andMap (optionalString "compareTo")
        |> req "totals" totalsDecoder
        |> req "compareTotals" totalsDecoder


balanceSheetDecoder : Decoder BalanceSheet
balanceSheetDecoder =
    Decode.succeed BalanceSheet
        |> req "at" Decode.string
        |> req "rows" (Decode.list rowDecoder)
        |> req "compared" Decode.bool
        |> Api.Json.andMap (optionalString "compareAt")
        |> nokField "retainedPrior"
        |> nokField "resultYear"
        |> nokField "compareRetainedPrior"
        |> nokField "compareResultYear"
        |> nokField "assets"
        |> nokField "liabilities"
        |> nokField "equity"
        |> nokField "compareAssets"
        |> nokField "compareLiabilities"
        |> nokField "compareEquity"
        |> req "balanced" Decode.bool
        |> nokField "difference"
