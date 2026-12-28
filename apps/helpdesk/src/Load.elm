module Load exposing (addressChanged, enter, loadPage, refreshed)

{-| Opening a page: what each route asks the server for, and the live refresh of the pages
that show tickets. A page the role may not open asks for nothing.
-}

import Answer exposing (fromAdmin, fromAudit, fromAutomationRuns, fromCustomer, fromCustomers, fromMacros, fromOrganisations, fromSla, fromTickets, fromViews)
import Api
import Api.Session as Session
import Context
import Klar.AppShell as AppShell
import Klar.Remote as Remote
import Klar.Settings as Settings
import Live
import Page.Admin
import Page.ArticleEdit
import Page.Audit
import Page.Automation
import Page.AutomationRuns
import Page.Customer
import Page.CustomerForm
import Page.CustomerImport
import Page.Customers
import Page.Dashboard
import Page.Help
import Page.Inbox
import Page.Kb
import Page.Macro
import Page.Macros
import Page.Organisation
import Page.OrganisationForm
import Page.Organisations
import Page.Print
import Page.Reports
import Page.Search
import Page.Settings
import Page.Shifts
import Page.Sla
import Page.Survey
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Route exposing (Route(..))
import Types exposing (Model, Msg(..), Session(..))
import View exposing (canDo, context, locale, navigation)


enter : Route -> Model -> ( Model, Cmd Msg )
enter route model0 =
    let
        model =
            { model0
                | route = route
                , shell = AppShell.setPage (navigation model0.settings (canDo model0) model0.inbox) (Route.key route) model0.shell
                , notice = Nothing
            }
    in
    case ( model.route, model.session ) of
        ( Survey token, _ ) ->
            -- the customer's page: with or without a session
            let
                ( survey, cmd ) =
                    Page.Survey.open (locale model) token model.survey
            in
            ( { model | survey = survey }, Cmd.map SurveyMsg cmd )

        ( Help token, _ ) ->
            let
                ( help, cmd ) =
                    Page.Help.open (locale model) token model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        ( _, SignedIn user ) ->
            loadPage user model

        _ ->
            ( model, Cmd.none )


{-| An address: the page of the route is opened, unless a list only got another query while it
stays on the screen. Opening it again would ask for its rows once more after every search.
-}
addressChanged : Route -> Model -> ( Model, Cmd Msg )
addressChanged route before =
    let
        model =
            if route == before.route then
                before

            else
                { before | opened = before.opened + 1 }

        arrived =
            { model | route = route }
    in
    case ( model.session, model.route, route ) of
        ( SignedIn user, Tickets _, Tickets query ) ->
            fromTickets (Page.Tickets.addressChanged (context arrived user) query model.tickets) arrived

        ( SignedIn _, Customers _, Customers query ) ->
            fromCustomers (Page.Customers.addressChanged (locale model) query model.customers) arrived

        ( SignedIn _, Organisations _, Organisations query ) ->
            fromOrganisations (Page.Organisations.addressChanged (locale model) query model.organisations) arrived

        _ ->
            enter route model


{-| A page the role may not open is not loaded: it shows No access and asks for nothing.
-}
loadPage : Session.User -> Model -> ( Model, Cmd Msg )
loadPage user model =
    let
        lacking =
            Route.permission model.route
                |> Maybe.map (\permission -> not (List.member permission user.permissions))
                |> Maybe.withDefault False
    in
    if lacking then
        ( model, Cmd.none )

    else
        loadAllowed user model


