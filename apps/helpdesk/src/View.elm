module View exposing (canDo, context, currentUser, locale, navigation, paletteEnv, shortcuts, view)

{-| What the person sees: the document, the sign-in page, the shell with its menu and
shortcuts, and the dispatch to the screen of the route.
-}

import Api.Session as Api
import Browser
import Context exposing (Context)
import Copy
import Copy.Collision
import Copy.Customers as Copy
import Copy.Live
import Copy.Session as Copy
import Html exposing (Html)
import Keys
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Live
import Page.Admin
import Page.Audit
import Page.AutomationRuns
import Page.Customer
import Page.CustomerForm
import Page.CustomerImport
import Page.Customers
import Page.Dashboard
import Page.Help
import Page.Inbox
import Page.Inbox.Views
import Page.Kb
import Page.Macros
import Page.NoAccess
import Page.NotFound
import Page.Organisation
import Page.OrganisationForm
import Page.Organisations
import Page.Print
import Page.Reports
import Page.Search
import Page.Settings
import Page.Shifts
import Page.SignIn
import Page.Sla
import Page.Survey
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Palette
import Route exposing (Route(..))
import Route.Sla
import Types exposing (Model, Msg(..), Session(..), seed)


locale : Model -> Locale
locale model =
    Settings.locale model.settings


currentUser : Model -> Maybe Api.User
currentUser model =
    case model.session of
        SignedIn user ->
            Just user

        _ ->
            Nothing


{-| The inbox entry shows how many tickets need my reply, once that is known.
-}
withCount : Int -> SideNav.Entry Route msg -> SideNav.Entry Route msg
withCount n entry =
    if n > 0 then
        SideNav.withCount n entry

    else
        entry


{-| The side navigation. `can` is the permission check of the signed-in person: an entry
for a page the role may not open is not drawn, and a section with no entry is left out.
-}
navigation : Settings -> (String -> Bool) -> Page.Inbox.State -> List (SideNav.Entry Route msg)
navigation settings can inbox =
    let
        l =
            Settings.locale settings

        shown ( route, _ ) =
            case Route.permission route of
                Just permission ->
                    can permission

                Nothing ->
                    True

        ids =
            routeIds (List.map (\pin -> Inbox pin.key Nothing) (Page.Inbox.Views.pins inbox))

        pinned pin =
            SideNav.item ids { key = Inbox pin.key Nothing, label = pin.name, href = Route.href (Inbox pin.key Nothing) }
                |> SideNav.withIcon Icon.pin
                |> withCount pin.count

        administration =
            [ ( Macros, SideNav.item ids { key = Macros, label = Route.title l Macros, href = Route.href Macros } |> SideNav.withIcon Icon.messageSquare )
            , ( slaHome, SideNav.item ids { key = slaHome, label = Route.title l slaHome, href = Route.href slaHome } |> SideNav.withIcon Icon.shieldCheck )
            , ( Automations, SideNav.item ids { key = Automations, label = Route.title l Automations, href = Route.href Automations } |> SideNav.withIcon Icon.zap )
            , ( Audit, SideNav.item ids { key = Audit, label = Route.title l Audit, href = Route.href Audit } |> SideNav.withIcon Icon.inbox )
            , ( Users, SideNav.item ids { key = Users, label = Route.title l Users, href = Route.href Users } |> SideNav.withIcon Icon.users )
            , ( Roles, SideNav.item ids { key = Roles, label = Route.title l Roles, href = Route.href Roles } |> SideNav.withIcon Icon.shieldCheck )
            , ( Queues, SideNav.item ids { key = Queues, label = Route.title l Queues, href = Route.href Queues } |> SideNav.withIcon Icon.inbox )
            , ( Tags, SideNav.item ids { key = Tags, label = Route.title l Tags, href = Route.href Tags } |> SideNav.withIcon Icon.tag )
            , ( Topics, SideNav.item ids { key = Topics, label = Route.title l Topics, href = Route.href Topics } |> SideNav.withIcon Icon.bookmark )
            ]
                |> List.filter shown
                |> List.map Tuple.second
    in
    SideNav.section "Helpdesk"
        ([ SideNav.item ids { key = Dashboard, label = Copy.dashboardTitle l, href = Route.href Dashboard }
            |> SideNav.withIcon Icon.barChart
         , SideNav.item ids { key = Inbox "needsReply" Nothing, label = Route.title l (Inbox "" Nothing), href = Route.href (Inbox "needsReply" Nothing) }
            |> SideNav.withIcon Icon.checkCircle
            |> withCount (Page.Inbox.needsReply inbox)
         ]
            ++ List.map pinned (Page.Inbox.Views.pins inbox)
            ++ [ SideNav.item ids { key = Tickets "", label = Copy.ticketsTitle l, href = Route.href (Tickets "") }
                    |> SideNav.withIcon Icon.inbox
               , SideNav.item ids { key = Views, label = Route.title l Views, href = Route.href Views }
                    |> SideNav.withIcon Icon.search
               , SideNav.item ids { key = Customers "", label = Copy.customersTitle l, href = Route.href (Customers "") }
                    |> SideNav.withIcon Icon.users
               , SideNav.item ids { key = Organisations "", label = Copy.organisationsTitle l, href = Route.href (Organisations "") }
                    |> SideNav.withIcon Icon.building
               , SideNav.item ids { key = Kb Nothing, label = Route.title l (Kb Nothing), href = Route.href (Kb Nothing) }
                    |> SideNav.withIcon Icon.book
               , SideNav.item ids { key = Shifts "", label = Route.title l (Shifts ""), href = Route.href (Shifts "") }
                    |> SideNav.withIcon Icon.calendar
               , SideNav.item ids { key = ReportSla "", label = Route.title l (ReportSla ""), href = Route.href (ReportSla "") }
                    |> SideNav.withIcon Icon.shieldCheck
               , SideNav.item ids { key = ReportVolume "", label = Route.title l (ReportVolume ""), href = Route.href (ReportVolume "") }
                    |> SideNav.withIcon Icon.barChart
               , SideNav.item ids { key = ReportCsat "", label = Route.title l (ReportCsat ""), href = Route.href (ReportCsat "") }
                    |> SideNav.withIcon Icon.star
               , SideNav.item ids { key = ReportAgents "", label = Route.title l (ReportAgents ""), href = Route.href (ReportAgents "") }
                    |> SideNav.withIcon Icon.users
               , SideNav.item ids { key = Settings, label = Copy.settingsTitle l, href = Route.href Settings }
                    |> SideNav.withIcon Icon.settings
               ]
        )
        :: (if List.isEmpty administration then
                []

            else
                [ SideNav.section (Copy.p l "Teamleder" "Team lead") administration ]
           )


