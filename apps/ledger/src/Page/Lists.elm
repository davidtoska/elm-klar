module Page.Lists exposing (Model, Msg, enter, init, update, viewAccounts, viewCustomers, viewInvoices, viewJournal)

{-| The four server lists: chart of accounts, journal, customers and invoices. Each is a
`ServerList` that asks for its first page when its route is entered, once.
-}

import Api
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Route exposing (Route)
import Ui exposing (Effect(..), t)
import Url
import Url.Builder


type alias Model =
    { accounts : ServerList.State Int Api.Account
    , accountsStarted : Bool
    , journal : ServerList.State Int Api.EntryRow
    , journalStarted : Bool
    , customers : ServerList.State Int Api.Customer
    , customersStarted : Bool
    , invoices : ServerList.State Int Api.InvoiceRow
    , invoicesStarted : Bool
    , invoiceFilters : InvoiceFilters
    , invoiceRange : DateRangePicker.State
    }


{-| The filters of the invoice list; they live in the address (`#/invoices?status=issued&overdue=true`).
-}
type alias InvoiceFilters =
    { status : String
    , kind : String
    , customerId : String
    , from : String
    , to : String
    , overdue : Bool
    }


noFilters : InvoiceFilters
noFilters =
    { status = "", kind = "", customerId = "", from = "", to = "", overdue = False }


type Msg
    = AccountsMsg (ServerList.Msg Api.Account)
    | AccountsAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Account))
    | JournalMsg (ServerList.Msg Api.EntryRow)
    | JournalAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.EntryRow))
    | CustomersMsg (ServerList.Msg Api.Customer)
    | CustomersAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Customer))
    | InvoicesMsg (ServerList.Msg Api.InvoiceRow)
    | InvoicesAnswer ServerList.Request (Result Api.Failure (ServerList.Answer Api.InvoiceRow))
    | StatusChosen String
    | KindChosen String
    | OverdueChosen Bool
    | RangeMsg DateRangePicker.Msg
    | ClearInvoiceFilters


{-| A state that has asked nothing yet; `enter` asks for the first page.
-}
init : Model
init =
    { accounts = (ServerList.init "accounts" []).state
    , accountsStarted = False
    , journal = (ServerList.init "journal" []).state
    , journalStarted = False
    , customers = (ServerList.init "customers" []).state
    , customersStarted = False
    , invoices = (ServerList.init "invoices" []).state
    , invoicesStarted = False
    , invoiceFilters = noFilters
    , invoiceRange = DateRangePicker.init "invoice-range"
    }


