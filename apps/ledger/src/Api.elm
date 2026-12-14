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
change, and maps every transport failure to a `Failure` once. The types and decoders of each
area live in `Api.Accounts`, `Api.Journal`, `Api.Customers`, `Api.Invoices`, `Api.Session` and
`Api.Reports`; the new pages import those directly. The section "Re-exports" below only keeps
the names the five screens of run B3 (Account, Customer, Entry, EntryForm, Invoice) still use,
and goes with them (S7, S9, S10, S11, S12).
-}

import Api.Accounts as Accounts
import Api.Customers as Customers
import Api.Invoices as Invoices
import Api.Journal as Journal
import Api.Json as Json
import Api.Reports as Reports
import Api.Session as Session
import Dict exposing (Dict)
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Money exposing (Money)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder



-- RE-EXPORTS (temporary, see the module comment)


type alias User =
    Session.User


type alias Session =
    Session.Session


type alias Account =
    Accounts.Account


type alias EntryRow =
    Journal.EntryRow


type alias Audit =
    Journal.Audit


type alias EntryLine =
    Journal.EntryLine


type alias Entry =
    Journal.Entry


type alias Customer =
    Customers.Customer


type alias InvoiceRow =
    Invoices.InvoiceRow


type alias InvoiceLine =
    Invoices.InvoiceLine


type alias Payment =
    Invoices.Payment


type alias Invoice =
    Invoices.Invoice


type alias Period =
    Reports.Period


type alias AuditRow =
    Reports.AuditRow


type alias Dashboard =
    Reports.Dashboard


sessionDecoder : Decoder Session
sessionDecoder =
    Session.sessionDecoder


accountDecoder : Decoder Account
accountDecoder =
    Accounts.accountDecoder


entryRowDecoder : Decoder EntryRow
entryRowDecoder =
    Journal.entryRowDecoder


entryDecoder : Decoder Entry
entryDecoder =
    Journal.entryDecoder


customerDecoder : Decoder Customer
customerDecoder =
    Customers.customerDecoder


invoiceRowDecoder : Decoder InvoiceRow
invoiceRowDecoder =
    Invoices.invoiceRowDecoder


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    Invoices.invoiceDecoder


periodDecoder : Decoder Period
periodDecoder =
    Reports.periodDecoder


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    Reports.auditRowDecoder


dashboardDecoder : Decoder Dashboard
dashboardDecoder =
    Reports.dashboardDecoder


nokMoney : String -> Decoder Money
nokMoney =
    Json.nokMoney


moneyIn : String -> String -> Decoder Money
moneyIn =
    Json.moneyIn


answer : Decoder row -> Decoder (ServerList.Answer row)
answer =
    Json.answer


listDecoder : Decoder row -> Decoder (List row)
listDecoder =
    Json.listDecoder


itemsDecoder : Decoder row -> Decoder ( List row, Int )
itemsDecoder =
    Json.itemsDecoder



-- FAILURE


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



-- LISTS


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



-- TRANSPORT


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