{-| The permission a signed-in person lacks for this address, if any.
-}
blocked : Api.User -> Route -> Maybe String
blocked user route =
    Route.permission route
        |> Maybe.andThen
            (\permission ->
                if List.member permission user.permissions then
                    Nothing

                else
                    Just permission
            )


{-| The permission check for the navigation: everything is open until someone is signed in.
-}
canDo : Model -> String -> Bool
canDo model permission =
    case model.session of
        SignedIn user ->
            List.member permission user.permissions

        _ ->
            True


slaHome : Route
slaHome =
    Sla Route.Sla.Overview


routeIds : List Route -> Ids Route
routeIds pinned =
    Ids.list Route.href (pinned ++ [ Dashboard, Inbox "needsReply" Nothing, Tickets "", Customers "", Organisations "", Shifts "", ReportSla "", ReportVolume "", ReportCsat "", ReportAgents "", Settings, Macros, slaHome, Automations, Audit, Users, Roles, Queues, Tags, Views ])


{-| What the palette needs to know: the settings, the page, the permissions, the keys.
-}
paletteEnv : Model -> Palette.Env
paletteEnv model =
    { settings = model.settings
    , route = model.route
    , can = canDo model
    , singleKeys =
        model.session
            |> (\session ->
                    case session of
                        SignedIn user ->
                            user.singleKeys

                        _ ->
                            True
               )
    }


{-| All keyboard shortcuts of the application: the one list is in `Keys`.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts =
    Keys.forModel


view : Model -> Browser.Document Msg
view model =
    case model.route of
        Survey _ ->
            -- the customer's page: no shell, in the customer's language
            { title = Route.title (Page.Survey.language model.settings model.survey) model.route ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Page.Survey.view model.settings model.survey |> Html.map SurveyMsg ]
            }

        Help _ ->
            -- the customer's page of an article: no shell, in the article's language
            { title = Page.Help.title model.settings model.help ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Page.Help.view model.settings model.help |> Html.map HelpMsg ]
            }

        _ ->
            deskView model


