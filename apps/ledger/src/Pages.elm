module Pages exposing (Model, Msg, close, enter, init, isDirty, liveUnread, overlays, pauseLive, shortcuts, subscriptions, update, view)

{-| Every screen of the application except the shell, the sign-in and the settings: the four
list pages, which keep their state while the person moves around, and the one detail or form
page that is open, which is made fresh each time its route is entered. `Main` keeps the
session and the shell and hands the rest to this module; what a page asks of `Main` (leave the
session, go to an address) comes back as an `Effect`.
-}

import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Overlay as Overlay
import Klar.Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Ledger.Live as Live
import Page.AccountForm
import Page.AccountLedger
import Page.Accounts
import Page.Audit
import Page.BalanceSheet
import Page.Bank
import Page.BankImport
import Page.Bill
import Page.BillForm
import Page.Bills
import Page.Budget
import Page.Customer
import Page.CustomerForm
import Page.Customers
import Page.Dashboard
import Page.Invoice
import Page.InvoiceEditor
import Page.InvoicePrint
import Page.Invoices
import Page.Journal
import Page.JournalEntry
import Page.JournalNew
import Page.Period
import Page.Periods
import Page.Profile
import Page.ProfitLoss
import Page.Reconcile
import Page.Search
import Page.Setup
import Page.Supplier
import Page.SupplierForm
import Page.Suppliers
import Page.TrialBalance
import Page.VatReturn
import Page.VatTerms
import Route exposing (Route)
import Ui exposing (Effect(..))


{-| The open detail or form page.
-}
type Page
    = NoPage
    | AccountLedgerPage Page.AccountLedger.Model
    | AccountFormPage Page.AccountForm.Model
    | CustomerPage Page.Customer.Model
    | CustomerFormPage Page.CustomerForm.Model
    | SupplierFormPage Page.SupplierForm.Model
    | BillPage Page.Bill.Model
    | BillFormPage Page.BillForm.Model
    | SupplierPage Page.Supplier.Model
    | EntryPage Page.JournalEntry.Model
    | EntryNewPage Page.JournalNew.Model
    | InvoicePage Page.Invoice.Model
    | InvoiceEditorPage Page.InvoiceEditor.Model
    | InvoicePrintPage Page.InvoicePrint.Model
    | DashboardPage Page.Dashboard.Model
    | PeriodsPage Page.Periods.Model
    | PeriodPage Page.Period.Model
    | AuditPage Page.Audit.Model
    | SetupPage Page.Setup.Model
    | ProfilePage Page.Profile.Model
    | BankPage Page.Bank.Model
    | BankImportPage Page.BankImport.Model
    | ReconcilePage Page.Reconcile.Model
    | SearchPage Page.Search.Model
    | TrialBalancePage Page.TrialBalance.Model
    | VatTermsPage Page.VatTerms.Model
    | VatReturnPage Page.VatReturn.Model
    | ProfitLossPage Page.ProfitLoss.Model
    | BudgetPage Page.Budget.Model
    | BalanceSheetPage Page.BalanceSheet.Model


type alias Model =
    { accounts : Page.Accounts.Model
    , journal : Page.Journal.Model
    , customers : Page.Customers.Model
    , suppliers : Page.Suppliers.Model
    , bills : Page.Bills.Model
    , invoices : Page.Invoices.Model
    , page : Page
    , here : Route
    , live : Live.Model
    }


