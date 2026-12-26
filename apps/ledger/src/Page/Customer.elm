module Page.Customer exposing (Model, Msg, init, isFor, sync, update, view)

{-| The customer (screen 10): tabs as routes (`?tab=invoices`), four figures and a chart of the
revenue, the invoices, the statement of open items for a range of dates, the history of
documents and changes, and the notes edited in place. The form is `Page.CustomerForm`.
-}

import Api
import Api.Customers
import Api.Invoices
import Api.Json
import Copy
import Copy.Credits as Credits
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Reminders as R
import Copy.Trail
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.DateRangePicker as DateRangePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ledger.History as History
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect(..))


type Tab
    = Overview
    | Invoices
    | Statement
    | History


type alias Model =
    { id : Int
    , tabs : Tabs.State Tab
    , detail : Remote Api.Customers.Detail
    , invoices : Remote ( List Api.Invoices.InvoiceRow, Int )
    , statement : Remote Api.Customers.Statement
    , range : DateRangePicker.State
    , days : ( String, String )
    , invoiceTable : Table.State Int
    , statementTable : Table.State Int
    , notes : InlineEdit.State
    , keys : Api.Keys
    }


type Msg
    = GotDetail (Result Api.Failure Api.Customers.Detail)
    | GotInvoices (Result Api.Failure ( List Api.Invoices.InvoiceRow, Int ))
    | GotStatement ( String, String ) (Result Api.Failure Api.Customers.Statement)
    | Reload
    | ReloadInvoices
    | ReloadStatement
    | TabsMsg (Tabs.Msg Tab)
    | RangeMsg DateRangePicker.Msg
    | InvoiceTableMsg Table.Msg
    | StatementTableMsg Table.Msg
    | NotesMsg InlineEdit.Msg
    | NotesSaved (Result Api.Failure Api.Customers.Customer)


init : Settings -> String -> Int -> String -> ( Model, Cmd Msg )
init settings seed id query =
    let
        days =
            daysFromQuery query
    in
    ( { id = id
      , tabs = Tabs.init "customer-tabs" (tabFromQuery query)
      , detail = Remote.NotAsked |> Remote.refresh
      , invoices = Remote.NotAsked |> Remote.refresh
      , statement = Remote.NotAsked |> Remote.refresh
      , range = ListKit.showDays settings days (DateRangePicker.init "customer-statement-range")
      , days = days
      , invoiceTable = Table.init "customer-invoice-table"
      , statementTable = Table.init "customer-statement-table"
      , notes = InlineEdit.init "customer-notes" ""
      , keys = Api.initKeys seed
      }
    , Cmd.batch [ loadDetail id, loadInvoices id, loadStatement id days ]
    )


{-| Is this the page of that customer?
-}
isFor : Int -> Model -> Bool
isFor id model =
    model.id == id


{-| The same page at another address: another tab, or another period of the statement.
-}
sync : Settings -> String -> Model -> ( Model, Cmd Msg )
sync settings query model =
    let
        next =
            { model | tabs = Tabs.setActive (tabFromQuery query) model.tabs }

        days =
            daysFromQuery query
    in
    if tabFromQuery query == Statement && days /= model.days then
        ( { next | days = days, range = ListKit.showDays settings days model.range, statement = Remote.refresh model.statement }, loadStatement model.id days )

    else
        ( next, Cmd.none )


daysFromQuery : String -> ( String, String )
daysFromQuery =
    Kit.fromQuery >> (\p -> ( p.from, p.to ))


tabName : Tab -> String
tabName tab =
    case tab of
        Overview ->
            "overview"

        Invoices ->
            "invoices"

        Statement ->
            "statement"

        History ->
            "history"


tabFromQuery : String -> Tab
tabFromQuery query =
    query
        |> String.split "&"
        |> List.filter (String.startsWith "tab=")
        |> List.head
        |> Maybe.map (String.dropLeft 4)
        |> Maybe.map
            (\name ->
                case name of
                    "invoices" ->
                        Invoices

                    "statement" ->
                        Statement

                    "history" ->
                        History

                    _ ->
                        Overview
            )
        |> Maybe.withDefault Overview


tabAddress : Model -> Tab -> String
tabAddress model tab =
    Route.href (Route.CustomerDetail model.id)
        ++ (case tab of
                Overview ->
                    ""

                Statement ->
                    Kit.query (( "tab", tabName tab ) :: rangeQuery model.days)

                _ ->
                    Kit.query [ ( "tab", tabName tab ) ]
           )


