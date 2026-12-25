module Api.Bills exposing (Bill, BulkSummary, Line, Meta, Payment, Seat, Step, Summary, VatCode, billDecoder, bulkDecoder, metaDecoder, summaryDecoder)

{-| A supplier bill as the server sends it (S26): the row of the list and the record of the page,
and the accounts and VAT codes a bill line may use (from `/api/meta`). The rows of a list have no
steps, payments or trail; only the page asks for them.
-}

import Api.Journal exposing (Audit, auditDecoder)
import Api.Json exposing (andMap, nokMoney, optional, req)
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


{-| One person of an approval step: whoever decided it, or everybody who may.
-}
type alias Seat =
    { userId : Int
    , name : String
    , decision : String
    , comment : String
    , decidedAt : String
    }


type alias Step =
    { step : Int
    , seats : List Seat
    }


type alias Payment =
    { id : Int
    , date : String
    , amount : Money
    , entryId : Int
    , entryNumber : String
    , reversed : Bool
    , createdBy : String
    , fromBank : Bool
    }


{-| `status` is `paid` when the payments cover an approved bill. `block` is why the person signed in
may not decide the bill now (a code), empty when they may.
-}
type alias Bill =
    { id : Int
    , number : String
    , supplierId : Int
    , supplierName : String
    , supplierRef : String
    , billDate : String
    , dueDate : String
    , memo : String
    , memoNb : String
    , net : Money
    , vat : Money
    , gross : Money
    , status : String
    , enteredBy : Int
    , entryId : Maybe Int
    , revision : Int
    , kid : String
    , paid : Money
    , outstanding : Money
    , overdue : Bool
    , pendingStep : Int
    , lines : List Line
    , enteredByName : String
    , entryNumber : String
    , steps : List Step
    , block : String
    , payments : List Payment
    , run : Maybe { id : Int, number : String, payDate : String }
    , trail : List Audit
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
        |> optional "memoNb" Decode.string ""
        |> andMap (nokMoney "net")
        |> andMap (nokMoney "vat")
        |> andMap (nokMoney "gross")
        |> req "status" Decode.string
        |> req "enteredBy" Decode.int
        |> andMap (Decode.field "entryId" (Decode.nullable Decode.int))
        |> req "version" Decode.int
        |> req "kid" Decode.string
        |> andMap (nokMoney "paid")
        |> andMap (nokMoney "outstanding")
        |> req "overdue" Decode.bool
        |> req "pendingStep" Decode.int
        |> orElse "lines" (Decode.list lineDecoder |> Decode.map (List.indexedMap (\i l -> { l | index = i }))) []
        |> orElse "enteredByName" Decode.string ""
        |> orElse "entryNumber" Decode.string ""
        |> orElse "steps" (Decode.list stepDecoder) []
        |> orElse "block" Decode.string ""
        |> orElse "payments" (Decode.list paymentDecoder) []
        |> orElse "run" (Decode.nullable runDecoder) Nothing
        |> orElse "trail" (Decode.list auditDecoder) []


{-| A field only the bill's page is sent: a missing one is the fallback, a wrong one is an error.
-}
orElse : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
orElse name decoder fallback =
    andMap
        (Decode.maybe (Decode.field name Decode.value)
            |> Decode.andThen
                (\found ->
                    if found == Nothing then
                        Decode.succeed fallback

                    else
                        Decode.field name decoder
                )
        )


runDecoder : Decoder { id : Int, number : String, payDate : String }
runDecoder =
    Decode.map3 (\id number payDate -> { id = id, number = number, payDate = payDate })
        (Decode.field "id" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.field "payDate" Decode.string)


stepDecoder : Decoder Step
stepDecoder =
    Decode.map2 Step
        (Decode.field "step" Decode.int)
        (Decode.field "seats"
            (Decode.list
                (Decode.map5 Seat
                    (Decode.field "userId" Decode.int)
                    (Decode.field "name" Decode.string)
                    (Decode.field "decision" Decode.string)
                    (Decode.field "comment" Decode.string)
                    (Decode.field "decidedAt" Decode.string)
                )
            )
        )


paymentDecoder : Decoder Payment
paymentDecoder =
    Decode.succeed Payment
        |> req "id" Decode.int
        |> req "date" Decode.string
        |> andMap (nokMoney "amount")
        |> req "entryId" Decode.int
        |> req "entryNumber" Decode.string
        |> req "reversed" Decode.bool
        |> req "createdBy" Decode.string
        |> req "fromBank" Decode.bool


{-| The four tiles of the bills page.
-}
type alias Summary =
    { mine : Int
    , mineGross : Money
    , owedCount : Int
    , owed : Money
    , overdueCount : Int
    , overdue : Money
    , weekCount : Int
    , week : Money
    }


summaryDecoder : Decoder Summary
summaryDecoder =
    let
        of_ name decoder =
            andMap (Decode.at [ "payables", name ] decoder)

        nok name =
            andMap (Decode.field "payables" (nokMoney name))
    in
    Decode.succeed Summary
        |> req "mine" Decode.int
        |> andMap (nokMoney "mineGross")
        |> of_ "count" Decode.int
        |> nok "total"
        |> of_ "overdueCount" Decode.int
        |> nok "overdue"
        |> of_ "weekCount" Decode.int
        |> nok "week"


{-| What "approve selected" did, per bill.
-}
type alias BulkSummary =
    { approved : Int
    , refused : Int
    , results : List { number : String, ok : Bool, message : String }
    }


bulkDecoder : Decoder BulkSummary
bulkDecoder =
    Decode.map3 BulkSummary
        (Decode.field "approved" Decode.int)
        (Decode.field "refused" Decode.int)
        (Decode.field "results"
            (Decode.list
                (Decode.map3 (\number ok message -> { number = number, ok = ok, message = message })
                    (Decode.field "number" Decode.string)
                    (Decode.field "ok" Decode.bool)
                    (Decode.field "message" Decode.string)
                )
            )
        )


type alias VatCode =
    { code : String
    , name : String
    , nameNb : String
    }


{-| What a bill line chooses from: postable expense accounts, and the input and reverse-charge VAT codes.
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
                (Decode.map2 (\direction active -> (direction == "input" || direction == "reverse") && active)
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