enter : Route -> String -> Model -> ( Model, Cmd Msg )
enter route query model =
    case route of
        Route.Accounts ->
            if model.accountsStarted then
                ( model, Cmd.none )

            else
                followAccounts { model | accountsStarted = True } (ServerList.init "accounts" [])

        Route.Journal ->
            if model.journalStarted then
                ( model, Cmd.none )

            else
                followJournal { model | journalStarted = True } (ServerList.init "journal" [])

        Route.Customers ->
            if model.customersStarted then
                ( model, Cmd.none )

            else
                followCustomers { model | customersStarted = True } (ServerList.init "customers" [])

        Route.Invoices ->
            let
                wanted =
                    filtersFromQuery query

                synced =
                    { model
                        | invoiceFilters = wanted
                        , invoiceRange = DateRangePicker.setValue (rangeOf wanted) model.invoiceRange
                    }
            in
            if not model.invoicesStarted then
                followInvoices { synced | invoicesStarted = True } (ServerList.init "invoices" [])

            else if wanted /= model.invoiceFilters then
                followInvoices synced (ServerList.mapTable (Table.setPage 1) synced.invoices)

            else
                ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        AccountsMsg inner ->
            plain (followAccounts model (ServerList.update inner model.accounts))

        AccountsAnswer request result ->
            answered model request result model.accounts followAccounts

        JournalMsg inner ->
            plain (followJournal model (ServerList.update inner model.journal))

        JournalAnswer request result ->
            answered model request result model.journal followJournal

        CustomersMsg inner ->
            plain (followCustomers model (ServerList.update inner model.customers))

        CustomersAnswer request result ->
            answered model request result model.customers followCustomers

        InvoicesMsg inner ->
            plain (followInvoices model (ServerList.update inner model.invoices))

        InvoicesAnswer request result ->
            answered model request result model.invoices followInvoices

        StatusChosen status ->
            toAddress { model | invoiceFilters = setStatus status model.invoiceFilters }

        KindChosen kind ->
            let
                filters =
                    model.invoiceFilters
            in
            toAddress { model | invoiceFilters = { filters | kind = kind } }

        OverdueChosen overdue ->
            let
                filters =
                    model.invoiceFilters
            in
            toAddress { model | invoiceFilters = { filters | overdue = overdue } }

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.invoiceRange

                filters =
                    model.invoiceFilters

                moved =
                    { filters
                        | from = DateRangePicker.from range |> Maybe.map Date.toIso |> Maybe.withDefault ""
                        , to = DateRangePicker.to range |> Maybe.map Date.toIso |> Maybe.withDefault ""
                    }
            in
            if moved /= filters then
                let
                    ( next, _, effect ) =
                        toAddress { model | invoiceRange = range, invoiceFilters = moved }
                in
                ( next, Cmd.map RangeMsg cmd, effect )

            else
                ( { model | invoiceRange = range }, Cmd.map RangeMsg cmd, NoEffect )

        ClearInvoiceFilters ->
            toAddress { model | invoiceFilters = noFilters }


{-| A changed filter goes to the address; `enter` then asks the server (page 1) when the address
differs from the filters the list was asked with, so the address and the list cannot drift.
The model keeps the old filters until then.
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( { wanted | invoiceFilters = wanted.invoiceFilters }, Cmd.none, GoTo (Route.href Route.Invoices ++ queryOfFilters wanted.invoiceFilters) )


setStatus : String -> InvoiceFilters -> InvoiceFilters
setStatus status filters =
    { filters | status = status }


rangeOf : InvoiceFilters -> Maybe ( Date.Date, Date.Date )
rangeOf filters =
    Maybe.map2 Tuple.pair (Date.fromIso filters.from) (Date.fromIso filters.to)


queryOfFilters : InvoiceFilters -> String
queryOfFilters f =
    Url.Builder.toQuery
        (List.filterMap identity
            [ nonEmpty "status" f.status
            , nonEmpty "kind" f.kind
            , nonEmpty "customerId" f.customerId
            , nonEmpty "from" f.from
            , nonEmpty "to" f.to
            , if f.overdue then
                Just (Url.Builder.string "overdue" "true")

              else
                Nothing
            ]
        )


nonEmpty : String -> String -> Maybe Url.Builder.QueryParameter
nonEmpty name value =
    if value == "" then
        Nothing

    else
        Just (Url.Builder.string name value)


filtersFromQuery : String -> InvoiceFilters
filtersFromQuery query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        known allowed value =
            if List.member value allowed then
                value

            else
                ""

        day name =
            if Date.fromIso (get name) == Nothing then
                ""

            else
                get name
    in
    { status = known [ "draft", "issued", "paid", "credited" ] (get "status")
    , kind = known [ "invoice", "credit_note" ] (get "kind")
    , customerId = get "customerId" |> String.toInt |> Maybe.map String.fromInt |> Maybe.withDefault ""
    , from = day "from"
    , to = day "to"
    , overdue = get "overdue" == "true"
    }


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Effect )
plain ( model, cmd ) =
    ( model, cmd, NoEffect )


answered :
    Model
    -> ServerList.Request
    -> Result Api.Failure (ServerList.Answer row)
    -> ServerList.State id row
    -> (Model -> ServerList.Step id row -> ( Model, Cmd Msg ))
    -> ( Model, Cmd Msg, Effect )
