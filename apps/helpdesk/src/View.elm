module View exposing (canDo, context, currentUser, locale, navigation, shortcuts, view)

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
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Live
import Page.Audit
import Page.CustomerForm
import Page.Customers
import Page.Dashboard
import Page.Macros
import Page.MyQueue
import Page.NoAccess
import Page.NotFound
import Page.Organisations
import Page.Settings
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Route exposing (Route(..))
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


{-| The side navigation. `can` is the permission check of the signed-in person: an entry
for a page the role may not open is not drawn, and a section with no entry is left out.
-}
navigation : Settings -> (String -> Bool) -> List (SideNav.Entry Route msg)
navigation settings can =
    let
        l =
            Settings.locale settings

        shown ( route, _ ) =
            case Route.permission route of
                Just permission ->
                    can permission

                Nothing ->
                    True

        administration =
            [ ( Macros, SideNav.item routeIds { key = Macros, label = Route.title l Macros, href = Route.href Macros } |> SideNav.withIcon Icon.messageSquare )
            , ( Sla, SideNav.item routeIds { key = Sla, label = Route.title l Sla, href = Route.href Sla } |> SideNav.withIcon Icon.shieldCheck )
            , ( Audit, SideNav.item routeIds { key = Audit, label = Route.title l Audit, href = Route.href Audit } |> SideNav.withIcon Icon.inbox )
            ]
                |> List.filter shown
                |> List.map Tuple.second
    in
    SideNav.section "Helpdesk"
        [ SideNav.item routeIds { key = Dashboard, label = Copy.dashboardTitle l, href = Route.href Dashboard }
            |> SideNav.withIcon Icon.barChart
        , SideNav.item routeIds { key = MyQueue, label = Copy.p l "Min kø" "My queue", href = Route.href MyQueue }
            |> SideNav.withIcon Icon.checkCircle
        , SideNav.item routeIds { key = Tickets "", label = Copy.ticketsTitle l, href = Route.href (Tickets "") }
            |> SideNav.withIcon Icon.inbox
        , SideNav.item routeIds { key = Views, label = Route.title l Views, href = Route.href Views }
            |> SideNav.withIcon Icon.search
        , SideNav.item routeIds { key = Customers "", label = Copy.customersTitle l, href = Route.href (Customers "") }
            |> SideNav.withIcon Icon.users
        , SideNav.item routeIds { key = Organisations "", label = Copy.organisationsTitle l, href = Route.href (Organisations "") }
            |> SideNav.withIcon Icon.building
        , SideNav.item routeIds { key = Settings, label = Copy.settingsTitle l, href = Route.href Settings }
            |> SideNav.withIcon Icon.settings
        ]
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


routeIds : Ids Route
routeIds =
    Ids.list Route.href [ Dashboard, MyQueue, Tickets "", Customers "", Organisations "", Settings, Macros, Sla, Audit, Views ]