loadAllowed : Session.User -> Model -> ( Model, Cmd Msg )
loadAllowed user model =
    let
        l =
            locale model

        ctx =
            context model user
    in
    case model.route of
        Dashboard ->
            let
                ( dashboard, cmd ) =
                    Page.Dashboard.open ctx model.dashboard
            in
            ( { model | dashboard = dashboard }, Cmd.map DashboardMsg cmd )

        ReportSla address ->
            openReport Page.Reports.SlaReport address ctx model

        ReportVolume address ->
            openReport Page.Reports.VolumeReport address ctx model

        ReportCsat address ->
            openReport Page.Reports.CsatReport address ctx model

        ReportAgents address ->
            openReport Page.Reports.AgentsReport address ctx model

        Inbox view selected ->
            let
                ( inbox, inboxCmd ) =
                    Page.Inbox.open l view selected model.inbox

                ( ticket, ticketCmd ) =
                    case selected of
                        Just id ->
                            if id == model.ticket.id && Remote.toMaybe model.ticket.detail /= Nothing then
                                ( model.ticket, Cmd.none )

                            else
                                Page.Ticket.open ctx id model.ticket

                        Nothing ->
                            ( model.ticket, Cmd.none )
            in
            ( { model | inbox = inbox, ticket = ticket }, Cmd.batch [ Cmd.map InboxMsg inboxCmd, Cmd.map TicketMsg ticketCmd ] )

        Macros ->
            fromMacros (Page.Macros.open model.settings model.macroPage) model

        MacroNew ->
            fromMacros (Page.Macros.openEditor model.settings Page.Macro.New model.macroPage) model

        MacroEdit id ->
            fromMacros (Page.Macros.openEditor model.settings (Page.Macro.Edit id) model.macroPage) model

        Views ->
            fromViews (Page.Views.open model.settings (Page.Tickets.query model.tickets) model.views) model

        Sla place ->
            fromSla (Page.Sla.open ctx place model.sla) model

        Kb selected ->
            openKb (Page.Kb.openList ctx selected model.kb) model

        KbArticle id ->
            openKb (Page.Kb.openArticle l id model.kb) model

        KbNew ->
            openKb (Page.Kb.openEdit l Page.ArticleEdit.New model.kb) model

        KbEdit id ->
            openKb (Page.Kb.openEdit l (Page.ArticleEdit.Edit id) model.kb) model

        KbHistory id ->
            openKb (Page.Kb.openHistory l id model.kb) model

        Search text ->
            let
                ( search, cmd ) =
                    Page.Search.open l text model.search
            in
            ( { model | search = search }, Cmd.map SearchMsg cmd )

        Print id ->
            let
                ( print, cmd ) =
                    Page.Print.open ctx id model.print
            in
            ( { model | print = print }, Cmd.map PrintMsg cmd )

        Notifications ->
            ( model, Cmd.map LiveMsg (Live.refreshFeed (Settings.locale model.settings)) )

        Settings ->
            ( { model | settingsPage = Page.Settings.open user model.settingsPage }, Cmd.none )

        Users ->
            fromAdmin (Page.Admin.open l Users model.admin) model

        UserEdit id ->
            fromAdmin (Page.Admin.open l (UserEdit id) model.admin) model

        Roles ->
            fromAdmin (Page.Admin.open l Roles model.admin) model

        Queues ->
            fromAdmin (Page.Admin.open l Queues model.admin) model

        Tags ->
            fromAdmin (Page.Admin.open l Tags model.admin) model

        Topics ->
            fromAdmin (Page.Admin.open l Topics model.admin) model

        Audit ->
            fromAudit (Page.Audit.open l model.audit) model

        AutomationRuns ->
            fromAutomationRuns (Page.AutomationRuns.open l model.automationRuns) model

        Automations ->
            fromAutomationRuns (Page.AutomationRuns.openList l model.automationRuns) model

        AutomationNew ->
            fromAutomationRuns (Page.AutomationRuns.openWizard l Page.Automation.New model.automationRuns) model

        AutomationEdit id ->
            fromAutomationRuns (Page.AutomationRuns.openWizard l (Page.Automation.Edit id) model.automationRuns) model

        Tickets query ->
            fromTickets (Page.Tickets.open ctx query model.tickets) model

        Ticket id ->
            let
                ( ticket, cmd ) =
                    Page.Ticket.open ctx id model.ticket
            in
            ( { model | ticket = ticket }, Cmd.map TicketMsg cmd )

        TicketAssist id ->
            let
                ( ticket, cmd ) =
                    Page.Ticket.openAssistant ctx id model.ticket
            in
            ( { model | ticket = ticket }, Cmd.map TicketMsg cmd )

        TicketMerge id target ->
            let
                ( ticket, cmd ) =
                    Page.Ticket.openMerge ctx id target model.ticket
            in
            ( { model | ticket = ticket }, Cmd.map TicketMsg cmd )

        NewTicket ->
            let
                ( newTicket, cmd ) =
                    Page.TicketNew.open l model.newTicket
            in
            ( { model | newTicket = newTicket }, Cmd.map NewTicketMsg cmd )

        CustomerNew ->
            openCustomerForm Page.CustomerForm.New model

        CustomerEdit id ->
            openCustomerForm (Page.CustomerForm.Edit id) model

        Shifts query ->
            let
                ( shifts, cmd ) =
                    Page.Shifts.open ctx query model.shifts
            in
            ( { model | shifts = shifts }, Cmd.map ShiftsMsg cmd )

        CustomerImport ->
            ( { model | customerImport = Page.CustomerImport.open model.customerImport }, Cmd.none )

        Customers query ->
            fromCustomers (Page.Customers.openList l query model.customers) model

        Customer id ->
            fromCustomer (Page.Customer.open l id model.customer) model

        Organisations query ->
            fromOrganisations (Page.Organisations.openList l query model.organisations) model

        Organisation id ->
            let
                ( organisation, cmd ) =
                    Page.Organisation.open ctx id model.organisation
            in
            ( { model | organisation = organisation }, Cmd.map OrganisationMsg cmd )

        OrganisationNew ->
            openOrganisationForm ctx Page.OrganisationForm.newId model

        OrganisationEdit id ->
            openOrganisationForm ctx id model

        _ ->
            ( model, Cmd.none )