answered model request result state follow =
    case result of
        Err failure ->
            if failure.status == 401 then
                ( model, Cmd.none, Unauthorized )

            else
                plain (follow model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) state))

        Ok answer ->
            plain (follow model (ServerList.update (ServerList.got request (Ok answer)) state))


followAccounts : Model -> ServerList.Step Int Api.Account -> ( Model, Cmd Msg )
followAccounts model step =
    ( { model | accounts = step.state }
    , Cmd.batch (Cmd.map AccountsMsg step.cmd :: List.map (fetch "accounts" Api.accountDecoder AccountsAnswer) step.requests)
    )


followJournal : Model -> ServerList.Step Int Api.EntryRow -> ( Model, Cmd Msg )
followJournal model step =
    ( { model | journal = step.state }
    , Cmd.batch (Cmd.map JournalMsg step.cmd :: List.map (fetch "journal" Api.entryRowDecoder JournalAnswer) step.requests)
    )


followCustomers : Model -> ServerList.Step Int Api.Customer -> ( Model, Cmd Msg )
followCustomers model step =
    ( { model | customers = step.state }
    , Cmd.batch (Cmd.map CustomersMsg step.cmd :: List.map (fetch "customers" Api.customerDecoder CustomersAnswer) step.requests)
    )


followInvoices : Model -> ServerList.Step Int Api.InvoiceRow -> ( Model, Cmd Msg )
followInvoices model step =
    ( { model | invoices = step.state }
    , Cmd.batch (Cmd.map InvoicesMsg step.cmd :: List.map (fetchWith "invoices" (invoiceParams model.invoiceFilters) Api.invoiceRowDecoder InvoicesAnswer) step.requests)
    )


fetch :
    String
    -> Decoder row
    -> (ServerList.Request -> Result Api.Failure (ServerList.Answer row) -> Msg)
    -> ServerList.Request
    -> Cmd Msg
fetch path =
    fetchWith path []


invoiceParams : InvoiceFilters -> List ( String, String )
invoiceParams f =
    [ ( "status", f.status )
    , ( "kind", f.kind )
    , ( "customerId", f.customerId )
    , ( "from", f.from )
    , ( "to", f.to )
    , ( "overdue"
      , if f.overdue then
            "true"

        else
            ""
      )
    ]


fetchWith :
    String
    -> List ( String, String )
    -> Decoder row
    -> (ServerList.Request -> Result Api.Failure (ServerList.Answer row) -> Msg)
    -> ServerList.Request
    -> Cmd Msg
fetchWith path filters decoder toMsg request =
    Api.request
        { method = "GET"
        , path = Api.listUrlWith path filters request
        , key = ""
        , body = Nothing
        , decoder = Api.answer decoder
        , toMsg = toMsg request
        }



-- VIEW


link : Settings -> Route -> String -> Html msg
link settings route label =
    Link.view [ Link.settings settings ] (Link.internal (Route.href route)) label


newButton : Settings -> List String -> Route -> Key -> List (Html msg)
newButton settings permissions route key =
    if Ui.roleOf permissions "post" then
        [ Button.view
            [ Button.primary
            , Button.icon Icon.plus
            , Button.href (Link.internal (Route.href route))
            , Button.settings settings
            ]
            (t settings key)
        ]

    else
        []


page : Settings -> Key -> Key -> List (Html msg) -> Html msg -> Html msg
page settings title intro actions body =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = t settings title, subtitle = t settings intro, back = Nothing, actions = actions, badges = [] }
        , body
        ]


