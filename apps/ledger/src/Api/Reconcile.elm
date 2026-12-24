module Api.Reconcile exposing
    ( Accepted
    , Detail
    , Exact
    , Line
    , MatchRow
    , Part(..)
    , SugInvoice
    , Suggestion
    , acceptedDecoder
    , detailDecoder
    , encodeAccept
    , encodeMatch
    , encodeVersion
    , exactDecoder
    , lineDecoder
    , linesDecoder
    , suggestionsDecoder
    )

{-| What the reconciliation workbench reads and sends: the bank lines with their best
suggestion, the scored suggestions of one line, and the answer of a match.
-}

import Api.Json exposing (andMap, moneyIn, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Money exposing (Money)


type alias Line =
    { id : Int
    , date : String
    , description : String
    , reference : String
    , kid : String
    , counterparty : String
    , amount : Money
    , currency : String
    , status : String
    , version : Int
    , matchedBy : String
    , bestBadge : String
    , bestScore : Int
    , bestCount : Int
    , bankAccountId : Int
    }


type alias MatchRow =
    { kind : String
    , amount : Money
    , invoiceNumber : String
    , customerName : String
    , entryNumber : String
    , billNumber : String
    , supplierName : String
    , createdBy : String
    }


type alias Detail =
    { line : Line
    , matchedAt : String
    , matches : List MatchRow
    }


type alias SugInvoice =
    { id : Int
    , number : String
    , customerName : String
    , dueDate : String
    , outstanding : Money
    , apply : Money
    , invoiceCurrency : String
    }


type alias Suggestion =
    { score : Int
    , kind : String
    , badge : String
    , invoices : List SugInvoice
    , entryId : Int
    , entryNumber : String
    , entryDate : String
    , entryMemo : String
    , difference : Money
    , acceptable : Bool
    , otherLineId : Int
    , otherDate : String
    , otherText : String
    , otherAccount : String
    , impliedRatePpm : Int
    , billId : Int
    , billNumber : String
    , supplierName : String
    , supplierRef : String
    , billDue : String
    , ruleId : Int
    , ruleName : String
    , accountCode : String
    , vatCode : String
    }


type alias Exact =
    { count : Int, sum : Money }


type alias Accepted =
    { batchId : Int, count : Int, sum : Money }


{-| One thing a line settles: a payment on an invoice or a bill, or an entry that is already in the ledger.
-}
type Part
    = Pay Int Int
    | PayBill Int Int
    | Link Int Int
    | Transfer Int Int
    | ToAccount { code : String, vat : String, memo : String, rule : Int } Int
    | ToInvoice String Int
    | Advance Int Int


lineDecoder : Decoder Line
lineDecoder =
    Decode.succeed Line
        |> req "id" Decode.int
        |> req "date" Decode.string
        |> req "description" Decode.string
        |> req "reference" Decode.string
        |> req "kid" Decode.string
        |> req "counterparty" Decode.string
        |> andMap (moneyIn "currency" "amount")
        |> req "currency" Decode.string
        |> req "status" Decode.string
        |> req "version" Decode.int
        |> req "matchedBy" Decode.string
        |> optional "bestBadge" Decode.string ""
        |> optional "bestScore" Decode.int 0
        |> optional "bestCount" Decode.int 0
        |> req "bankAccountId" Decode.int


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder fallback =
    andMap (Decode.oneOf [ Decode.field name decoder, Decode.succeed fallback ])


linesDecoder : Decoder ( List Line, Int )
linesDecoder =
    Api.Json.itemsDecoder lineDecoder


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map3 Detail
        lineDecoder
        (Decode.field "matchedAt" Decode.string)
        (Decode.field "matches" (Decode.list matchDecoder))


matchDecoder : Decoder MatchRow
matchDecoder =
    Decode.succeed MatchRow
        |> req "kind" Decode.string
        |> andMap (nokMoney "amount")
        |> req "invoiceNumber" Decode.string
        |> req "customerName" Decode.string
        |> req "entryNumber" Decode.string
        |> req "billNumber" Decode.string
        |> req "supplierName" Decode.string
        |> req "createdBy" Decode.string


suggestionsDecoder : Decoder (List Suggestion)
suggestionsDecoder =
    Api.Json.listDecoder suggestionDecoder


suggestionDecoder : Decoder Suggestion
suggestionDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\currency ->
                Decode.succeed Suggestion
                    |> req "score" Decode.int
                    |> req "kind" Decode.string
                    |> req "badge" Decode.string
                    |> req "invoices" (Decode.list (sugInvoiceDecoder currency))
                    |> req "entryId" Decode.int
                    |> req "entryNumber" Decode.string
                    |> req "entryDate" Decode.string
                    |> req "entryMemo" Decode.string
                    |> andMap (moneyIn "currency" "difference")
                    |> req "acceptable" Decode.bool
                    |> optional "otherLineId" Decode.int 0
                    |> optional "otherDate" Decode.string ""
                    |> optional "otherText" Decode.string ""
                    |> optional "otherAccount" Decode.string ""
                    |> optional "impliedRatePpm" Decode.int 0
                    |> optional "billId" Decode.int 0
                    |> optional "billNumber" Decode.string ""
                    |> optional "supplierName" Decode.string ""
                    |> optional "supplierRef" Decode.string ""
                    |> optional "billDue" Decode.string ""
                    |> optional "ruleId" Decode.int 0
                    |> optional "ruleName" Decode.string ""
                    |> optional "accountCode" Decode.string ""
                    |> optional "vatCode" Decode.string ""
            )