loadDetail : Int -> Cmd Msg
loadDetail id =
    Ui.get ("/api/customers/" ++ String.fromInt id) Api.Customers.detailDecoder GotDetail


loadInvoices : Int -> Cmd Msg
loadInvoices id =
    Ui.get ("/api/invoices?pageSize=100&customerId=" ++ String.fromInt id) (Api.Json.itemsDecoder Api.Invoices.invoiceRowDecoder) GotInvoices


rangeQuery : ( String, String ) -> List ( String, String )
rangeQuery ( from, to ) =
    [ ( "from", from ), ( "to", to ) ]


loadStatement : Int -> ( String, String ) -> Cmd Msg
loadStatement id days =
    Ui.get ("/api/customers/" ++ String.fromInt id ++ "/statement" ++ Kit.query (rangeQuery days)) Api.Customers.statementDecoder (GotStatement days)


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update _ msg model =
    case msg of
        GotDetail result ->
            let
                ( detail, effect ) =
                    Ui.settle model.detail result
            in
            ( case result of
                Ok loaded ->
                    { model | detail = detail, notes = InlineEdit.setValue loaded.customer.notes model.notes }

                Err _ ->
                    { model | detail = detail }
            , Cmd.none
            , effect
            )

        GotInvoices result ->
            let
                ( invoices, effect ) =
                    Ui.settle model.invoices result
            in
            ( { model | invoices = invoices }, Cmd.none, effect )

        GotStatement days result ->
            if days /= model.days then
                -- the statement of a period that is left behind
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.statement result |> (\( statement, effect ) -> ( { model | statement = statement }, Cmd.none, effect ))

        Reload ->
            ( { model | detail = Remote.refresh model.detail }, loadDetail model.id, NoEffect )

        ReloadInvoices ->
            ( { model | invoices = Remote.refresh model.invoices }, loadInvoices model.id, NoEffect )

        ReloadStatement ->
            ( { model | statement = Remote.refresh model.statement }, loadStatement model.id model.days, NoEffect )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }
            , Cmd.map TabsMsg cmd
            , if Tabs.active tabs /= Tabs.active model.tabs then
                GoTo (tabAddress model (Tabs.active tabs))

              else
                NoEffect
            )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            ( { model | range = range }
            , Cmd.map RangeMsg cmd
            , ListKit.newDays model.days range
                |> Maybe.map (\days -> GoTo (tabAddress { model | days = days } Statement))
                |> Maybe.withDefault NoEffect
            )

        InvoiceTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.invoiceTable
            in
            ( { model | invoiceTable = table }, Cmd.map InvoiceTableMsg cmd, NoEffect )

        StatementTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.statementTable
            in
            ( { model | statementTable = table }, Cmd.map StatementTableMsg cmd, NoEffect )

        NotesMsg inner ->
            let
                ( notes, cmd ) =
                    InlineEdit.update inner model.notes

                startsSaving =
                    InlineEdit.isSaving notes && not (InlineEdit.isSaving model.notes)

                ( key, keys ) =
                    Api.takeKey model.keys
            in
            case ( startsSaving, InlineEdit.pending notes, Remote.toMaybe model.detail ) of
                ( True, Just text, Just detail ) ->
                    ( { model | notes = notes, keys = keys }
                    , Cmd.batch
                        [ Cmd.map NotesMsg cmd
                        , Api.request
                            { method = "PUT"
                            , path = "/api/customers/" ++ String.fromInt model.id
                            , key = key
                            , body = Just (Api.Customers.encode (withNotes text detail.customer))
                            , decoder = Api.Customers.customerDecoder
                            , toMsg = NotesSaved
                            }
                        ]
                    , NoEffect
                    )

                _ ->
                    ( { model | notes = notes }, Cmd.map NotesMsg cmd, NoEffect )

        NotesSaved (Ok saved) ->
            ( { model
                | notes = InlineEdit.saved model.notes
                , keys = Api.settleKey (Ok saved) model.keys
                , detail = Remote.map (\d -> { d | customer = saved }) model.detail
              }
            , loadDetail model.id
            , NoEffect
            )

        NotesSaved (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Unauthorized )

            else
                ( { model
                    | notes = InlineEdit.failed (Api.toProblem failure) model.notes
                    , keys = Api.settleKey (Err failure) model.keys
                  }
                , Cmd.none
                , NoEffect
                )


nokMinor : Int -> Money.Money
nokMinor minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


