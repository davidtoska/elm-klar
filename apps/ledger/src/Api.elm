module Api exposing
    ( Account
    , Audit
    , AuditRow
    , Customer
    , Dashboard
    , Entry
    , EntryLine
    , EntryRow
    , Failure
    , Invoice
    , InvoiceLine
    , InvoiceRow
    , Keys
    , Payment
    , Period
    , Session
    , User
    , accountDecoder
    , answer
    , auditRowDecoder
    , currencies
    , customerDecoder
    , dashboardDecoder
    , entryDecoder
    , entryRowDecoder
    , fieldMessage
    , initKeys
    , invoiceDecoder
    , invoiceRowDecoder
    , itemsDecoder
    , listDecoder
    , listUrl
    , listUrlWith
    , moneyIn
    , nokMoney
    , periodDecoder
    , request
    , sessionDecoder
    , settleKey
    , submissionError
    , takeKey
    , toProblem
    , vatRates
    )

{-| The HTTP boundary: one place that sends requests, with an Idempotency-Key on every
change, and maps every transport failure to a `Failure` once.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date
import Klar.Form.Submission as Submission
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url.Builder


type alias User =
    { id : Int, email : String, name : String, role : String }


type alias Session =
    { user : User, permissions : List String }


type alias Account =
    { id : Int
    , code : String
    , name : String
    , kind : String
    , parentId : Maybe Int
    , parentName : String
    , postable : Bool
    , active : Bool
    , revision : Int
    , balance : Money
    , children : Int
    }


type alias EntryRow =
    { id : Int
    , number : String
    , date : String
    , memo : String
    , currency : String
    , total : Int
    , baseTotal : Money
    , lines : Int
    , status : String
    , source : String
    , createdBy : String
    }


type alias Audit =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , detail : String
    }


type alias EntryLine =
    { id : Int
    , accountId : Int
    , accountCode : String
    , accountName : String
    , debit : Money
    , credit : Money
    , memo : String
    }


type alias Entry =
    { id : Int
    , number : String
    , date : String
    , memo : String
    , currency : String
    , total : Money
    , baseTotal : Money
    , status : String
    , source : String
    , createdBy : String
    , period : String
    , ratePpm : Int
    , reversesId : Maybe Int
    , reversesNumber : String
    , reversedById : Maybe Int
    , reversedByNumber : String
    , lines : List EntryLine
    , trail : List Audit
    }


type alias Customer =
    { id : Int
    , number : String
    , name : String
    , email : String
    , country : String
    , currency : String
    , vatNo : String
    , paymentDays : Int
    , active : Bool
    , revision : Int
    , outstanding : Money
    , invoices : Int
    }


type alias InvoiceRow =
    { id : Int
    , number : String
    , kind : String
    , customerId : Int
    , customerName : String
    , issueDate : String
    , dueDate : String
    , currency : String
    , status : String
    , net : Money
    , vat : Money
    , gross : Money
    , paid : Money
    , outstanding : Money
    , overdue : Bool
    }


type alias InvoiceLine =
    { description : String
    , quantity : Int
    , unitPrice : Money
    , vatBp : Int
    , net : Money
    , vat : Money
    }


type alias Payment =
    { id : Int
    , date : String
    , amount : Money
    , by : String
    }


type alias Invoice =
    { row : InvoiceRow
    , ratePpm : Int
    , creditOf : Maybe Int
    , creditedBy : Maybe Int
    , entryId : Maybe Int
    , note : String
    , revision : Int
    , createdBy : String
    , lines : List InvoiceLine
    , payments : List Payment
    , trail : List Audit
    }


type alias Period =
    { id : Int
    , label : String
    , start : String
    , end : String
    , status : String
    , requestedBy : String
    , requestedAt : String
    , closedBy : String
    , closedAt : String
    , note : String
    , entries : Int
    , drafts : Int
    }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , detail : String
    }


{-| The dashboard figures, in NOK minor units; `aged` is the receivables by age.
-}
type alias Dashboard =
    { asOf : String
    , months : List { month : String, revenue : Money, expenses : Money }
    , aged : List { label : String, amount : Money }
    , cash : Money
    , receivables : Money
    , overdueCount : Int
    , overdueTotal : Money
    , openPeriods : Int
    , closingPeriods : Int
    , draftInvoices : Int
    , unmatchedBank : Int
    }


{-| What went wrong: the server's own error body when there is one.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    }


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "GBP", "DKK" ]


vatRates : List Int
vatRates =
    [ 0, 1200, 1500, 2500 ]