type Msg
    = LiveMsg Live.Msg
    | AccountsMsg Page.Accounts.Msg
    | JournalMsg Page.Journal.Msg
    | CustomersMsg Page.Customers.Msg
    | SuppliersMsg Page.Suppliers.Msg
    | BillsMsg Page.Bills.Msg
    | BillMsg Page.Bill.Msg
    | BillFormMsg Page.BillForm.Msg
    | InvoicesMsg Page.Invoices.Msg
    | AccountLedgerMsg Page.AccountLedger.Msg
    | AccountFormMsg Page.AccountForm.Msg
    | CustomerMsg Page.Customer.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | SupplierFormMsg Page.SupplierForm.Msg
    | SupplierMsg Page.Supplier.Msg
    | EntryMsg Page.JournalEntry.Msg
    | EntryNewMsg Page.JournalNew.Msg
    | InvoiceMsg Page.Invoice.Msg
    | InvoiceEditorMsg Page.InvoiceEditor.Msg
    | InvoicePrintMsg Page.InvoicePrint.Msg
    | DashboardMsg Page.Dashboard.Msg
    | PeriodsMsg Page.Periods.Msg
    | PeriodMsg Page.Period.Msg
    | AuditMsg Page.Audit.Msg
    | SetupMsg Page.Setup.Msg
    | ProfileMsg Page.Profile.Msg
    | BankMsg Page.Bank.Msg
    | BankImportMsg Page.BankImport.Msg
    | ReconcileMsg Page.Reconcile.Msg
    | SearchMsg Page.Search.Msg
    | TrialBalanceMsg Page.TrialBalance.Msg
    | VatTermsMsg Page.VatTerms.Msg
    | VatReturnMsg Page.VatReturn.Msg
    | ProfitLossMsg Page.ProfitLoss.Msg
    | BudgetMsg Page.Budget.Msg
    | BalanceSheetMsg Page.BalanceSheet.Msg


init : Model
init =
    { accounts = Page.Accounts.init
    , journal = Page.Journal.init
    , customers = Page.Customers.init
    , suppliers = Page.Suppliers.init
    , bills = Page.Bills.init
    , invoices = Page.Invoices.init
    , page = NoPage
    , here = Route.Dashboard
    , live = Live.init
    }


