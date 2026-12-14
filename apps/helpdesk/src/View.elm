module View exposing (currentUser, locale, navigation, shortcuts, view)

{-| What the person sees: the document, the sign-in page, the shell with its menu and
shortcuts, and the dispatch to the screen of the route.
-}

import Api
import Browser
import Context
import Copy
import Html exposing (Html)
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SideNav as SideNav
import Klar.Text as Text
import Page.Audit
import Page.Customers
import Page.Dashboard
import Page.Macros
import Page.MyQueue
import Page.NewTicket
import Page.NotFound
import Page.Organisations
import Page.Settings
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketEdit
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


navigation : Settings -> List (SideNav.Entry Route msg)
navigation settings =
    let
        l =
            Settings.locale settings
    in
    [ SideNav.section "Helpdesk"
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
    , SideNav.section (Copy.p l "Teamleder" "Team lead")
        [ SideNav.item routeIds { key = Macros, label = Route.title l Macros, href = Route.href Macros }
            |> SideNav.withIcon Icon.messageSquare
        , SideNav.item routeIds { key = Sla, label = Route.title l Sla, href = Route.href Sla }
            |> SideNav.withIcon Icon.shieldCheck
        , SideNav.item routeIds { key = Audit, label = Route.title l Audit, href = Route.href Audit }
            |> SideNav.withIcon Icon.inbox
        ]
    ]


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


view : Model -> Browser.Document Msg
view model =
    let
        l =
            locale model
    in
    case model.session of
        SignedIn user ->
            { title = Route.title l model.route ++ " · " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, shellView model user ]
            }

        SignedOut notice ->
            { title = Copy.signIn l ++ " · " ++ Copy.appName
            , body = [ Klar.stylesheetFor model.settings, signInPage model notice ]
            }

        Booting ->
            { title = Copy.appName
            , body = [ Klar.stylesheetFor model.settings, Layout.container [ Layout.padding 32 ] [ Text.paragraph "Helpdesk ..." ] ]
            }


signInPage : Model -> Maybe String -> Html Msg
signInPage model notice =
    Page.SignIn.view model.settings
        { email = EmailInput, password = PasswordMsg, submit = SubmitSignIn, demo = DemoSignIn }
        notice
        model.signIn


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
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model.settings) ] model.shell)
        , AppShell.searchPlaceholder (Copy.searchTickets l)
        , AppShell.userName user.name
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
        , AppShell.pageTitle (Route.title l model.route)
        , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts model) model.shortcuts)
        , AppShell.contentMaxWidth 1400
        ]
        [ page model user ]


page : Model -> Api.User -> Html Msg
page model user =
    case model.route of
        Dashboard ->
            Page.Dashboard.view (Context.fromUser model.settings (seed model) user) model.dashboard RetryDashboard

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
            Page.Tickets.view model.settings TicketsMsg model.queues model.tickets

        Ticket _ ->
            ticketPage model

        Settings ->
            Page.Settings.view model.settings
                model.notice
                { dismiss = DismissNotice, setLanguage = SetLanguage, setMode = SetMode }

        SignIn ->
            Page.Dashboard.view (Context.fromUser model.settings (seed model) user) model.dashboard RetryDashboard

        NewTicket ->
            Page.NewTicket.view model.settings model.newTicket |> Html.map NewTicketMsg

        Customers _ ->
            Page.Customers.viewList model.settings model.customers |> Html.map CustomersMsg

        Customer _ ->
            Page.Customers.viewDetail model.settings model.customers |> Html.map CustomersMsg

        Organisations _ ->
            Page.Organisations.viewList model.settings model.organisations |> Html.map OrganisationsMsg

        Organisation _ ->
            Page.Organisations.viewDetail model.settings model.organisations |> Html.map OrganisationsMsg

        NotFound ->
            Page.NotFound.view model.settings


ticketPage : Model -> Html Msg
ticketPage model =
    Page.Ticket.view
        { retry = RetryDetail
        , dismiss = DismissNotice
        , replyInput = ReplyInput
        , replyInternal = ReplyInternal
        , sendReply = SendReply
        , assignToMe = AssignToMe
        , setStatus = SetStatus
        , applyMacro = ApplyMacro
        , macroMenu = MacroMenuMsg
        }
        { settings = model.settings
        , user = currentUser model
        , route = model.route
        , notice = model.notice
        , detail = model.detail
        , macros = model.macros
        , macroMenu = model.macroMenu
        , reply = model.reply
        , listQuery = ServerList.toQueryString model.tickets
        , extras =
            \detail ->
                [ Page.TicketEdit.viewEdit model.settings model.edit |> Html.map EditMsg
                , Page.TicketEdit.viewCsat model.settings model.edit detail.ticket |> Html.map EditMsg
                ]
        }