accountColumns : Settings -> List (Table.Column Api.Account Msg)
accountColumns settings =
    [ Table.text (Table.columnId "code") (t settings ColCode) .code [ Table.width 110, Table.cell (\a -> link settings (Route.AccountDetail a.id) a.code) ]
    , Table.text (Table.columnId "name") (t settings ColName) .name [ Table.minWidth 220 ]
    , Table.badge (Table.columnId "kind")
        (t settings ColKind)
        (\a -> ( Ui.kindTone a.kind, Ui.kindName settings a.kind ))
        []
    , Table.text (Table.columnId "parent") (t settings ColParent) .parentName [ Table.unsortable ]
    , Table.text (Table.columnId "postable")
        (t settings ColPostable)
        (\a ->
            if a.postable then
                t settings Yes

            else
                t settings Header
        )
        [ Table.unsortable ]
    , Table.money (Table.columnId "balance") (t settings ColBalance) .balance [ Table.unsortable ]
    ]


viewAccounts : Settings -> List String -> Model -> Html Msg
viewAccounts settings permissions model =
    page settings
        PageAccounts
        AccountsIntro
        (newButton settings permissions Route.AccountNew NewAccount)
        (ServerList.viewTable AccountsMsg
            [ Table.ariaLabel (t settings ListLabelAccounts)
            , Table.settings settings
            , Table.columns (accountColumns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.accounts
        )


journalColumns : Settings -> List (Table.Column Api.EntryRow Msg)
journalColumns settings =
    [ Table.text (Table.columnId "number") (t settings ColNumber) .number [ Table.width 130, Table.cell (\e -> link settings (Route.JournalDetail e.id) e.number) ]
    , Table.text (Table.columnId "date") (t settings ColDate) (\e -> Ui.date settings e.date) [ Table.width 130 ]
    , Table.text (Table.columnId "memo") (t settings ColMemo) .memo [ Table.minWidth 260 ]
    , Table.text (Table.columnId "currency") (t settings ColCurrency) .currency [ Table.unsortable, Table.width 90 ]
    , Table.money (Table.columnId "total") (t settings ColTotal) .baseTotal []
    , Table.int (Table.columnId "lines") (t settings ColLines) .lines [ Table.alignRight, Table.width 90 ]
    , Table.badge (Table.columnId "status")
        (t settings ColStatus)
        (\e ->
            if e.status == "posted" then
                ( Theme.Success, t settings StatusPosted )

            else
                ( Theme.Warning, t settings StatusReversed )
        )
        [ Table.unsortable ]
    , Table.text (Table.columnId "createdBy") (t settings ColCreatedBy) .createdBy [ Table.unsortable ]
    ]


viewJournal : Settings -> List String -> Model -> Html Msg
viewJournal settings permissions model =
    page settings
        PageJournal
        JournalIntro
        (newButton settings permissions Route.JournalNew NewEntry)
        (ServerList.viewTable JournalMsg
            [ Table.ariaLabel (t settings ListLabelJournal)
            , Table.settings settings
            , Table.columns (journalColumns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.journal
        )


customerColumns : Settings -> List (Table.Column Api.Customer Msg)
customerColumns settings =
    [ Table.text (Table.columnId "number") (t settings ColNumber) .number [ Table.width 110, Table.cell (\c -> link settings (Route.CustomerDetail c.id) c.number) ]
    , Table.text (Table.columnId "name") (t settings ColName) .name [ Table.minWidth 240 ]
    , Table.text (Table.columnId "country") (t settings ColCountry) .country [ Table.width 100 ]
    , Table.text (Table.columnId "currency") (t settings ColCurrency) .currency [ Table.width 100 ]
    , Table.money (Table.columnId "outstanding") (t settings ColOutstanding) .outstanding []
    , Table.int (Table.columnId "invoices") (t settings PageInvoices) .invoices [ Table.unsortable, Table.alignRight, Table.width 100 ]
    ]


viewCustomers : Settings -> List String -> Model -> Html Msg
viewCustomers settings permissions model =
    page settings
        PageCustomers
        CustomersIntro
        (newButton settings permissions Route.CustomerNew NewCustomer)
        (ServerList.viewTable CustomersMsg
            [ Table.ariaLabel (t settings ListLabelCustomers)
            , Table.settings settings
            , Table.columns (customerColumns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (t settings SearchPlaceholder)
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.customers
        )


invoiceColumns : Settings -> List (Table.Column Api.InvoiceRow Msg)
invoiceColumns settings =
    [ Table.text (Table.columnId "number")
        (t settings ColNumber)
        (\i ->
            if String.isEmpty i.number then
                t settings StatusDraft

            else
                i.number
        )
        [ Table.width 130
        , Table.cell
            (\i ->
                link settings
                    (Route.InvoiceDetail i.id)
                    (if String.isEmpty i.number then
                        t settings StatusDraft

                     else
                        i.number
                    )
            )
        ]
    , Table.text (Table.columnId "customer") (t settings ColCustomer) .customerName [ Table.minWidth 220 ]
    , Table.text (Table.columnId "issueDate") (t settings ColIssueDate) (\i -> Ui.date settings i.issueDate) [ Table.width 130 ]
    , Table.text (Table.columnId "dueDate") (t settings ColDue) (\i -> Ui.date settings i.dueDate) [ Table.width 130 ]
    , Table.money (Table.columnId "gross") (t settings ColGross) .gross []
    , Table.badge (Table.columnId "status")
        (t settings ColStatus)
        (\i ->
            ( if i.overdue then
                Theme.Danger

              else
                statusTone i.status
            , if i.overdue then
                t settings StatusOverdue

              else
                statusName settings i.status
            )
        )
        []
    ]


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "paid" ->
            Theme.Success

        "issued" ->
            Theme.Info

        "credited" ->
            Theme.Warning

        _ ->
            Theme.Neutral


statusName : Settings -> String -> String
statusName settings status =
    t settings
        (case status of
            "paid" ->
                StatusPaid

            "issued" ->
                StatusIssued

            "credited" ->
                StatusCredited

            _ ->
                StatusDraft
        )


viewInvoices : Settings -> Model -> Html Msg
viewInvoices settings model =
    let
        f =
            model.invoiceFilters

        active =
            f /= noFilters
    in
    page settings
        PageInvoices
        InvoicesIntro
        []
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.label (t settings FilterStatus)
                    , SegmentedControl.id "invoice-status"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (t settings FilterAll)
                        , SegmentedControl.option "draft" (t settings StatusDraft)
                        , SegmentedControl.option "issued" (t settings StatusIssued)
                        , SegmentedControl.option "paid" (t settings StatusPaid)
                        , SegmentedControl.option "credited" (t settings StatusCredited)
                        ]
                    , SegmentedControl.selected f.status
                    , SegmentedControl.onChange StatusChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.label (t settings FilterKind)
                    , SegmentedControl.id "invoice-kind"
                    , SegmentedControl.options
                        [ SegmentedControl.option "" (t settings FilterAll)
                        , SegmentedControl.option "invoice" (t settings KindInvoice)
                        , SegmentedControl.option "credit_note" (t settings KindCreditNote)
                        ]
                    , SegmentedControl.selected f.kind
                    , SegmentedControl.onChange KindChosen
                    ]
                , DateRangePicker.view RangeMsg
                    [ DateRangePicker.label (t settings DateFrom ++ " - " ++ t settings DateTo)
                    , DateRangePicker.settings settings
                    ]
                    model.invoiceRange
                , Switch.view
                    [ Switch.label (t settings FilterOverdueOnly)
                    , Switch.id "invoice-overdue"
                    , Switch.checked f.overdue
                    , Switch.onCheck OverdueChosen
                    , Switch.settings settings
                    ]
                , if active then
                    Button.view [ Button.secondary, Button.small, Button.id "invoice-clear", Button.onClick ClearInvoiceFilters, Button.settings settings ] (t settings ClearFilters)

                  else
                    Html.text ""
                ]
            , ServerList.viewTable InvoicesMsg
                [ Table.ariaLabel (t settings ListLabelInvoices)
                , Table.settings settings
                , Table.columns (invoiceColumns settings)
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (t settings SearchPlaceholder)
                , Table.pageSizes [ 25, 50, 100 ]
                ]
                model.invoices
            ]
        )