{-| Unsaved typing in the open form, for the application's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty model =
    case model.page of
        SupplierFormPage page ->
            Page.SupplierForm.isDirty page

        BillFormPage page ->
            Page.BillForm.isDirty page

        CustomerFormPage page ->
            Page.CustomerForm.isDirty page

        AccountFormPage page ->
            Page.AccountForm.isDirty page

        EntryNewPage page ->
            Page.JournalNew.isDirty page

        InvoiceEditorPage page ->
            Page.InvoiceEditor.isDirty page

        BudgetPage page ->
            Page.Budget.isDirty page

        SetupPage page ->
            Page.Setup.isDirty page

        _ ->
            False


{-| The keys of the open page, in the message of the application (`wrap`): the journal grid's
and the reconciliation workbench's. Every other page has none of its own.
-}
shortcuts : (Msg -> msg) -> Settings -> Model -> List (Shortcut.Shortcut msg)
shortcuts wrap settings model =
    case model.page of
        EntryNewPage _ ->
            Page.JournalNew.shortcuts (EntryNewMsg >> wrap) settings

        ReconcilePage _ ->
            Page.Reconcile.shortcuts (ReconcileMsg >> wrap) settings

        _ ->
            []


{-| How many notifications the last poll counted as unread.
-}
liveUnread : Model -> Int
liveUnread model =
    Live.unread model.live


{-| The Live mark's pause.
-}
pauseLive : Bool -> Msg
pauseLive paused =
    LiveMsg (Live.pause paused)


subscriptions : Settings -> Model -> Sub Msg
subscriptions settings model =
    Sub.batch [ Sub.map LiveMsg (Live.subscriptions model.live), pageSubscriptions settings model ]


pageSubscriptions : Settings -> Model -> Sub Msg
pageSubscriptions settings model =
    case model.page of
        BankImportPage page ->
            Sub.map BankImportMsg (Page.BankImport.subscriptions page)

        _ ->
            Sub.none


{-| Leave the open detail or form page (the route is not one the person may open).
-}
close : Model -> Model
close model =
    { model | page = NoPage }



-- UPDATE


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case ( msg, model.page ) of
        ( LiveMsg inner, _ ) ->
            let
                ( live, cmd, entities ) =
                    Live.update inner model.live

                ( next, refreshCmd, effect ) =
                    refreshFor entities { model | live = live }
            in
            ( next, Cmd.batch [ Cmd.map LiveMsg cmd, refreshCmd ], effect )

        ( AccountsMsg inner, _ ) ->
            Page.Accounts.update inner model.accounts |> listed (\next -> { model | accounts = next }) AccountsMsg

        ( JournalMsg inner, _ ) ->
            Page.Journal.update settings inner model.journal |> listed (\next -> { model | journal = next }) JournalMsg

        ( SuppliersMsg inner, _ ) ->
            Page.Suppliers.update settings inner model.suppliers |> listed (\next -> { model | suppliers = next }) SuppliersMsg

        ( BillsMsg inner, _ ) ->
            Page.Bills.update settings inner model.bills |> listed (\next -> { model | bills = next }) BillsMsg

        ( BillMsg inner, BillPage page ) ->
            embed BillPage BillMsg (Page.Bill.update settings inner page) model

        ( BillFormMsg inner, BillFormPage page ) ->
            embed BillFormPage BillFormMsg (Page.BillForm.update settings inner page) model

        ( SupplierMsg inner, SupplierPage page ) ->
            embed SupplierPage SupplierMsg (Page.Supplier.update inner page) model

        ( SupplierFormMsg inner, SupplierFormPage page ) ->
            embed SupplierFormPage SupplierFormMsg (Page.SupplierForm.update settings inner page) model

        ( CustomersMsg inner, _ ) ->
            Page.Customers.update settings inner model.customers |> listed (\next -> { model | customers = next }) CustomersMsg

        ( InvoicesMsg inner, _ ) ->
            Page.Invoices.update settings inner model.invoices |> listed (\next -> { model | invoices = next }) InvoicesMsg

        ( AccountLedgerMsg inner, AccountLedgerPage page ) ->
            embed AccountLedgerPage AccountLedgerMsg (Page.AccountLedger.update inner page) model

        ( AccountFormMsg inner, AccountFormPage page ) ->
            embed AccountFormPage AccountFormMsg (Page.AccountForm.update settings inner page) model

        ( CustomerMsg inner, CustomerPage page ) ->
            embed CustomerPage CustomerMsg (Page.Customer.update settings inner page) model

        ( CustomerFormMsg inner, CustomerFormPage page ) ->
            embed CustomerFormPage CustomerFormMsg (Page.CustomerForm.update settings inner page) model

        ( EntryMsg inner, EntryPage page ) ->
            embed EntryPage EntryMsg (Page.JournalEntry.update settings inner page) model

        ( EntryNewMsg inner, EntryNewPage page ) ->
            embed EntryNewPage EntryNewMsg (Page.JournalNew.update settings inner page) model

        ( InvoiceEditorMsg inner, InvoiceEditorPage page ) ->
            embed InvoiceEditorPage InvoiceEditorMsg (Page.InvoiceEditor.update settings inner page) model

        ( InvoiceMsg inner, InvoicePage page ) ->
            embed InvoicePage InvoiceMsg (Page.Invoice.update settings inner page) model

        ( InvoicePrintMsg inner, InvoicePrintPage page ) ->
            embed InvoicePrintPage InvoicePrintMsg (Page.InvoicePrint.update inner page) model

        ( DashboardMsg inner, DashboardPage page ) ->
            embed DashboardPage DashboardMsg (Page.Dashboard.update inner page) model

        ( PeriodMsg inner, PeriodPage page ) ->
            embed PeriodPage PeriodMsg (Page.Period.update settings inner page) model

        ( PeriodsMsg inner, PeriodsPage page ) ->
            embed PeriodsPage PeriodsMsg (Page.Periods.update settings inner page) model

        ( BankMsg inner, BankPage page ) ->
            embed BankPage BankMsg (Page.Bank.update inner page) model

        ( SearchMsg inner, SearchPage page ) ->
            embed SearchPage SearchMsg (Page.Search.update inner page) model

        ( ReconcileMsg inner, ReconcilePage page ) ->
            embed ReconcilePage ReconcileMsg (Page.Reconcile.update settings inner page) model

        ( BankImportMsg inner, BankImportPage page ) ->
            embed BankImportPage BankImportMsg (Page.BankImport.update settings inner page) model

        ( VatTermsMsg inner, VatTermsPage page ) ->
            embed VatTermsPage VatTermsMsg (Page.VatTerms.update inner page) model

        ( VatReturnMsg inner, VatReturnPage page ) ->
            embed VatReturnPage VatReturnMsg (Page.VatReturn.update settings inner page) model

        ( TrialBalanceMsg inner, TrialBalancePage page ) ->
            embed TrialBalancePage TrialBalanceMsg (Page.TrialBalance.update inner page) model

        ( BudgetMsg inner, BudgetPage page ) ->
            embed BudgetPage BudgetMsg (Page.Budget.update settings inner page) model

        ( ProfitLossMsg inner, ProfitLossPage page ) ->
            embed ProfitLossPage ProfitLossMsg (Page.ProfitLoss.update inner page) model

        ( BalanceSheetMsg inner, BalanceSheetPage page ) ->
            embed BalanceSheetPage BalanceSheetMsg (Page.BalanceSheet.update inner page) model

        ( AuditMsg inner, AuditPage page ) ->
            embed AuditPage AuditMsg (Page.Audit.update inner page) model

        ( SetupMsg inner, SetupPage page ) ->
            embed SetupPage SetupMsg (Page.Setup.update settings inner page) model

        ( ProfileMsg inner, ProfilePage page ) ->
            embed ProfilePage ProfileMsg (Page.Profile.update settings inner page) model

        _ ->
            ( model, Cmd.none, NoEffect )


{-| The pages that show what somebody else changed ask again. The old rows stay on screen; an open
dialog, the typing in a field and the scroll position are not touched.
-}
refreshFor : List String -> Model -> ( Model, Cmd Msg, Effect )
refreshFor entities model =
    let
        touched names =
            List.any (\name -> List.member name entities) names
    in
    case ( model.page, model.here ) of
        ( DashboardPage page, _ ) ->
            if touched [ "invoice", "bill", "journal", "bank_transaction", "bank_import", "bank_batch", "period", "vat_return", "rates" ] then
                Page.Dashboard.refresh page |> (\( next, cmd ) -> ( { model | page = DashboardPage next }, Cmd.map DashboardMsg cmd, NoEffect ))

            else
                ( model, Cmd.none, NoEffect )

        ( NoPage, Route.Invoices ) ->
            if touched [ "invoice", "bank_transaction", "bank_batch" ] then
                Page.Invoices.refresh model.invoices |> listed (\next -> { model | invoices = next }) InvoicesMsg

            else
                ( model, Cmd.none, NoEffect )

        _ ->
            ( model, Cmd.none, NoEffect )


{-| The answer of a list page: its model, its command, and what it asked of `Main`.
-}
listed : (pageModel -> Model) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> ( Model, Cmd Msg, Effect )
listed set toMsg ( next, cmd, effect ) =
    ( set next, Cmd.map toMsg cmd, effect )


{-| The answer of a detail or form page.
-}
embed : (pageModel -> Page) -> (pageMsg -> Msg) -> ( pageModel, Cmd pageMsg, Effect ) -> Model -> ( Model, Cmd Msg, Effect )
embed toPage toMsg ( next, cmd, effect ) model =
    ( { model | page = toPage next }, Cmd.map toMsg cmd, effect )


{-| The answer of a detail page that starts from the given model.
-}
embedIn : (pageModel -> Page) -> (pageMsg -> Msg) -> Model -> ( pageModel, Cmd pageMsg, Effect ) -> ( Model, Cmd Msg, Effect )
embedIn toPage toMsg fresh ( next, cmd, effect ) =
    ( { fresh | page = toPage next }, Cmd.map toMsg cmd, effect )


{-| The screen of a route is opened: a list page keeps its state and reads the address's query,
every other page starts fresh with `seed` for its idempotency keys.
-}
enter : List String -> String -> Settings -> String -> Route -> Model -> ( Model, Cmd Msg, Effect )
enter permissions seed settings query route model =
    let
        ( opened, cmd, effect ) =
            openRoute permissions seed settings query route model

        ( live, liveCmd ) =
            Live.start opened.live
    in
    ( { opened | here = route, live = live }, Cmd.batch [ cmd, Cmd.map LiveMsg liveCmd ], effect )


openRoute : List String -> String -> Settings -> String -> Route -> Model -> ( Model, Cmd Msg, Effect )
openRoute permissions seed settings query route model =
    let
        fresh =
            { model | page = NoPage }

        open toPage toMsg ( page, cmd ) =
            ( { fresh | page = toPage page }, Cmd.map toMsg cmd, NoEffect )

        setup =
            Page.Setup.enter seed
                query
                route
                (case model.page of
                    SetupPage page ->
                        Just page

                    _ ->
                        Nothing
                )
                |> embedIn SetupPage SetupMsg fresh
    in
    case route of
        Route.AccountNew ->
            Page.AccountForm.init seed Page.AccountForm.New Nothing query |> open AccountFormPage AccountFormMsg

        Route.AccountDetail id ->
            case model.page of
                AccountLedgerPage page ->
                    if Page.AccountLedger.isFor id page then
                        -- the same account at another range: keep what is loaded
                        Page.AccountLedger.enter query page |> embedIn AccountLedgerPage AccountLedgerMsg fresh

                    else
                        Page.AccountLedger.enter query (Page.AccountLedger.init id) |> embedIn AccountLedgerPage AccountLedgerMsg fresh

                _ ->
                    Page.AccountLedger.enter query (Page.AccountLedger.init id) |> embedIn AccountLedgerPage AccountLedgerMsg fresh

        Route.AccountEdit id ->
            Page.AccountForm.init seed Page.AccountForm.Edit (Just id) query |> open AccountFormPage AccountFormMsg

        Route.CustomerNew ->
            Page.CustomerForm.init seed Page.CustomerForm.New Nothing |> open CustomerFormPage CustomerFormMsg

        Route.CustomerDetail id ->
            case model.page of
                CustomerPage page ->
                    if Page.Customer.isFor id page then
                        -- the same customer at another tab: keep what is loaded
                        ( { fresh | page = CustomerPage (Page.Customer.sync query page) }, Cmd.none, NoEffect )

                    else
                        Page.Customer.init seed id query |> open CustomerPage CustomerMsg

                _ ->
                    Page.Customer.init seed id query |> open CustomerPage CustomerMsg

        Route.Suppliers ->
            Page.Suppliers.enter seed query model.suppliers |> listed (\next -> { fresh | suppliers = next }) SuppliersMsg

        Route.Bills ->
            Page.Bills.enter seed query model.bills |> listed (\next -> { fresh | bills = next }) BillsMsg

        Route.BillDetail id ->
            Page.Bill.init seed id |> open BillPage BillMsg

        Route.BillNew ->
            Page.BillForm.init seed settings Page.BillForm.New Nothing |> open BillFormPage BillFormMsg

        Route.BillEdit id ->
            Page.BillForm.init seed settings Page.BillForm.Edit (Just id) |> open BillFormPage BillFormMsg

        Route.SupplierDetail id ->
            Page.Supplier.init id |> open SupplierPage SupplierMsg

        Route.SupplierNew ->
            Page.SupplierForm.init seed Page.SupplierForm.New Nothing |> open SupplierFormPage SupplierFormMsg

        Route.SupplierEdit id ->
            Page.SupplierForm.init seed Page.SupplierForm.Edit (Just id) |> open SupplierFormPage SupplierFormMsg

        Route.CustomerEdit id ->
            Page.CustomerForm.init seed Page.CustomerForm.Edit (Just id) |> open CustomerFormPage CustomerFormMsg

        Route.JournalDetail id ->
            Page.JournalEntry.init seed settings id |> open EntryPage EntryMsg

        Route.JournalNew ->
            Page.JournalNew.init seed settings query |> open EntryNewPage EntryNewMsg

        Route.InvoiceNew ->
            Page.InvoiceEditor.init seed settings Page.InvoiceEditor.New Nothing query |> open InvoiceEditorPage InvoiceEditorMsg

        Route.InvoiceEdit id ->
            Page.InvoiceEditor.init seed settings Page.InvoiceEditor.Edit (Just id) query |> open InvoiceEditorPage InvoiceEditorMsg

        Route.InvoiceDetail id ->
            Page.Invoice.init seed settings id |> open InvoicePage InvoiceMsg

        Route.PrintInvoice id ->
            Page.InvoicePrint.init id |> open InvoicePrintPage InvoicePrintMsg

        Route.Periods ->
            Page.Periods.init seed |> open PeriodsPage PeriodsMsg

        Route.PeriodDetail id ->
            Page.Period.init seed id |> open PeriodPage PeriodMsg

        Route.Dashboard ->
            Page.Dashboard.init permissions |> open DashboardPage DashboardMsg

        Route.VatTerms ->
            Page.VatTerms.init |> open VatTermsPage VatTermsMsg

        Route.VatReturn term ->
            Page.VatReturn.init seed False term |> open VatReturnPage VatReturnMsg

        Route.PrintVat term ->
            Page.VatReturn.init seed True term |> open VatReturnPage VatReturnMsg

        Route.Budget year ->
            Page.Budget.init seed year |> open BudgetPage BudgetMsg

        Route.TrialBalance ->
            Page.TrialBalance.init False query |> open TrialBalancePage TrialBalanceMsg

        Route.PrintTrialBalance ->
            Page.TrialBalance.init True query |> open TrialBalancePage TrialBalanceMsg

        Route.ProfitLoss ->
            Page.ProfitLoss.init query |> open ProfitLossPage ProfitLossMsg

        Route.BalanceSheet ->
            Page.BalanceSheet.init query |> open BalanceSheetPage BalanceSheetMsg

        Route.Audit ->
            Page.Audit.init |> open AuditPage AuditMsg

        Route.Products ->
            setup

        Route.Company ->
            setup

        Route.Rates ->
            setup

        Route.Users ->
            setup

        Route.Roles ->
            setup

        Route.Profile ->
            Page.Profile.init seed |> open ProfilePage ProfileMsg

        Route.Bank ->
            Page.Bank.init |> open BankPage BankMsg

        Route.BankImport ->
            Page.BankImport.init seed |> open BankImportPage BankImportMsg

        Route.Search ->
            (case model.page of
                SearchPage page ->
                    page

                _ ->
                    Page.Search.init
            )
                |> Page.Search.enter query
                |> open SearchPage SearchMsg

        Route.Reconcile account ->
            Page.Reconcile.init seed account |> open ReconcilePage ReconcileMsg

        Route.Accounts ->
            Page.Accounts.enter query model.accounts |> listed (\next -> { fresh | accounts = next }) AccountsMsg

        Route.Journal ->
            Page.Journal.enter seed query model.journal |> listed (\next -> { fresh | journal = next }) JournalMsg

        Route.Customers ->
            Page.Customers.enter seed query model.customers |> listed (\next -> { fresh | customers = next }) CustomersMsg

        Route.Invoices ->
            Page.Invoices.enter seed query model.invoices |> listed (\next -> { fresh | invoices = next }) InvoicesMsg

        Route.Settings ->
            ( fresh, Cmd.none, NoEffect )

        Route.Notifications ->
            ( fresh, Cmd.none, NoEffect )

        Route.NotFound ->
            ( fresh, Cmd.none, NoEffect )



-- VIEW


overlays : Settings -> Model -> List (Overlay.Overlay Msg)
overlays settings model =
    -- the invoice list keeps its state, so its dialog (closed: nothing drawn) is always given
    List.map (Overlay.map InvoicesMsg) (Page.Invoices.overlays settings model.invoices)
        ++ List.map (Overlay.map BillsMsg) (Page.Bills.overlays settings model.bills)
        ++ (case model.page of
                PeriodsPage page ->
                    List.map (Overlay.map PeriodsMsg) (Page.Periods.overlays settings page)

                PeriodPage page ->
                    List.map (Overlay.map PeriodMsg) (Page.Period.overlays settings page)

                BillPage page ->
                    List.map (Overlay.map BillMsg) (Page.Bill.overlays settings page)

                InvoicePage page ->
                    List.map (Overlay.map InvoiceMsg) (Page.Invoice.overlays settings page)

                InvoiceEditorPage page ->
                    List.map (Overlay.map InvoiceEditorMsg) (Page.InvoiceEditor.overlays settings page)

                EntryPage page ->
                    List.map (Overlay.map EntryMsg) (Page.JournalEntry.overlays settings page)

                VatReturnPage page ->
                    List.map (Overlay.map VatReturnMsg) (Page.VatReturn.overlays settings page)

                ReconcilePage page ->
                    List.map (Overlay.map ReconcileMsg) (Page.Reconcile.overlays settings page)

                AuditPage page ->
                    List.map (Overlay.map AuditMsg) (Page.Audit.overlays settings page)

                SetupPage page ->
                    List.map (Overlay.map SetupMsg) (Page.Setup.overlays settings page)

                _ ->
                    []
           )


{-| The screen of a route, for a person who may open it. `allowed` is the permission list and
`userName` the person signed in (the periods page signs its close with it).
-}
view : Context -> List String -> String -> Route -> Model -> Html Msg
view context allowed userName route model =
    let
        settings =
            context.settings
    in
    case ( route, model.page ) of
        ( Route.Accounts, _ ) ->
            Html.map AccountsMsg (Page.Accounts.view context model.accounts)

        ( Route.Journal, _ ) ->
            Html.map JournalMsg (Page.Journal.view context model.journal)

        ( Route.Suppliers, _ ) ->
            Html.map SuppliersMsg (Page.Suppliers.view context model.suppliers)

        ( Route.Bills, _ ) ->
            Html.map BillsMsg (Page.Bills.view context model.bills)

        ( _, BillPage page ) ->
            Html.map BillMsg (Page.Bill.view settings allowed page)

        ( _, BillFormPage page ) ->
            Html.map BillFormMsg (Page.BillForm.view settings page)

        ( _, SupplierPage page ) ->
            Html.map SupplierMsg (Page.Supplier.view settings allowed page)

        ( _, SupplierFormPage page ) ->
            Html.map SupplierFormMsg (Page.SupplierForm.view settings page)

        ( Route.Customers, _ ) ->
            Html.map CustomersMsg (Page.Customers.view context model.customers)

        ( Route.Invoices, _ ) ->
            Html.map InvoicesMsg (Page.Invoices.view context model.invoices)

        ( Route.Audit, AuditPage page ) ->
            Html.map AuditMsg (Page.Audit.view settings page)

        ( _, SetupPage page ) ->
            Html.map SetupMsg (Page.Setup.view context page)

        ( Route.Profile, ProfilePage page ) ->
            Html.map ProfileMsg (Page.Profile.view settings page)

        ( _, VatTermsPage page ) ->
            Html.map VatTermsMsg (Page.VatTerms.view settings page)

        ( _, VatReturnPage page ) ->
            Html.map VatReturnMsg (Page.VatReturn.view settings allowed page)

        ( _, TrialBalancePage page ) ->
            Html.map TrialBalanceMsg (Page.TrialBalance.view settings page)

        ( _, BudgetPage page ) ->
            Html.map BudgetMsg (Page.Budget.view settings allowed page)

        ( _, ProfitLossPage page ) ->
            Html.map ProfitLossMsg (Page.ProfitLoss.view settings page)

        ( _, BalanceSheetPage page ) ->
            Html.map BalanceSheetMsg (Page.BalanceSheet.view settings page)

        ( _, BankPage page ) ->
            Html.map BankMsg (Page.Bank.view context page)

        ( _, SearchPage page ) ->
            Html.map SearchMsg (Page.Search.view context page)

        ( _, ReconcilePage page ) ->
            Html.map ReconcileMsg (Page.Reconcile.view context page)

        ( _, BankImportPage page ) ->
            Html.map BankImportMsg (Page.BankImport.view settings page)

        ( _, AccountLedgerPage page ) ->
            Html.map AccountLedgerMsg (Page.AccountLedger.view context page)

        ( _, AccountFormPage page ) ->
            Html.map AccountFormMsg (Page.AccountForm.view settings page)

        ( _, CustomerPage page ) ->
            Html.map CustomerMsg (Page.Customer.view settings allowed page)

        ( _, CustomerFormPage page ) ->
            Html.map CustomerFormMsg (Page.CustomerForm.view settings page)

        ( _, EntryPage page ) ->
            Html.map EntryMsg (Page.JournalEntry.view settings allowed page)

        ( _, EntryNewPage page ) ->
            Html.map EntryNewMsg (Page.JournalNew.view settings page)

        ( _, PeriodPage page ) ->
            Html.map PeriodMsg (Page.Period.view settings allowed userName page)

        ( _, PeriodsPage page ) ->
            Html.map PeriodsMsg (Page.Periods.view settings allowed userName page)

        ( _, DashboardPage page ) ->
            Html.map DashboardMsg (Page.Dashboard.view settings page)

        ( _, InvoiceEditorPage page ) ->
            Html.map InvoiceEditorMsg (Page.InvoiceEditor.view settings allowed page)

        ( _, InvoicePage page ) ->
            Html.map InvoiceMsg (Page.Invoice.view settings allowed page)

        ( _, InvoicePrintPage page ) ->
            Html.map InvoicePrintMsg (Page.InvoicePrint.view settings page)

        _ ->
            Html.text ""