fieldMessage : String -> Failure -> Maybe String
fieldMessage name failure =
    Dict.get name failure.fields


{-| The 422 of a form becomes the Klar submission error with the server's field names; every
other failure is a transport problem.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 then
        Submission.Rejected
            (failure.fields
                |> Dict.toList
                |> List.map (\( field, message ) -> { field = field, message = message })
            )

    else
        Submission.Failed (toProblem failure)



-- IDEMPOTENCY KEYS


{-| The keys of one page: a seed that is unique to the page, a counter, and the key of a write
that has not been answered yet (a network failure or a timeout), which a retry sends again.
-}
type alias Keys =
    { seed : String, counter : Int, pending : Maybe String }


initKeys : String -> Keys
initKeys seed =
    { seed = seed, counter = 0, pending = Nothing }


takeKey : Keys -> ( String, Keys )
takeKey keys =
    case keys.pending of
        Just key ->
            ( key, keys )

        Nothing ->
            let
                key =
                    "ledger-" ++ keys.seed ++ "-" ++ String.fromInt keys.counter
            in
            ( key, { keys | counter = keys.counter + 1, pending = Just key } )


{-| Any answer from the server settles the key; a lost answer keeps it, so that the retry is the same write.
-}
settleKey : Result Failure a -> Keys -> Keys
settleKey result keys =
    case result of
        Err failure ->
            if failure.status <= 0 then
                keys

            else
                { keys | pending = Nothing }

        Ok _ ->
            { keys | pending = Nothing }



-- DECODERS


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


userDecoder : Decoder User
userDecoder =
    Decode.map4 User
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "role" Decode.string)


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.map2 Session
        (Decode.field "user" userDecoder)
        (Decode.field "permissions" (Decode.list Decode.string))


nokMoney : String -> Decoder Money
nokMoney name =
    Decode.field name (Money.minorDecoder Money.nok)


{-| An amount in the currency named by another field of the same object.
-}
moneyIn : String -> String -> Decoder Money
moneyIn currencyField name =
    Decode.field currencyField Decode.string
        |> Decode.andThen
            (\code ->
                Decode.field name (Money.minorDecoder (Money.currency code |> Maybe.withDefault Money.nok))
            )


req : String -> Decoder a -> Decoder (a -> b) -> Decoder b
req name decoder =
    andMap (Decode.field name decoder)


accountDecoder : Decoder Account
accountDecoder =
    Decode.succeed Account
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "kind" Decode.string
        |> req "parentId" (Decode.nullable Decode.int)
        |> req "parentName" Decode.string
        |> req "postable" Decode.bool
        |> req "active" Decode.bool
        |> req "revision" Decode.int
        |> andMap (nokMoney "balance")
        |> req "children" Decode.int


entryRowDecoder : Decoder EntryRow
entryRowDecoder =
    Decode.succeed EntryRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "date" Decode.string
        |> req "memo" Decode.string
        |> req "currency" Decode.string
        |> req "total" Decode.int
        |> andMap (nokMoney "baseTotal")
        |> req "lines" Decode.int
        |> req "status" Decode.string
        |> req "source" Decode.string
        |> req "createdBy" Decode.string


posixDecoder : Decoder Time.Posix
posixDecoder =
    Decode.string
        |> Decode.andThen
            (\text ->
                case Date.posixFromIso text of
                    Just posix ->
                        Decode.succeed posix

                    Nothing ->
                        Decode.fail ("Not a timestamp: " ++ text)
            )


auditDecoder : Decoder Audit
auditDecoder =
    Decode.succeed Audit
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "userName" Decode.string
        |> req "action" Decode.string
        |> req "detail" Decode.string


periodDecoder : Decoder Period
periodDecoder =
    Decode.succeed Period
        |> req "id" Decode.int
        |> req "label" Decode.string
        |> req "start" Decode.string
        |> req "end" Decode.string
        |> req "status" Decode.string
        |> req "requestedBy" Decode.string
        |> req "requestedAt" Decode.string
        |> req "closedBy" Decode.string
        |> req "closedAt" Decode.string
        |> req "note" Decode.string
        |> req "entries" Decode.int
        |> req "drafts" Decode.int


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    Decode.succeed AuditRow
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "userName" Decode.string
        |> req "action" Decode.string
        |> req "entity" Decode.string
        |> req "entityId" (Decode.nullable Decode.int)
        |> req "detail" Decode.string


