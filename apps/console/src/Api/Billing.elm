module Api.Billing exposing
    ( Buyer
    , CreditNote
    , Detail
    , EstimateLine
    , FirstInvoice
    , Invoice
    , Line
    , Next(..)
    , Payment
    , Pending
    , Preview
    , Seller
    , Subscription
    , SubscriptionChange
    , Total
    , Upcoming
    , answerDecoder
    , currencies
    , detailDecoder
    , detailPath
    , estimateDecoder
    , invoiceDecoder
    , listParams
    , previewDecoder
    , statuses
    , subscriptionDecoder
    , totalDecoder
    , unitPrice
    , upcomingDecoder
    )

{-| Invoices, the subscription and the upcoming invoice (S19): the row and the detail, their
decoders (money in minor units, days as `Klar.Date`), and the mapping of the filter bar's rule to
the server's one-parameter-per-filter query (COMMON 1.12). The list answer carries `totals`, one
line per currency, which the page shows above the table.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time



-- THE ROW


type alias Invoice =
    { id : Int
    , number : String
    , tenantId : Int
    , tenantName : String
    , tenantSlug : String
    , kind : String
    , reason : String
    , status : String
    , currency : Money.Currency
    , net : Money
    , vat : Money
    , total : Money
    , remaining : Money
    , issuedOn : Date
    , dueOn : Date
    , periodStart : Date
    , periodEnd : Date
    , paidAt : Maybe Time.Posix
    , dunningStep : Int
    , overdue : Bool
    }


{-| One line of the totals above the list: what the matching invoices add up to in one currency.
-}
type alias Total =
    { net : Money
    , total : Money
    , remaining : Money
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap value fn =
    Decode.map2 (|>) value fn


day : Decoder Date
day =
    Json.day


currencyDecoder : Decoder Money.Currency
currencyDecoder =
    Decode.string
        |> Decode.andThen
            (\code ->
                case Money.currency code of
                    Just currency ->
                        Decode.succeed currency

                    Nothing ->
                        Decode.fail ("not a currency: " ++ code)
            )


{-| An amount in the minor units of the row's currency.
-}
amount : Money.Currency -> String -> Decoder Money
amount currency name =
    Decode.field name (Money.minorDecoder currency)


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    Decode.field "currency" currencyDecoder
        |> Decode.andThen
            (\currency ->
                Decode.succeed (Invoice |> (\make id number tenantId tenantName tenantSlug kind reason status -> make id number tenantId tenantName tenantSlug kind reason status currency))
                    |> andMap (Decode.field "id" Decode.int)
                    |> andMap (Decode.field "number" Decode.string)
                    |> andMap (Decode.field "tenantId" Decode.int)
                    |> andMap (Decode.field "tenantName" Decode.string)
                    |> andMap (Decode.field "tenantSlug" Decode.string)
                    |> andMap (Decode.field "kind" Decode.string)
                    |> andMap (Decode.field "reason" Decode.string)
                    |> andMap (Decode.field "status" Decode.string)
                    |> andMap (amount currency "netMinor")
                    |> andMap (amount currency "vatMinor")
                    |> andMap (amount currency "totalMinor")
                    |> andMap (amount currency "remainingMinor")
                    |> andMap (Decode.field "issuedOn" day)
                    |> andMap (Decode.field "dueOn" day)
                    |> andMap (Decode.field "periodStart" day)
                    |> andMap (Decode.field "periodEnd" day)
                    |> andMap (Decode.field "paidAt" (Decode.nullable Json.moment))
                    |> andMap (Decode.field "dunningStep" Decode.int)
                    |> andMap (Decode.field "overdue" Decode.bool)
            )


totalDecoder : Decoder Total
totalDecoder =
    Decode.field "currency" currencyDecoder
        |> Decode.andThen
            (\currency ->
                Decode.map3 Total
                    (amount currency "netMinor")
                    (amount currency "totalMinor")
                    (amount currency "remainingMinor")
            )


{-| The list answer: the rows and the page's count (as every list) and the totals per currency.
-}
answerDecoder : Decoder ( ServerList.Answer Invoice, List Total )
answerDecoder =
    Decode.map2 Tuple.pair
        (KlarApi.pageDecoder invoiceDecoder)
        (Decode.oneOf [ Decode.field "totals" (Decode.list totalDecoder), Decode.succeed [] ])



-- THE DETAIL


type alias Line =
    { id : Int
    , kind : String
    , metric : String
    , description : String
    , quantity : Int
    , unitPriceMicro : Int
    , amount : Money
    , periodStart : Date
    , periodEnd : Date
    }


type alias Payment =
    { id : Int
    , at : Time.Posix
    , amount : Money
    , status : String
    , method : String
    , failureCode : String
    }


type alias CreditNote =
    { id : Int
    , number : String
    , total : Money
    , issuedOn : Date
    }


type alias Seller =
    { name : String
    , address : String
    , orgNumber : String
    }


type alias Buyer =
    { name : String
    , addressLine : String
    , postalCode : String
    , city : String
    , country : String
    , orgNumber : String
    , vatId : String
    }


type alias Detail =
    { invoice : Invoice
    , subscriptionId : Int
    , creditsInvoiceId : Maybe Int
    , creditsNumber : String
    , vatRateBp : Int
    , balanceApplied : Money
    , paid : Money
    , credited : Money
    , vatNote : String
    , language : String
    , nextRetryOn : Maybe Date
    , lines : List Line
    , payments : List Payment
    , creditNotes : List CreditNote
    , seller : Seller
    , buyer : Buyer
    , paymentReference : String
    , paymentTermsDays : Int
    }


lineDecoder : Money.Currency -> Decoder Line
lineDecoder currency =
    Decode.succeed Line
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.field "kind" Decode.string)
        |> andMap (Decode.field "metric" Decode.string)
        |> andMap (Decode.field "description" Decode.string)
        |> andMap (Decode.field "quantity" Decode.int)
        |> andMap (Decode.field "unitPriceMicro" Decode.int)
        |> andMap (amount currency "amountMinor")
        |> andMap (Decode.field "periodStart" day)
        |> andMap (Decode.field "periodEnd" day)


paymentDecoder : Money.Currency -> Decoder Payment
paymentDecoder currency =
    Decode.succeed Payment
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.field "at" Json.momentOr)
        |> andMap (amount currency "amountMinor")
        |> andMap (Decode.field "status" Decode.string)
        |> andMap (Decode.field "method" Decode.string)
        |> andMap (Decode.field "failureCode" Decode.string)