sugInvoiceDecoder : String -> Decoder SugInvoice
sugInvoiceDecoder currency =
    Decode.oneOf [ Decode.field "invoiceCurrency" Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\own ->
                let
                    c =
                        if String.isEmpty own then
                            currency

                        else
                            own
                in
                Decode.succeed SugInvoice
                    |> req "id" Decode.int
                    |> req "number" Decode.string
                    |> req "customerName" Decode.string
                    |> req "dueDate" Decode.string
                    |> andMap (amountIn c "outstanding")
                    |> andMap (amountIn c "apply")
                    |> andMap (Decode.succeed own)
            )


amountIn : String -> String -> Decoder Money
amountIn currency name =
    Decode.field name Decode.int
        |> Decode.andThen
            (\minor ->
                case Klar.Money.currency currency |> Maybe.andThen (\c -> Klar.Money.fromMinor c minor) of
                    Just money ->
                        Decode.succeed money

                    Nothing ->
                        Decode.fail "not an amount"
            )


exactDecoder : Decoder Exact
exactDecoder =
    Decode.map2 Exact (Decode.field "count" Decode.int) (nokMoney "sum")


acceptedDecoder : Decoder Accepted
acceptedDecoder =
    Decode.map3 Accepted (Decode.field "batchId" Decode.int) (Decode.field "count" Decode.int) (nokMoney "sum")


{-| The body of a match: the version the person saw and the parts.
-}
encodeMatch : Int -> List Part -> Encode.Value
encodeMatch version parts =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "parts", Encode.list encodePart parts )
        ]


encodePart : Part -> Encode.Value
encodePart part =
    case part of
        Pay invoiceId amount ->
            Encode.object [ ( "kind", Encode.string "payment" ), ( "invoiceId", Encode.int invoiceId ), ( "amount", Encode.int amount ) ]

        PayBill billId amount ->
            Encode.object [ ( "kind", Encode.string "bill_payment" ), ( "billId", Encode.int billId ), ( "amount", Encode.int amount ) ]

        Link entryId amount ->
            Encode.object [ ( "kind", Encode.string "existing" ), ( "entryId", Encode.int entryId ), ( "amount", Encode.int amount ) ]

        Transfer other amount ->
            Encode.object [ ( "kind", Encode.string "transfer" ), ( "otherLineId", Encode.int other ), ( "amount", Encode.int amount ) ]

        ToAccount target amount ->
            Encode.object
                [ ( "kind", Encode.string "entry" )
                , ( "accountCode", Encode.string target.code )
                , ( "vatCode", Encode.string target.vat )
                , ( "memo", Encode.string target.memo )
                , ( "ruleId", Encode.int target.rule )
                , ( "amount", Encode.int amount )
                ]

        ToInvoice number amount ->
            Encode.object [ ( "kind", Encode.string "payment" ), ( "invoiceNumber", Encode.string number ), ( "amount", Encode.int amount ) ]

        Advance customer amount ->
            Encode.object [ ( "kind", Encode.string "advance" ), ( "customerId", Encode.int customer ), ( "amount", Encode.int amount ) ]


encodeVersion : Int -> Encode.Value
encodeVersion version =
    Encode.object [ ( "version", Encode.int version ) ]


encodeAccept : Int -> Encode.Value
encodeAccept account =
    Encode.object [ ( "bankAccountId", Encode.int account ) ]