withNotes : String -> Api.Customers.Customer -> Api.Customers.Customer
withNotes text c =
    { c | notes = text }



-- VIEW


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        may =
            Ui.roleOf permissions "customer.manage"

        detail =
            Remote.toMaybe model.detail

        title =
            detail
                |> Maybe.map (\d -> d.customer.number ++ " " ++ d.customer.name)
                |> Maybe.withDefault (Copy.customer locale)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = title
            , subtitle = ""
            , back = Just ( Route.href Route.Customers, Copy.customers locale )
            , actions =
                if may then
                    [ Button.view
                        [ Button.secondary
                        , Button.icon Icon.edit
                        , Button.href (Link.internal (Route.href (Route.CustomerEdit model.id)))
                        , Button.settings settings
                        ]
                        (Words.edit locale)
                    , Button.view
                        [ Button.secondary
                        , Button.icon Icon.plus
                        , Button.id "customer-new-invoice"
                        , Button.href (Link.internal (Route.href Route.InvoiceNew ++ "?customer=" ++ String.fromInt model.id))
                        , Button.settings settings
                        ]
                        (Copy.newInvoice locale)
                    ]

                else
                    []
            , badges =
                case detail of
                    Just d ->
                        if d.customer.active then
                            []

                        else
                            [ Badge.view [ Badge.tone Theme.Neutral, Badge.settings settings ] (Words.inactive locale) ]

                    Nothing ->
                        []
            }
        , case detail of
            Just d ->
                if d.overLimit then
                    Alert.view
                        [ Alert.tone Theme.Warning, Alert.id "customer-over-limit", Alert.settings settings ]
                        (Words.overLimit locale
                            (Ui.money settings d.customer.outstanding)
                            (Ui.money settings (nokMinor d.customer.creditLimit))
                        )

                else
                    Html.text ""

            Nothing ->
                Html.text ""
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (Words.tabsLabel locale)
            , Tabs.settings settings
            , Tabs.tabs
                [ Tabs.tab Overview (Words.tabOverview locale) |> Tabs.withPanel (\_ -> overview settings may model)
                , Tabs.tab Invoices (Words.tabInvoices locale) |> Tabs.withPanel (\_ -> invoicesPanel settings model)
                , Tabs.tab Statement (Words.tabStatement locale) |> Tabs.withPanel (\_ -> statementPanel settings model)
                , Tabs.tab History (Words.tabHistory locale) |> Tabs.withPanel (\_ -> historyPanel settings model)
                ]
            ]
            model.tabs
        ]


overview : Settings -> Bool -> Model -> Html Msg
overview settings may model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
            model.detail
            (\d ->
                [ Layout.stack [ Layout.gap 4 ]
                    [ Stat.row
                        [ Stat.view [ Stat.label (Lists.outstanding locale), Stat.money d.customer.outstanding, Stat.id "customer-outstanding", Stat.settings settings ]
                        , Stat.view [ Stat.label (Words.overdueAmount locale), Stat.money d.customer.overdue, Stat.id "customer-overdue", Stat.settings settings ]
                        , Stat.view
                            (Stat.label (Words.avgDaysToPay locale)
                                :: Stat.id "customer-avg-days"
                                :: Stat.settings settings
                                :: (case d.avgDaysToPay of
                                        Just days ->
                                            [ Stat.decimal 1 days, Stat.unit (Words.daysUnit locale) ]

                                        Nothing ->
                                            [ Stat.value "-" ]
                                   )
                            )
                        , Stat.view [ Stat.label (Words.revenue12 locale), Stat.money d.revenue12, Stat.id "customer-revenue", Stat.settings settings ]
                        ]
                    , Card.view [ Card.title (Words.revenueByMonth locale), Card.headingLevel 2 ] [ revenueChart settings d ]
                    , Card.view [ Card.title (Words.details locale), Card.headingLevel 2, Card.id "customer-body" ] [ facts settings d.customer ]
                    ]
                ]
            )
            ++ [ Card.view [ Card.title (Words.notes locale), Card.headingLevel 2, Card.id "customer-notes-card" ]
                    [ InlineEdit.view NotesMsg
                        [ InlineEdit.ariaLabel (Words.notes locale)
                        , InlineEdit.multiline
                        , InlineEdit.emptyText (Words.notesEmpty locale)
                        , InlineEdit.maxLength 2000
                        , InlineEdit.disabled (not may)
                        , InlineEdit.settings settings
                        ]
                        model.notes
                    ]
               ]
        )