creditNoteDecoder : Money.Currency -> Decoder CreditNote
creditNoteDecoder currency =
    Decode.succeed CreditNote
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.field "number" Decode.string)
        |> andMap (amount currency "totalMinor")
        |> andMap (Decode.field "issuedOn" day)


detailDecoder : Decoder Detail
detailDecoder =
    invoiceDecoder
        |> Decode.andThen
            (\invoice ->
                let
                    currency =
                        invoice.currency
                in
                Decode.succeed (Detail invoice)
                    |> andMap (Decode.field "subscriptionId" Decode.int)
                    |> andMap (Decode.field "creditsInvoiceId" (Decode.nullable Decode.int))
                    |> andMap (Decode.field "creditsNumber" Decode.string)
                    |> andMap (Decode.field "vatRateBp" Decode.int)
                    |> andMap (amount currency "balanceAppliedMinor")
                    |> andMap (amount currency "paidMinor")
                    |> andMap (amount currency "creditedMinor")
                    |> andMap (Decode.field "vatNote" Decode.string)
                    |> andMap (Decode.field "language" Decode.string)
                    |> andMap (Decode.field "nextRetryOn" (Decode.nullable day))
                    |> andMap (Decode.field "lines" (Decode.list (lineDecoder currency)))
                    |> andMap (Decode.field "payments" (Decode.list (paymentDecoder currency)))
                    |> andMap (Decode.field "creditNotes" (Decode.list (creditNoteDecoder currency)))
                    |> andMap (Decode.field "seller" sellerDecoder)
                    |> andMap (Decode.field "buyer" buyerDecoder)
                    |> andMap (Decode.field "paymentReference" Decode.string)
                    |> andMap (Decode.field "paymentTermsDays" Decode.int)
            )


sellerDecoder : Decoder Seller
sellerDecoder =
    Decode.map3 Seller
        (Decode.field "name" Decode.string)
        (Decode.field "address" Decode.string)
        (Decode.field "orgNumber" Decode.string)