{-| All keyboard shortcuts of the application. The queue keys exist only on the queue page,
so `a`, `s` and `o` never fire elsewhere.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    let
        l =
            locale model

        group =
            Copy.p l "Min kø" "My queue"

        key c =
            Shortcut.char c
    in
    Shortcut.shortcut (Shortcut.sequence [ key 'g', key 'q' ]) (Copy.p l "Navigasjon" "Navigation") (Copy.p l "Gå til min kø" "Go to my queue") (Go MyQueue)
        :: (if model.route == MyQueue then
                [ Shortcut.shortcut (key 'a') group (Copy.p l "Ta valgt sak" "Take the selected ticket") (QueueMsg Page.MyQueue.Assign)
                , Shortcut.shortcut (key 's') group (Copy.p l "Sett neste status" "Set the next status") (QueueMsg Page.MyQueue.Advance)
                , Shortcut.shortcut (key 'o') group (Copy.p l "Åpne valgt sak" "Open the selected ticket") (QueueMsg Page.MyQueue.OpenSelected)
                ]

            else
                []
           )
        ++ (case model.route of
                Ticket _ ->
                    let
                        ticketGroup =
                            Copy.p l "Sak" "Ticket"
                    in
                    [ Shortcut.shortcut (Shortcut.mod Shortcut.enter) ticketGroup (Copy.p l "Send svaret" "Send the reply") (TicketMsg Page.Ticket.sendShortcut) |> Shortcut.inInputs
                    , Shortcut.shortcut Shortcut.escape ticketGroup (Copy.p l "Gå ut av svarfeltet" "Leave the reply box") (TicketMsg Page.Ticket.blurComposer) |> Shortcut.inInputs
                    , Shortcut.shortcut (key 'm') ticketGroup (Copy.p l "Velg en makro" "Pick a macro") (TicketMsg Page.Ticket.openMacros)
                    ]

                _ ->
                    []
           )


view : Model -> Browser.Document Msg
view model =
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
            , body = [ Klar.stylesheetFor model.settings, shellView model user ]
            }

        SignedOut notice ->
            { title = Copy.signIn l ++ " - " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, signInPage model notice ]
            }

        Booting ->
            { title = Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Layout.container [ Layout.padding 32 ] [ Text.paragraph "Helpdesk ..." ] ]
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
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings (canDo model)) ] model.shell)
        , AppShell.searchPlaceholder (Copy.searchTickets l)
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
                    ([ Menu.item (Copy.settingsTitle l) (Go Settings) ]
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
                ++ (case model.route of
                        Tickets _ ->
                            Page.Tickets.overlays model.settings model.tickets |> List.map (Overlay.map TicketsMsg)

                        Ticket _ ->
                            Page.Ticket.overlays model.settings model.ticket |> List.map (Overlay.map TicketMsg)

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

        onTicket =
            case model.route of
                Ticket id ->
                    [ Menu.item (Copy.Collision.demoCustomerReply l) (TicketMsg Page.Ticket.demoCustomerReply)
                    , Menu.item (Copy.Live.demoCsat l) (LiveMsg (Live.demoCsat id))
                    ]
                        ++ List.map (\d -> Menu.item (Copy.Collision.demoPresence l d.name) (TicketMsg (Page.Ticket.demoPresence d.id))) jonas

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
            Page.Dashboard.view (context model user) model.dashboard RetryDashboard

        MyQueue ->
            Page.MyQueue.view model.settings user model.myQueue |> Html.map QueueMsg

        Macros ->
            Page.Macros.view model.settings user model.macroPage |> Html.map MacrosMsg

        Views ->
            Page.Views.view model.settings user model.views |> Html.map ViewsMsg

        Sla ->
            Page.Sla.view model.settings user model.sla |> Html.map SlaMsg

        Audit ->
            Page.Audit.view model.settings user model.audit |> Html.map AuditMsg

        Tickets _ ->
            Page.Tickets.view (context model user) model.tickets |> Html.map TicketsMsg

        Ticket _ ->
            Page.Ticket.view (context model user) model.route (Page.Tickets.query model.tickets) model.ticket |> Html.map TicketMsg

        Settings ->
            Page.Settings.view model.settings
                model.notice
                { dismiss = DismissNotice, setLanguage = SetLanguage, setMode = SetMode, setDensity = SetDensity }

        SignIn ->
            Page.Dashboard.view (context model user) model.dashboard RetryDashboard

        NewTicket ->
            Page.TicketNew.view model.settings model.newTicket |> Html.map NewTicketMsg

        CustomerNew ->
            Page.CustomerForm.view model.settings { canBlock = canDo model "customer.block", dialog = False } model.customerForm |> Html.map CustomerFormMsg

        CustomerEdit _ ->
            Page.CustomerForm.view model.settings { canBlock = canDo model "customer.block", dialog = False } model.customerForm |> Html.map CustomerFormMsg

        Customers _ ->
            Page.Customers.viewList model.settings (canDo model "customer.write") model.customers |> Html.map CustomersMsg

        Customer _ ->
            Page.Customers.viewDetail model.settings (canDo model "customer.write") model.customers |> Html.map CustomersMsg

        Organisations _ ->
            Page.Organisations.viewList model.settings model.organisations |> Html.map OrganisationsMsg

        Organisation _ ->
            Page.Organisations.viewDetail model.settings model.organisations |> Html.map OrganisationsMsg

        NotFound ->
            Page.NotFound.view model.settings


{-| What a page gets from Main once someone is signed in.
-}
context : Model -> Api.User -> Context
context model user =
    Context.fromUser model.settings (seed model) user