dashboardDecoder : Decoder Dashboard
dashboardDecoder =
    let
        month =
            Decode.map3 (\m r e -> { month = m, revenue = r, expenses = e })
                (Decode.field "month" Decode.string)
                (nokMoney "revenue")
                (nokMoney "expenses")

        bucket name key =
            Decode.map (\amount -> { label = key, amount = amount }) (Decode.at [ "aged", "totals", name ] (Money.minorDecoder Money.nok))

        count name =
            Decode.at [ "counts", name ] Decode.int
    in
    Decode.succeed Dashboard
        |> req "asOf" Decode.string
        |> req "months" (Decode.list month)
        |> andMap
            (Decode.map5 (\a b c d e -> [ a, b, c, d, e ])
                (bucket "current" "current")
                (bucket "days1to30" "1-30")
                (bucket "days31to60" "31-60")
                (bucket "days61to90" "61-90")
                (bucket "over90" "90+")
            )
        |> andMap (nokMoney "cash")
        |> andMap (nokMoney "receivables")
        |> req "overdueCount" Decode.int
        |> andMap (nokMoney "overdueTotal")
        |> andMap (count "openPeriods")
        |> andMap (count "closingPeriods")
        |> andMap (count "draftInvoices")
        |> andMap (count "unmatchedBank")


entryLineDecoder : String -> Decoder EntryLine
entryLineDecoder code =
    let
        major name =
            Decode.field name (Money.minorDecoder (Money.currency code |> Maybe.withDefault Money.nok))
    in
    Decode.succeed EntryLine
        |> req "id" Decode.int
        |> req "accountId" Decode.int
        |> req "accountCode" Decode.string
        |> req "accountName" Decode.string
        |> andMap (major "debit")
        |> andMap (major "credit")
        |> req "memo" Decode.string


entryDecoder : Decoder Entry
entryDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\code ->
                Decode.succeed Entry
                    |> req "id" Decode.int
                    |> req "number" Decode.string
                    |> req "date" Decode.string
                    |> req "memo" Decode.string
                    |> req "currency" Decode.string
                    |> andMap (moneyIn "currency" "total")
                    |> andMap (nokMoney "baseTotal")
                    |> req "status" Decode.string
                    |> req "source" Decode.string
                    |> req "createdBy" Decode.string
                    |> req "period" Decode.string
                    |> req "ratePpm" Decode.int
                    |> req "reversesId" (Decode.nullable Decode.int)
                    |> req "reversesNumber" Decode.string
                    |> req "reversedById" (Decode.nullable Decode.int)
                    |> req "reversedByNumber" Decode.string
                    |> req "lineItems" (Decode.list (entryLineDecoder code))
                    |> req "trail" (Decode.list auditDecoder)
            )


customerDecoder : Decoder Customer
customerDecoder =
    Decode.succeed Customer
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "name" Decode.string
        |> req "email" Decode.string
        |> req "country" Decode.string
        |> req "currency" Decode.string
        |> req "vatNo" Decode.string
        |> req "paymentDays" Decode.int
        |> req "active" Decode.bool
        |> req "revision" Decode.int
        |> andMap (nokMoney "outstanding")
        |> req "invoices" Decode.int


invoiceRowDecoder : Decoder InvoiceRow
invoiceRowDecoder =
    Decode.succeed InvoiceRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "kind" Decode.string
        |> req "customerId" Decode.int
        |> req "customerName" Decode.string
        |> req "issueDate" Decode.string
        |> req "dueDate" Decode.string
        |> req "currency" Decode.string
        |> req "status" Decode.string
        |> andMap (moneyIn "currency" "net")
        |> andMap (moneyIn "currency" "vat")
        |> andMap (moneyIn "currency" "gross")
        |> andMap (moneyIn "currency" "paid")
        |> andMap (moneyIn "currency" "outstanding")
        |> req "overdue" Decode.bool


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\code ->
                let
                    currency =
                        Money.currency code |> Maybe.withDefault Money.nok

                    amount name =
                        Decode.field name (Money.minorDecoder currency)

                    lineDecoder =
                        Decode.succeed InvoiceLine
                            |> req "description" Decode.string
                            |> req "quantity" Decode.int
                            |> andMap (amount "unitPrice")
                            |> req "vatBp" Decode.int
                            |> andMap (amount "net")
                            |> andMap (amount "vat")

                    paymentDecoder =
                        Decode.succeed Payment
                            |> req "id" Decode.int
                            |> req "date" Decode.string
                            |> andMap (amount "amount")
                            |> req "by" Decode.string
                in
                Decode.succeed Invoice
                    |> andMap invoiceRowDecoder
                    |> req "ratePpm" Decode.int
                    |> req "creditOf" (Decode.nullable Decode.int)
                    |> req "creditedBy" (Decode.nullable Decode.int)
                    |> req "entryId" (Decode.nullable Decode.int)
                    |> req "note" Decode.string
                    |> req "revision" Decode.int
                    |> req "createdBy" Decode.string
                    |> req "lines" (Decode.list lineDecoder)
                    |> req "payments" (Decode.list paymentDecoder)
                    |> req "trail" (Decode.list auditDecoder)
            )