buyerDecoder : Decoder Buyer
buyerDecoder =
    Decode.succeed Buyer
        |> andMap (Decode.field "name" Decode.string)
        |> andMap (Decode.field "addressLine" Decode.string)
        |> andMap (Decode.field "postalCode" Decode.string)
        |> andMap (Decode.field "city" Decode.string)
        |> andMap (Decode.field "country" Decode.string)
        |> andMap (Decode.field "orgNumber" Decode.string)
        |> andMap (Decode.field "vatId" Decode.string)


{-| The address of one invoice: the platform's, or the organisation's when a tenant is given
(the print route reads the second).
-}
detailPath : Maybe Int -> Int -> String
detailPath tenant id =
    case tenant of
        Just t ->
            "/api/tenants/" ++ String.fromInt t ++ "/invoices/" ++ String.fromInt id

        Nothing ->
            "/api/invoices/" ++ String.fromInt id



-- THE SUBSCRIPTION AND THE UPCOMING INVOICE


type alias Pending =
    { planKey : String
    , planName : String
    , seats : Int
    , interval : String
    , from : Date
    }


type alias SubscriptionChange =
    { id : Int
    , at : Time.Posix
    , kind : String
    , fromPlan : String
    , toPlan : String
    , fromSeats : Int
    , toSeats : Int
    , fromInterval : String
    , toInterval : String
    , userName : String
    }


type alias Subscription =
    { id : Int
    , planKey : String
    , planName : String
    , interval : String
    , currency : Money.Currency
    , seats : Int
    , status : String
    , periodStart : Date
    , periodEnd : Date
    , cancelAtPeriodEnd : Bool
    , pending : Maybe Pending
    , customPrice : Maybe Money
    , price : Money
    , paymentMethod : String
    , cardLast4 : String
    , paymentSim : String
    , creditBalance : Money
    , changes : List SubscriptionChange
    }


subscriptionDecoder : Decoder Subscription
subscriptionDecoder =
    Decode.field "currency" currencyDecoder
        |> Decode.andThen
            (\currency ->
                Decode.succeed (Subscription |> (\make id planKey planName interval -> make id planKey planName interval currency))
                    |> andMap (Decode.field "id" Decode.int)
                    |> andMap (Decode.field "planKey" Decode.string)
                    |> andMap (Decode.field "planName" Decode.string)
                    |> andMap (Decode.field "interval" Decode.string)
                    |> andMap (Decode.field "seats" Decode.int)
                    |> andMap (Decode.field "status" Decode.string)
                    |> andMap (Decode.field "periodStart" day)
                    |> andMap (Decode.field "periodEnd" day)
                    |> andMap (Decode.field "cancelAtPeriodEnd" Decode.bool)
                    |> andMap (Decode.field "pending" (Decode.nullable pendingDecoder))
                    |> andMap (Decode.field "customPriceMinor" (Decode.nullable (Money.minorDecoder currency)))
                    |> andMap (amount currency "priceMinor")
                    |> andMap (Decode.field "paymentMethod" Decode.string)
                    |> andMap (Decode.field "cardLast4" Decode.string)
                    |> andMap (Decode.field "paymentSim" Decode.string)
                    |> andMap (amount currency "creditBalanceMinor")
                    |> andMap (Decode.field "changes" (Decode.list changeDecoder))
            )


pendingDecoder : Decoder Pending
pendingDecoder =
    Decode.succeed Pending
        |> andMap (Decode.field "planKey" Decode.string)
        |> andMap (Decode.field "planName" Decode.string)
        |> andMap (Decode.field "seats" Decode.int)
        |> andMap (Decode.field "interval" Decode.string)
        |> andMap (Decode.field "from" day)


changeDecoder : Decoder SubscriptionChange
changeDecoder =
    Decode.succeed SubscriptionChange
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.field "at" Json.momentOr)
        |> andMap (Decode.field "kind" Decode.string)
        |> andMap (Decode.field "fromPlan" Decode.string)
        |> andMap (Decode.field "toPlan" Decode.string)
        |> andMap (Decode.field "fromSeats" Decode.int)
        |> andMap (Decode.field "toSeats" Decode.int)
        |> andMap (Decode.field "fromInterval" Decode.string)
        |> andMap (Decode.field "toInterval" Decode.string)
        |> andMap (Decode.field "userName" Decode.string)