deskView : Model -> Browser.Document Msg
deskView model =
    let
        l =
            locale model
    in
    case model.session of
        SignedIn user ->
            { title =
                (case blocked user model.route of
                    Just _ ->
                        Copy.noAccessTitle l

                    Nothing ->
                        Route.title l model.route
                )
                    ++ " - "
                    ++ Copy.appName
            , body =
                case model.route of
                    Print _ ->
                        [ Klar.stylesheetFor (Settings.withMode Theme.Light model.settings), page model user ]

                    _ ->
                        [ Klar.stylesheetFor model.settings, shellView model user ]
            }

        SignedOut notice ->
            { title = Copy.signIn l ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, signInPage model notice ]
            }

        Booting ->
            { title = Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Layout.container [ Layout.padding 8 ] [ Text.paragraph "Helpdesk ..." ] ]
            }


signInPage : Model -> Maybe String -> Html Msg
signInPage model notice =
    Page.SignIn.view model.settings notice model.demoUsers model.signIn |> Html.map SignInMsg


shellView : Model -> Api.User -> Html Msg
shellView model user =
    let
        l =
            locale model
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand
            (AppShell.brandLink { name = Copy.appName, href = Route.href Dashboard, logo = Just (Icon.sized Icon.Large Icon.inbox) })
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings (canDo model) model.inbox) ] model.shell)
        , AppShell.searchPlaceholder (Copy.p l "Søk eller skriv en kommando" "Search or type a command")
        , AppShell.onSearch OpenPalette
        , AppShell.searchShortcut (Shortcut.mod (Shortcut.char 'k'))
        , AppShell.actions (Html.map LiveMsg (Live.mark model.settings model.live) :: Html.map LiveMsg (Live.bell model.settings model.live) :: demoMenu model user)
        , AppShell.userName user.name
        , case Live.offlineBanner model.settings model.live of
            Just banner ->
                AppShell.banner (Html.map LiveMsg banner)

            Nothing ->
                AppShell.banner (Html.text "")
        , AppShell.userRole (Copy.roleName l user.role)
        , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Locale.pick l { nb = "Brukermeny", en = "User menu" })
                , Menu.alignEnd
                , Menu.items
                    ([ Menu.item (Copy.settingsTitle l) (Go Settings)
                     , Menu.item (Copy.p l "Hurtigtaster" "Keyboard shortcuts") OpenHelp
                     ]
                        ++ (if user.demo then
                                List.map (\d -> Menu.item (Copy.switchDemo l d.name d.role) (SwitchDemo d.email) |> Menu.withIcon Icon.user) (List.filter (\d -> d.email /= user.email) model.demoUsers)

                            else
                                []
                           )
                        ++ [ Menu.item (Copy.signOut l) SignOut |> Menu.withIcon Icon.logOut ]
                    )
                , Menu.settings model.settings
                ]
                model.userMenu
            )
        , AppShell.pageTitle
            (case blocked user model.route of
                Just _ ->
                    Copy.noAccessTitle l

                Nothing ->
                    Route.title l model.route
            )
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcuts)
        , AppShell.contentMaxWidth 1400
        , AppShell.overlays
            (LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                :: List.map (Overlay.map LiveMsg) (Live.overlays model.settings model.live)
                ++ List.map (Overlay.map PaletteMsg) (Palette.overlays (paletteEnv model) (shortcuts model) model.palette)
                ++ (case model.route of
                        Tickets _ ->
                            Page.Tickets.overlays model.settings model.tickets |> List.map (Overlay.map TicketsMsg)

                        Ticket _ ->
                            Page.Ticket.overlays model.settings model.ticket |> List.map (Overlay.map TicketMsg)

                        TicketAssist _ ->
                            Page.Ticket.overlays model.settings model.ticket |> List.map (Overlay.map TicketMsg)

                        TicketMerge _ _ ->
                            Page.Ticket.mergeOverlays (context model user) model.ticket |> List.map (Overlay.map TicketMsg)

                        Inbox _ _ ->
                            (Page.Ticket.overlays model.settings model.ticket |> List.map (Overlay.map TicketMsg))
                                ++ (Page.Inbox.overlays model.settings model.inbox |> List.map (Overlay.map InboxMsg))

                        Users ->
                            Page.Admin.overlays model.settings model.route model.admin |> List.map (Overlay.map AdminMsg)

                        UserEdit _ ->
                            Page.Admin.overlays model.settings model.route model.admin |> List.map (Overlay.map AdminMsg)

                        Queues ->
                            Page.Admin.overlays model.settings model.route model.admin |> List.map (Overlay.map AdminMsg)

                        Shifts _ ->
                            Page.Shifts.overlays (context model user) model.shifts |> List.map (Overlay.map ShiftsMsg)

                        Tags ->
                            Page.Admin.overlays model.settings model.route model.admin |> List.map (Overlay.map AdminMsg)

                        Topics ->
                            Page.Admin.overlays model.settings model.route model.admin |> List.map (Overlay.map AdminMsg)

                        Audit ->
                            Page.Audit.overlays model.settings model.audit |> List.map (Overlay.map AuditMsg)

                        AutomationRuns ->
                            Page.AutomationRuns.overlays model.settings model.automationRuns |> List.map (Overlay.map AutomationRunsMsg)

                        Sla _ ->
                            Page.Sla.overlays model.settings model.sla |> List.map (Overlay.map SlaMsg)

                        Kb _ ->
                            Page.Kb.overlays model.settings model.kb |> List.map (Overlay.map KbMsg)

                        NewTicket ->
                            Page.TicketNew.overlays model.settings { canBlock = canDo model "customer.block" } model.newTicket |> List.map (Overlay.map NewTicketMsg)

                        _ ->
                            []
                   )
            )
        ]
        [ page model user ]


