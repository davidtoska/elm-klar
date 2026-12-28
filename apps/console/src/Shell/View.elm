module Shell.View exposing (view)

{-| The page of the console: the sign-in, the accept page and the shell around the pages.
-}

import Api.Session exposing (Session)
import Banner
import Browser
import Copy
import Copy.Invitations as InvitationTexts
import Copy.Shell as ShellTexts
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Navigation
import Page.AcceptInvitation
import Page.SignIn
import Page.SsoLogin
import Pages
import Route
import Shell.Bell as Bell
import Shell.Keys exposing (shortcuts)
import Shell.Palette as Palette
import Shell.Types exposing (Auth(..), Model, Msg(..))
import Shell.Wiring exposing (contextOf, placeOf, title)


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case ( model.route, model.auth ) of
            ( Route.Invite _, _ ) ->
                InvitationTexts.acceptTitle locale

            ( Route.SsoLogin _, _ ) ->
                title model

            ( _, SignedIn _ ) ->
                title model

            _ ->
                Copy.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor model.settings
        , case ( model.route, model.auth ) of
            ( Route.Invite _, SignedOut ) ->
                Html.map AcceptMsg (Page.AcceptInvitation.view model.settings model.accept)

            ( Route.Invite _, SignedIn _ ) ->
                withToasts model (Page.AcceptInvitation.signedInView model.settings SignOutClicked)

            ( Route.SsoLogin _, SignedOut ) ->
                Html.map ProviderMsg (Page.SsoLogin.view model.settings model.provider)

            ( Route.SsoLogin _, SignedIn _ ) ->
                withToasts model (Page.SsoLogin.signedInView model.settings SignOutClicked)

            ( _, Checking ) ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (Copy.checkingSession locale)
                    ]

            ( _, SignedOut ) ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.signIn)

            ( Route.PrintInvoice _ _, SignedIn signedIn ) ->
                -- the printed invoice is a document: no shell around it
                Layout.container [ Layout.maxWidth 960, Layout.padding 6 ]
                    [ Html.map PagesMsg (Pages.view (contextOf model signedIn) model.route model.pages).body ]

            ( _, SignedIn signedIn ) ->
                viewShell model signedIn
        ]
    }


{-| A page without the shell that offers a sign-out: one that failed is told in a toast here too.
-}
withToasts : Model -> Html Msg -> Html Msg
withToasts model page =
    Overlay.host { attributes = [], page = [ page ], overlays = [ Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts ] }


viewShell : Model -> Session -> Html Msg
viewShell model signedIn =
    let
        locale =
            Settings.locale model.settings

        page =
            Pages.view (contextOf model signedIn) model.route model.pages
    in
    AppShell.view
        ([ AppShell.state ShellMsg model.shell
         , AppShell.settings model.settings
         , AppShell.brand
            (AppShell.brandLink
                { name = Copy.appName locale
                , href = Route.href Route.Home
                , logo = Just (Icon.sized Icon.Large Icon.layers)
                }
            )
         , AppShell.sidebar
            (AppShell.sideNav ShellMsg
                [ SideNav.entries (Navigation.entries model.settings (placeOf model) (Just signedIn)), SideNav.settings model.settings ]
                model.shell
            )
         , AppShell.actions
            [ if signedIn.impersonation == Nothing then
                Html.map BellMsg (Bell.view model.settings model.bell)

              else
                Html.text ""
            , Live.button model.settings LiveToggled model.live
            ]
         , AppShell.shortcuts (Shortcut.listen ShortcutMsg (shortcuts locale) model.shortcuts)
         , AppShell.userName signedIn.user.name
         , AppShell.userRole
            (if signedIn.user.kind == "staff" then
                Copy.roleName locale (Maybe.withDefault "" signedIn.user.staffRole)

             else
                Copy.tenantRoleName locale signedIn.user.roleName
            )
         , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Copy.userMenu locale)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items
                    (List.map
                        (\demo -> Menu.item (Copy.switchTo locale demo.name) (SwitchTo demo.email) |> Menu.withIcon Icon.user)
                        (List.filter (\demo -> demo.email /= signedIn.user.email) model.demoUsers)
                        ++ [ Menu.item (Copy.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ]
                    )
                ]
                model.userMenu
            )
         , AppShell.pageTitle (Route.title locale model.route)
         , AppShell.contentMaxWidth 1400
         , AppShell.overlays
            (List.map (Overlay.map PagesMsg) (Pages.overlays (contextOf model signedIn) model.route model.pages)
                ++ (if signedIn.impersonation == Nothing then
                        [ Overlay.map BellMsg (Bell.overlay model.settings model.bell) ]

                    else
                        []
                   )
                ++ [ Palette.overlay (contextOf model signedIn) PaletteMsg PaletteRun model.palette
                   , ShortcutHelp.view HelpMsg [ ShortcutHelp.title (ShellTexts.helpTitle locale), ShortcutHelp.settings model.settings ] (shortcuts locale) model.help
                   , Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts
                   , LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                   ]
            )
         ]
            ++ Banner.view model.settings signedIn StopViewing
        )
        (placeTrail model
            ++ [ Html.map PagesMsg page.header
               , Html.map PagesMsg page.body
               ]
        )


{-| For staff on a page of an organisation: which one, and the way back to it.
-}
placeTrail : Model -> List (Html Msg)
placeTrail model =
    let
        locale =
            Settings.locale model.settings
    in
    case placeOf model of
        Just place ->
            if String.isEmpty place.name then
                []

            else
                [ Breadcrumbs.viewStatic
                    [ Breadcrumbs.settings model.settings
                    , Breadcrumbs.items
                        (Breadcrumbs.link { label = Route.title locale Route.Tenants, href = Route.href Route.Tenants }
                            :: (if model.route == Route.Tenant place.id then
                                    [ Breadcrumbs.text place.name ]

                                else
                                    [ Breadcrumbs.link { label = place.name, href = Route.href (Route.Tenant place.id) }
                                    , Breadcrumbs.text (Route.title locale model.route)
                                    ]
                               )
                        )
                    ]
                ]

        Nothing ->
            []