{-| A server list answers `{ items, total, page, pageSize }`.
-}
answer : Decoder row -> Decoder (ServerList.Answer row)
answer rowDecoder =
    Decode.map2 (\rows total -> { rows = rows, total = Just total })
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)


{-| The `items` of a list answer.
-}
listDecoder : Decoder row -> Decoder (List row)
listDecoder rowDecoder =
    Decode.field "items" (Decode.list rowDecoder)


{-| `{ items, total }` as a plain list and the total, for a short list outside a table.
-}
itemsDecoder : Decoder row -> Decoder ( List row, Int )
itemsDecoder rowDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)


{-| The address of one page of a server list, from the list's own request.
-}
listUrl : String -> ServerList.Request -> String
listUrl path r =
    listUrlWith path [] r


{-| The same with the page's own filters (name and value; an empty value is left out).
-}
listUrlWith : String -> List ( String, String ) -> ServerList.Request -> String
listUrlWith path filters r =
    let
        sort =
            case r.query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim r.query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim r.query.search) ]
    in
    Url.Builder.absolute [ "api", path ]
        ([ Url.Builder.int "page" r.query.page, Url.Builder.int "pageSize" r.query.pageSize ]
            ++ sort
            ++ search
            ++ (filters |> List.filter (\( _, value ) -> value /= "") |> List.map (\( name, value ) -> Url.Builder.string name value))
        )


{-| One request. A change (anything but GET) carries the Idempotency-Key the caller made.
-}
request :
    { method : String
    , path : String
    , key : String
    , body : Maybe Encode.Value
    , decoder : Decoder a
    , toMsg : Result Failure a -> msg
    }
    -> Cmd msg
request config =
    Http.request
        { method = config.method
        , headers =
            if config.method == "GET" then
                []

            else
                [ Http.header "Idempotency-Key" config.key ]
        , url = config.path
        , body = config.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse config.toMsg (resolve config.decoder)
        , timeout = Just 20000
        , tracker = Nothing
        }


resolve : Decoder a -> Http.Response String -> Result Failure a
resolve decoder response =
    case response of
        Http.BadUrl_ url ->
            Err { status = 0, code = "badUrl", message = url, fields = Dict.empty }

        Http.Timeout_ ->
            Err { status = -1, code = "timeout", message = "", fields = Dict.empty }

        Http.NetworkError_ ->
            Err { status = 0, code = "network", message = "", fields = Dict.empty }

        Http.BadStatus_ metadata body ->
            Err (failureFrom metadata.statusCode body)

        Http.GoodStatus_ _ body ->
            Decode.decodeString decoder body
                |> Result.mapError (\e -> { status = 200, code = "decode", message = Decode.errorToString e, fields = Dict.empty })


failureFrom : Int -> String -> Failure
failureFrom status body =
    Decode.decodeString
        (Decode.map3 (\code message fields -> { status = status, code = code, message = message, fields = fields })
            (Decode.field "code" Decode.string)
            (Decode.field "message" Decode.string)
            (Decode.oneOf [ Decode.field "fields" (Decode.dict Decode.string), Decode.succeed Dict.empty ])
        )
        body
        |> Result.withDefault { status = status, code = "http", message = "", fields = Dict.empty }


{-| The Klar problem for a failure, once, at the boundary.
-}
toProblem : Failure -> Remote.Problem
toProblem failure =
    let
        kind =
            if failure.status == 0 then
                Remote.network

            else if failure.status == -1 then
                Remote.timeout

            else if failure.status == 401 then
                Remote.unauthorized

            else if failure.status == 403 then
                Remote.forbidden

            else if failure.status == 404 then
                Remote.notFound

            else if failure.status == 409 then
                Remote.conflict

            else if failure.status == 422 then
                Remote.validation

            else if failure.status == 429 then
                Remote.tooManyRequests

            else if failure.status >= 500 then
                Remote.server

            else
                Remote.unknown

        problem =
            Remote.problem kind |> Remote.withCode failure.code
    in
    if String.isEmpty failure.message then
        problem

    else
        Remote.withDetail failure.message problem