{-| The demo menu (only with --demo, for someone who may simulate): a customer writes in; on a
ticket the customer replies or rates it, or Jonas starts replying. Without
`GET /api/demo-users` answering there is no menu at all.
-}
demoMenu : Model -> Api.User -> List (Html Msg)
demoMenu model user =
    let
        l =
            locale model

        jonas =
            List.filter (\d -> d.email == "agent2@helpdesk.test" && d.email /= user.email) model.demoUsers

        ticketItems id =
            [ Menu.item (Copy.Collision.demoCustomerReply l) (TicketMsg Page.Ticket.demoCustomerReply)
            , Menu.item (Copy.Live.demoCsat l) (LiveMsg (Live.demoCsat id))
            ]
                ++ List.map (\d -> Menu.item (Copy.Collision.demoPresence l d.name) (TicketMsg (Page.Ticket.demoPresence d.id))) jonas

        onTicket =
            case model.route of
                Ticket id ->
                    ticketItems id

                TicketAssist id ->
                    ticketItems id

                _ ->
                    []
    in
    if List.isEmpty model.demoUsers || not (canDo model "demo.simulate") then
        []

    else
        [ Menu.view DemoMenuMsg
            [ Menu.label (Copy.Collision.demoMenu l)
            , Menu.alignEnd
            , Menu.items (Menu.item (Copy.Live.demoNewTicket l) (LiveMsg Live.demoNewTicket) :: onTicket)
            , Menu.settings model.settings
            ]
            model.demoMenu
        ]


page : Model -> Api.User -> Html Msg
page model user =
    case blocked user model.route of
        Just permission ->
            Page.NoAccess.view model.settings permission

        Nothing ->
            allowedPage model user