revenueChart : Settings -> Api.Customers.Detail -> Html Msg
revenueChart settings d =
    let
        locale =
            Settings.locale settings

        major money =
            toFloat (Money.toMinor money) / 100
    in
    Chart.bar
        [ Chart.id "customer-revenue-chart"
        , Chart.ariaLabel (Words.revenueByMonth locale)
        , Chart.categories (List.map Tuple.first d.byMonth)
        , Chart.valueFormat (\value -> Ui.money settings (nokMinor (round (value * 100))))
        , Chart.hideLegend
        , Chart.height 220
        , Chart.settings settings
        ]
        [ Chart.series (Words.revenue12 locale) (List.map (Tuple.second >> major) d.byMonth) |> Chart.withTone Theme.Info ]


facts : Settings -> Api.Customers.Customer -> Html Msg
facts settings c =
    let
        locale =
            Settings.locale settings

        nonEmpty text =
            if String.isEmpty text then
                Nothing

            else
                Just text
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        [ DescriptionList.text (Lists.name locale) c.name
        , DescriptionList.maybe (Words.email locale) (nonEmpty c.email)
        , DescriptionList.text (Lists.country locale) c.country
        , DescriptionList.text (Lists.currency locale) c.currency
        , DescriptionList.maybe (Words.orgNo locale) (nonEmpty c.orgNo)
        , DescriptionList.maybe (Words.vatNo locale) (nonEmpty c.vatNo)
        , DescriptionList.maybe (Words.contactName locale) (nonEmpty c.contactName)
        , DescriptionList.maybe (Words.phone locale) (nonEmpty c.phone)
        , DescriptionList.maybe (Words.address locale) (nonEmpty (String.join ", " (List.filter (not << String.isEmpty) [ c.address, String.trim (c.postalCode ++ " " ++ c.city) ])))
        , DescriptionList.text (Words.paymentDays locale) (Words.days locale c.paymentDays)
        , DescriptionList.text (Words.language locale)
            (if c.language == "nb" then
                Words.languageNb locale

             else
                Words.languageEn locale
            )
        , DescriptionList.maybe (Words.creditLimit locale)
            (if c.creditLimit == 0 then
                Nothing

             else
                Just (Ui.money settings (nokMinor c.creditLimit))
            )
        , DescriptionList.text (Words.activeLabel locale)
            (if c.active then
                Lists.yes locale

             else
                Words.no locale
            )
        , DescriptionList.maybe (Words.lastInvoice locale) (nonEmpty c.lastInvoice |> Maybe.map (Ui.date settings))
        ]



-- INVOICES


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "paid" ->
            Theme.Success

        "issued" ->
            Theme.Info

        "credited" ->
            Theme.Warning

        "written_off" ->
            Theme.Danger

        _ ->
            Theme.Neutral


statusName : Settings -> String -> String
statusName settings status =
    let
        locale =
            Settings.locale settings
    in
    case status of
        "paid" ->
            Lists.paid locale

        "issued" ->
            Lists.issued locale

        "credited" ->
            Lists.credited locale

        "written_off" ->
            Credits.writtenOff locale

        _ ->
            Lists.draft locale


invoiceColumns : Settings -> List (Table.Column Api.Invoices.InvoiceRow Msg)
invoiceColumns settings =
    let
        locale =
            Settings.locale settings

        numberOf i =
            if String.isEmpty i.number then
                Lists.draft locale

            else
                i.number
    in
    [ Table.text (Table.columnId "number")
        (Lists.number locale)
        numberOf
        [ Table.width 130, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail i.id))) (numberOf i)) ]
    , Table.text (Table.columnId "issueDate") (Lists.issueDate locale) (\i -> Ui.date settings i.issueDate) [ Table.width 130 ]
    , Table.text (Table.columnId "dueDate") (Lists.due locale) (\i -> Ui.date settings i.dueDate) [ Table.width 130 ]
    , Table.money (Table.columnId "gross") (Lists.gross locale) .gross []
    , Table.money (Table.columnId "outstanding") (Lists.outstanding locale) .outstanding []
    , Table.badge (Table.columnId "status")
        (Lists.status locale)
        (\i ->
            if i.overdue then
                ( Theme.Danger, Lists.overdue locale )

            else
                ( statusTone i.status, statusName settings i.status )
        )
        []
    ]