{-| A line of an invoice that has not been issued yet (the upcoming invoice, the first-invoice
estimate): the same fields as a stored line, without the id.
-}
type alias EstimateLine =
    { kind : String
    , metric : String
    , description : String
    , quantity : Int
    , unitPriceMicro : Int
    , amount : Money
    }


estimateLineDecoder : Money.Currency -> Decoder EstimateLine
estimateLineDecoder currency =
    Decode.succeed EstimateLine
        |> andMap (Decode.field "kind" Decode.string)
        |> andMap (Decode.field "metric" Decode.string)
        |> andMap (Decode.field "description" Decode.string)
        |> andMap (Decode.field "quantity" Decode.int)
        |> andMap (Decode.field "unitPriceMicro" Decode.int)
        |> andMap (amount currency "amountMinor")


{-| What comes at the end of the period: an invoice, or none because the subscription ends that day
or because a trial without a payment method moves to the free plan.
-}
type Next
    = NextInvoice Upcoming
    | SubscriptionEnds Date
    | MovesToFree Date


type alias Upcoming =
    { periodStart : Date
    , periodEnd : Date
    , issueOn : Date
    , currency : Money.Currency
    , lines : List EstimateLine
    , net : Money
    , vatRateBp : Int
    , vat : Money
    , total : Money
    , balanceApplied : Money
    , due : Money
    , vatNote : String
    , language : String
    }


upcomingDecoder : Decoder Next
upcomingDecoder =
    Decode.oneOf
        [ Decode.field "none" Decode.string
            |> Decode.andThen
                (\reason ->
                    Decode.field "on" day
                        |> Decode.map
                            (if reason == "free" then
                                MovesToFree

                             else
                                SubscriptionEnds
                            )
                )
        , Decode.map NextInvoice invoiceToComeDecoder
        ]


invoiceToComeDecoder : Decoder Upcoming
invoiceToComeDecoder =
    Decode.field "currency" currencyDecoder
        |> Decode.andThen
            (\currency ->
                Decode.succeed (Upcoming |> (\make a b c -> make a b c currency))
                    |> andMap (Decode.field "periodStart" day)
                    |> andMap (Decode.field "periodEnd" day)
                    |> andMap (Decode.field "issueOn" day)
                    |> andMap (Decode.field "lines" (Decode.list (estimateLineDecoder currency)))
                    |> andMap (amount currency "netMinor")
                    |> andMap (Decode.field "vatRateBp" Decode.int)
                    |> andMap (amount currency "vatMinor")
                    |> andMap (amount currency "totalMinor")
                    |> andMap (amount currency "balanceAppliedMinor")
                    |> andMap (amount currency "dueMinor")
                    |> andMap (Decode.field "vatNote" Decode.string)
                    |> andMap (Decode.field "language" Decode.string)
            )


{-| A unit price in millionths of the currency's unit, written like the amount beside it: two decimals,
and more only when the price has them (an API request may cost 0.0004).
-}
unitPrice : Locale -> Money.Currency -> Int -> String
unitPrice locale currency micro =
    let
        needed decimals =
            if decimals >= 6 || modBy (10 ^ (6 - decimals)) micro == 0 then
                decimals

            else
                needed (decimals + 1)

        number =
            Format.decimal locale (needed (Money.decimals currency)) (toFloat (abs micro) / 1000000)

        sign =
            if micro < 0 then
                "−"

            else
                ""
    in
    -- the code and not the symbol, as Money.toString writes the amount beside it
    Locale.pick locale
        { nb = sign ++ number ++ "\u{00A0}" ++ Money.currencyCode currency
        , en = sign ++ Money.currencyCode currency ++ "\u{00A0}" ++ number
        }


{-| The first invoice of a new organisation, as the wizard's Review step shows it.
-}
type alias FirstInvoice =
    { currency : Money.Currency
    , net : Money
    , vatRateBp : Int
    , vat : Money
    , total : Money
    , lines : List EstimateLine
    , vatNote : String
    }