allowedPage : Model -> Api.User -> Html Msg
allowedPage model user =
    case model.route of
        Dashboard ->
            Page.Dashboard.view (context model user) model.dashboard |> Html.map DashboardMsg

        ReportSla _ ->
            Page.Reports.view model.settings Page.Reports.SlaReport model.reports |> Html.map ReportsMsg

        ReportVolume _ ->
            Page.Reports.view model.settings Page.Reports.VolumeReport model.reports |> Html.map ReportsMsg

        ReportCsat _ ->
            Page.Reports.view model.settings Page.Reports.CsatReport model.reports |> Html.map ReportsMsg

        ReportAgents _ ->
            Page.Reports.view model.settings Page.Reports.AgentsReport model.reports |> Html.map ReportsMsg

        Inbox _ _ ->
            Layout.stack [ Layout.gap 4 ]
                [ Text.headingAt 1 (Route.title (locale model) model.route)
                , Page.Inbox.view InboxMsg (context model user) model.inbox (\_ -> Page.Ticket.pane (context model user) (Page.Inbox.notice (context model user) model.ticket.detail model.inbox) model.ticket |> Html.map TicketMsg)
                ]

        Macros ->
            Page.Macros.view model.settings user model.macroPage |> Html.map MacrosMsg

        MacroNew ->
            Page.Macros.viewEditor model.settings model.macroPage |> Html.map MacrosMsg

        MacroEdit _ ->
            Page.Macros.viewEditor model.settings model.macroPage |> Html.map MacrosMsg

        Views ->
            Page.Views.view model.settings user model.views |> Html.map ViewsMsg

        Sla place ->
            Page.Sla.view (context model user) place model.sla |> Html.map SlaMsg

        Print _ ->
            Page.Print.view model.settings model.print |> Html.map PrintMsg

        Users ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        UserEdit _ ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        Roles ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        Queues ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        Tags ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        Topics ->
            Page.Admin.view model.settings user.id model.route model.admin |> Html.map AdminMsg

        Audit ->
            Page.Audit.view model.settings user model.audit |> Html.map AuditMsg

        AutomationRuns ->
            Page.AutomationRuns.view model.settings user model.automationRuns |> Html.map AutomationRunsMsg

        Automations ->
            Page.AutomationRuns.viewList model.settings user model.automationRuns |> Html.map AutomationRunsMsg

        AutomationNew ->
            Page.AutomationRuns.viewWizard model.settings model.automationRuns |> Html.map AutomationRunsMsg

        AutomationEdit _ ->
            Page.AutomationRuns.viewWizard model.settings model.automationRuns |> Html.map AutomationRunsMsg

        Tickets _ ->
            Page.Tickets.view (context model user) model.tickets |> Html.map TicketsMsg

        Ticket _ ->
            Page.Ticket.view (context model user) model.route (Page.Tickets.query model.tickets) model.ticket |> Html.map TicketMsg

        TicketMerge _ _ ->
            Page.Ticket.view (context model user) model.route (Page.Tickets.query model.tickets) model.ticket |> Html.map TicketMsg

        TicketAssist _ ->
            Page.Ticket.view (context model user) model.route (Page.Tickets.query model.tickets) model.ticket |> Html.map TicketMsg

        Settings ->
            Page.Settings.view SettingsMsg
                model.settings
                model.settingsPage
                model.notice
                { dismiss = DismissNotice, setLanguage = SetLanguage, setMode = SetMode, setDensity = SetDensity, setSingleKeys = SetSingleKeys, singleKeys = user.singleKeys, notificationsOff = user.notificationsOff, setKind = SetNotificationKind }

        SignIn ->
            Page.Dashboard.view (context model user) model.dashboard |> Html.map DashboardMsg

        NewTicket ->
            Page.TicketNew.view (context model user) model.newTicket |> Html.map NewTicketMsg

        CustomerNew ->
            Page.CustomerForm.view model.settings { canBlock = canDo model "customer.block", dialog = False } model.customerForm |> Html.map CustomerFormMsg

        CustomerEdit _ ->
            Page.CustomerForm.view model.settings { canBlock = canDo model "customer.block", dialog = False } model.customerForm |> Html.map CustomerFormMsg

        Customers _ ->
            Page.Customers.viewList model.settings { canWrite = canDo model "customer.write", canExport = canDo model "customer.export", canImport = canDo model "customer.import" } model.customers |> Html.map CustomersMsg

        Customer _ ->
            Page.Customer.view model.settings (canDo model "customer.write") model.customer |> Html.map CustomerMsg

        Organisations _ ->
            Page.Organisations.viewList model.settings (canDo model "organisation.write") model.organisations |> Html.map OrganisationsMsg

        Organisation _ ->
            Page.Organisation.view model.settings model.organisation |> Html.map OrganisationMsg

        OrganisationNew ->
            Page.OrganisationForm.view model.settings model.organisationForm |> Html.map OrganisationFormMsg

        OrganisationEdit _ ->
            Page.OrganisationForm.view model.settings model.organisationForm |> Html.map OrganisationFormMsg

        Notifications ->
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (Copy.Live.pageTitle (Settings.locale model.settings)) ]
                , Live.center model.settings model.live |> Html.map LiveMsg
                ]

        Search _ ->
            Page.Search.view model.settings model.search |> Html.map SearchMsg

        Kb _ ->
            Page.Kb.view (context model user) model.kb |> Html.map KbMsg

        KbArticle _ ->
            Page.Kb.viewArticle (context model user) model.kb |> Html.map KbMsg

        KbNew ->
            Page.Kb.viewEdit (context model user) model.kb |> Html.map KbMsg

        KbEdit _ ->
            Page.Kb.viewEdit (context model user) model.kb |> Html.map KbMsg

        KbHistory _ ->
            Page.Kb.viewHistory (context model user) model.kb |> Html.map KbMsg

        Survey _ ->
            Page.Survey.view model.settings model.survey |> Html.map SurveyMsg

        Help _ ->
            Page.Help.view model.settings model.help |> Html.map HelpMsg

        CustomerImport ->
            Page.CustomerImport.view model.settings model.customerImport |> Html.map CustomerImportMsg

        Shifts _ ->
            Page.Shifts.view (context model user) model.shifts |> Html.map ShiftsMsg

        NotFound ->
            Page.NotFound.view model.settings


{-| What a page gets from Main once someone is signed in.
-}
context : Model -> Api.User -> Context
context model user =
    Context.fromUser model.settings (seed model) user