invoicesPanel : Settings -> Model -> Html Msg
invoicesPanel settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (Words.tabInvoices locale), Card.headingLevel 2, Card.id "customer-invoices-card" ]
        [ Table.view InvoiceTableMsg
            [ Table.ariaLabel (Words.tabInvoices locale)
            , Table.settings settings
            , Table.columns (invoiceColumns settings)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.map Tuple.first model.invoices)
            , Table.onRetry ReloadInvoices
            , Table.emptyState [ EmptyState.title (Words.noInvoices locale) ]
            ]
            model.invoiceTable
        ]



-- STATEMENT


statementColumns : Settings -> List (Table.Column Api.Customers.StatementItem Msg)
statementColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "number")
        (Lists.number locale)
        .number
        [ Table.width 130, Table.unsortable, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.InvoiceDetail i.invoiceId))) i.number) ]
    , Table.text (Table.columnId "issueDate") (Lists.issueDate locale) (\i -> Ui.date settings i.issueDate) [ Table.width 130, Table.unsortable ]
    , Table.text (Table.columnId "dueDate") (Lists.due locale) (\i -> Ui.date settings i.dueDate) [ Table.width 130, Table.unsortable ]
    , Table.money (Table.columnId "outstanding") (Lists.outstanding locale) .outstanding [ Table.unsortable ]
    , Table.money (Table.columnId "base") (Words.statementBase locale) .base [ Table.unsortable ]
    , Table.money (Table.columnId "running") (Words.statementBalance locale) .running [ Table.unsortable ]
    ]


statementPanel : Settings -> Model -> Html Msg
statementPanel settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (Words.statementLabel locale), Card.headingLevel 2, Card.id "customer-statement-card" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ DateRangePicker.view RangeMsg
                    [ DateRangePicker.label (Lists.dateFrom locale ++ " - " ++ Lists.dateTo locale)
                    , DateRangePicker.settings settings
                    ]
                    model.range
                , Button.view
                    [ Button.icon Icon.receipt
                    , Button.id "customer-statement-print"
                    , Button.href (Link.internal (Route.href (Route.PrintStatement model.id) ++ Kit.query (rangeQuery model.days)))
                    , Button.newTab
                    , Button.settings settings
                    ]
                    (R.printStatement locale)
                ]
            , Table.view StatementTableMsg
                [ Table.ariaLabel (Words.statementLabel locale)
                , Table.settings settings
                , Table.columns (statementColumns settings)
                , Table.rowId Ids.int .invoiceId
                , Table.remote (Remote.map .items model.statement)
                , Table.onRetry ReloadStatement
                , Table.emptyState [ EmptyState.title (Words.noOpenItems locale) ]
                ]
                model.statementTable
            ]
        ]



-- HISTORY


historyPanel : Settings -> Model -> Html Msg
historyPanel settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (Words.tabHistory locale), Card.headingLevel 2, Card.id "customer-history-card" ]
        [ Timeline.viewRemote
            [ Timeline.settings settings
            , Timeline.ariaLabel (Words.tabHistory locale)
            , Timeline.headingLevel 3
            , Timeline.emptyTitle (Words.noHistory locale)
            , Timeline.onRetry
                (if Remote.isFailed model.detail then
                    Reload

                 else
                    ReloadInvoices
                )
            ]
            (Remote.map2 (\d ( invoices, _ ) -> events settings d invoices) model.detail model.invoices)
        ]


{-| The documents and the changes of the record, newest first.
-}
events : Settings -> Api.Customers.Detail -> List Api.Invoices.InvoiceRow -> List (Timeline.Event Msg)
events settings d invoices =
    let
        locale =
            Settings.locale settings

        changes =
            List.map
                (\e ->
                    Timeline.event ("change-" ++ String.fromInt e.id) e.at (Copy.Trail.action locale e.action)
                        |> Timeline.withDescription (Copy.Trail.detail locale e.detail)
                        |> Timeline.withAuthor e.userName
                        |> History.moment e.at
                )
                (List.reverse d.trail)

        documents =
            invoices
                |> List.filter (\i -> not (String.isEmpty i.number))
                |> List.filterMap
                    (\i ->
                        History.onDay i.issueDate
                            (\day ->
                                Timeline.dayEvent ("invoice-" ++ String.fromInt i.id)
                                    day
                                    (if i.kind == "credit_note" then
                                        Words.creditNoteIssued locale i.number

                                     else
                                        Words.invoiceIssued locale i.number
                                    )
                                    |> Timeline.withDescription (Ui.money settings i.gross)
                                    |> Timeline.withHref (Route.href (Route.InvoiceDetail i.id))
                            )
                    )
    in
    History.newestFirst settings (documents ++ changes)