estimateDecoder : Decoder FirstInvoice
estimateDecoder =
    Decode.field "firstInvoice"
        (Decode.field "currency" currencyDecoder
            |> Decode.andThen
                (\currency ->
                    Decode.succeed (FirstInvoice currency)
                        |> andMap (amount currency "netMinor")
                        |> andMap (Decode.field "vatRateBp" Decode.int)
                        |> andMap (amount currency "vatMinor")
                        |> andMap (amount currency "totalMinor")
                        |> andMap (Decode.field "lines" (Decode.list (estimateLineDecoder currency)))
                        |> andMap (Decode.field "vatNote" Decode.string)
                )
        )


{-| What a plan change would cost and when it applies (`POST T/subscription/preview-change`): the
server prices it with the same function that books it, and the write must confirm `effect` and
`total`.
-}
type alias Preview =
    { effect : String
    , effectiveOn : Date
    , currency : Money.Currency
    , planKey : String
    , planName : String
    , interval : String
    , seats : Int
    , oldPrice : Money
    , newPrice : Money
    , lines : List EstimateLine
    , net : Money
    , vatRateBp : Int
    , vat : Money
    , total : Money
    , vatNote : String
    , usage : Money
    }


previewDecoder : Decoder Preview
previewDecoder =
    Decode.field "currency" currencyDecoder
        |> Decode.andThen
            (\currency ->
                Decode.succeed (Preview |> (\make effect effectiveOn -> make effect effectiveOn currency))
                    |> andMap (Decode.field "effect" Decode.string)
                    |> andMap (Decode.field "effectiveOn" day)
                    |> andMap (Decode.field "planKey" Decode.string)
                    |> andMap (Decode.field "planName" Decode.string)
                    |> andMap (Decode.field "interval" Decode.string)
                    |> andMap (Decode.field "seats" Decode.int)
                    |> andMap (amount currency "oldPriceMinor")
                    |> andMap (amount currency "newPriceMinor")
                    |> andMap (Decode.field "lines" (Decode.list (estimateLineDecoder currency)))
                    |> andMap (amount currency "netMinor")
                    |> andMap (Decode.field "vatRateBp" Decode.int)
                    |> andMap (amount currency "vatMinor")
                    |> andMap (amount currency "totalMinor")
                    |> andMap (Decode.field "vatNote" Decode.string)
                    |> andMap (amount currency "usageMinor")
            )



-- THE FILTERS


statuses : List String
statuses =
    [ "draft", "open", "paid", "void", "uncollectible" ]


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "DKK", "GBP" ]


{-| The query parameters of a request's rule: `status` and `currency` as comma-separated
values, `overdue=true`, and `from` and `to` on the issue date.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.concat
        [ List.filterMap (choice fields request.rule) [ "tenant", "status", "currency", "dunning" ]
        , overdue fields request.rule
        , dates fields request.rule
        ]


choice : List (Rule.Field row) -> Rule.Rule -> String -> Maybe ( String, String )
choice fields rule name =
    Rule.valuesOf fields name rule
        |> Maybe.andThen
            (\values ->
                if List.isEmpty values then
                    Nothing

                else
                    Just ( name, String.join "," values )
            )


overdue : List (Rule.Field row) -> Rule.Rule -> List ( String, String )
overdue fields rule =
    case Rule.valuesOf fields "overdue" rule of
        Just [ "true" ] ->
            [ ( "overdue", "true" ) ]

        _ ->
            []


dates : List (Rule.Field row) -> Rule.Rule -> List ( String, String )
dates fields rule =
    case Rule.settled fields rule of
        Rule.GroupRule group ->
            if group.combinator == Rule.All && not group.negated then
                List.filterMap dateCondition group.children

            else
                []

        Rule.ConditionRule _ ->
            []


dateCondition : Rule.Rule -> Maybe ( String, String )
dateCondition node =
    case node of
        Rule.ConditionRule c ->
            case ( c.field, c.operator, c.values ) of
                ( "issued", Rule.OnOrAfter, [ value ] ) ->
                    Just ( "from", value )

                ( "issued", Rule.OnOrBefore, [ value ] ) ->
                    Just ( "to", value )

                _ ->
                    Nothing

        Rule.GroupRule _ ->
            Nothing