openKb : ( Page.Kb.State, Cmd Page.Kb.Msg ) -> Model -> ( Model, Cmd Msg )
openKb ( kb, cmd ) model =
    ( { model | kb = kb }, Cmd.map KbMsg cmd )


openReport : Page.Reports.Kind -> String -> Context.Context -> Model -> ( Model, Cmd Msg )
openReport kind address ctx model =
    let
        ( reports, cmd ) =
            Page.Reports.open ctx kind address model.reports
    in
    ( { model | reports = reports }, Cmd.map ReportsMsg cmd )


openOrganisationForm : Context.Context -> Int -> Model -> ( Model, Cmd Msg )
openOrganisationForm ctx id model =
    let
        ( organisationForm, cmd ) =
            Page.OrganisationForm.open ctx id model.organisationForm
    in
    ( { model | organisationForm = organisationForm }, Cmd.map OrganisationFormMsg cmd )


openCustomerForm : Page.CustomerForm.Target -> Model -> ( Model, Cmd Msg )
openCustomerForm target model =
    let
        ( customerForm, cmd ) =
            Page.CustomerForm.open (locale model) target model.customerForm
    in
    ( { model | customerForm = customerForm }, Cmd.map CustomerFormMsg cmd )


{-| The server says these kinds of record changed: the page that shows tickets asks again
(its rows stay until the answer comes; a ticket page keeps the reply box and its draft).
-}
refreshed : List String -> Cmd Msg -> Model -> ( Model, Cmd Msg )
refreshed entities cmd0 model =
    let
        -- The inbox asks for its own counts; elsewhere the navigation shows them.
        cmd =
            case ( model.session, model.route ) of
                ( _, Inbox _ _ ) ->
                    cmd0

                ( SignedIn _, _ ) ->
                    if List.member "ticket" entities then
                        Cmd.batch [ cmd0, Cmd.map InboxMsg (Page.Inbox.badges (locale model)) ]

                    else
                        cmd0

                _ ->
                    cmd0
    in
    case ( model.session, List.member "ticket" entities ) of
        ( SignedIn user, True ) ->
            case model.route of
                Ticket _ ->
                    ( model, Cmd.batch [ cmd, Cmd.map TicketMsg (Page.Ticket.refresh (context model user) model.ticket) ] )

                TicketAssist _ ->
                    ( model, Cmd.batch [ cmd, Cmd.map TicketMsg (Page.Ticket.refresh (context model user) model.ticket) ] )

                Dashboard ->
                    reload user cmd model

                Inbox _ _ ->
                    let
                        ( inbox, more ) =
                            Page.Inbox.refresh (locale model) model.inbox
                    in
                    ( { model | inbox = inbox }
                    , Cmd.batch [ cmd, Cmd.map InboxMsg more, Cmd.map TicketMsg (Page.Ticket.refresh (context model user) model.ticket) ]
                    )

                Tickets address ->
                    let
                        ( next, more ) =
                            fromTickets (Page.Tickets.refresh (context model user) address model.tickets) model
                    in
                    ( next, Cmd.batch [ cmd, more ] )

                _ ->
                    ( model, cmd )

        _ ->
            ( model, cmd )


reload : Session.User -> Cmd Msg -> Model -> ( Model, Cmd Msg )
reload user cmd model =
    let
        ( next, more ) =
            loadPage user model
    in
    ( next, Cmd.batch [ cmd, more ] )
