port module Shell.Wiring exposing (apply, applyAll, contextOf, enter, enterHome, follow, loadAccept, originOf, reload, reloadBell, session, signedInAs, signedOut, slugOf, title, tokenOf)

{-| What Main does with a session, an address and the answers pages give: sign in and out, open a
route, apply a page's request.
-}

import Api
import Api.Session exposing (Session)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.Toast as Toast
import Navigation
import Page.AcceptInvitation
import Page.SignIn
import Page.SsoLogin
import Pages
import Preferences
import Route exposing (Route)
import Shell.Bell as Bell
import Shell.Palette as Palette
import Shell.Types exposing (Auth(..), Model, Msg(..))
import Url exposing (Url)


port savePreferences : Encode.Value -> Cmd msg


{-| The token of an invitation address, or nothing.
-}
tokenOf : Route -> String
tokenOf route =
    case route of
        Route.Invite token ->
            token

        _ ->
            ""


{-| The organisation of a single sign-on address, or nothing.
-}
slugOf : Route -> String
slugOf route =
    case route of
        Route.SsoLogin slug ->
            slug

        _ ->
            ""


{-| The accept page asks what its token is, and the identity provider's page whose it is, as soon
as the address names one.
-}
loadAccept : Settings -> Route -> Cmd Msg
loadAccept settings route =
    case route of
        Route.Invite token ->
            Cmd.map AcceptMsg (Page.AcceptInvitation.load settings token)

        Route.SsoLogin slug ->
            Cmd.map ProviderMsg (Page.SsoLogin.load settings slug)

        _ ->
            Cmd.none


originOf : Url -> String
originOf url =
    Url.toString { url | path = "", query = Nothing, fragment = Nothing }


session : Model -> Maybe Session
session model =
    case model.auth of
        SignedIn signedIn ->
            Just signedIn

        _ ->
            Nothing


contextOf : Model -> Session -> Context
contextOf model signedIn =
    Context.fromSession model.settings model.origin model.seed model.zoneKey signedIn


title : Model -> String
title model =
    Route.title (Settings.locale model.settings) model.route


{-| Ask for the session again (after a view as starts or stops) and open this route with it.
-}
reload : Model -> Route -> Cmd Msg
reload model route =
    Api.request
        { locale = Settings.locale model.settings
        , method = "GET"
        , path = "/api/session"
        , key = ""
        , body = Nothing
        , decoder = Api.Session.sessionDecoder
        , toMsg = Reloaded route
        }


{-| The changes poll saw new rows: the bell asks for the inbox again (not on the first answer, which
only learns where the log is).
-}
reloadBell : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
reloadBell first ( model, cmd ) =
    if first then
        ( model, cmd )

    else
        let
            ( bell, bellCmd ) =
                Bell.load model.settings model.bell
        in
        ( { model | bell = bell }, Cmd.batch [ cmd, Cmd.map BellMsg bellCmd ] )


{-| The person is signed in: take over their preferences (and keep them for the sign-in page),
then open the page the address names.
-}
signedInAs : Session -> Model -> ( Model, Cmd Msg )
signedInAs signedIn model =
    let
        ( settings, zoneKey ) =
            Preferences.fromSession signedIn.preferences model.browserZone model.settings

        ( next, cmd ) =
            enter { model | auth = SignedIn signedIn, settings = settings, zoneKey = zoneKey, bell = Bell.init, palette = Palette.init }

        ( bell, bellCmd ) =
            Bell.load settings Bell.init

        demoCmd =
            if signedIn.demo then
                Api.request
                    { locale = Settings.locale settings
                    , method = "GET"
                    , path = "/api/demo-users"
                    , key = ""
                    , body = Nothing
                    , decoder = Api.Session.demoUsersDecoder
                    , toMsg = GotDemoUsers
                    }

            else
                Cmd.none
    in
    ( { next | bell = bell }
    , Cmd.batch
        [ cmd
        , Cmd.map BellMsg bellCmd
        , demoCmd
        , if signedIn.impersonation == Nothing then
            savePreferences (Settings.encodePreferences settings)

          else
            -- the tenant's theme is borrowed for the length of the session, not kept
            Cmd.none
        ]
    )


{-| The same from a page that is no place to stay (an accepted invitation, the identity provider,
the demo switch): the address becomes the start page too.
-}
enterHome : Session -> Model -> ( Model, Cmd Msg )
enterHome signedIn model =
    let
        ( next, cmd ) =
            signedInAs signedIn { model | route = Route.Home, query = "" }
    in
    ( next, Cmd.batch [ cmd, Nav.pushUrl model.navKey (Route.href Route.Home) ] )


{-| A link the guard let through: the shell follows it with its own rules.
-}
follow : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
follow request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| A preference the person chose on the Appearance page: applied at once, kept for the next
visit in `localStorage`, and saved on the server so it follows them to another browser.
-}
choose : String -> String -> Model -> ( Model, Cmd Msg )
choose key value model =
    let
        settings =
            Preferences.choose key value model.browserZone model.settings

        zoneKey =
            if key == "zone" then
                value

            else
                model.zoneKey
    in
    ( { model | settings = settings, zoneKey = zoneKey, counter = model.counter + 1 }
    , Cmd.batch
        [ savePreferences (Settings.encodePreferences settings)
        , Api.request
            { locale = Settings.locale settings
            , method = "PUT"
            , path = "/api/preferences"
            , key = "console-" ++ model.seed ++ "-pref-" ++ String.fromInt model.counter
            , body = Just (Encode.object [ ( key, Encode.string value ) ])
            , decoder = Decode.succeed ()
            , toMsg = PreferenceSaved
            }
        ]
    )


applyAll : List Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
applyAll outs start =
    List.foldl apply start outs


{-| What a page asked of Main: a toast, another address, the address it is on (a list's
query), or the end of the session.
-}
apply : Out -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
apply out ( model, cmd ) =
    case out of
        Notify tone text ->
            let
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.tone tone, Toast.message text, Toast.settings model.settings ] model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        NotifyUndoRole text undo ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message text
                        , Toast.action (Copy.undo (Settings.locale model.settings)) (PagesMsg (Pages.undoRole undo))
                        , Toast.settings model.settings
                        ]
                        model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        NotifyUndoInvitation text undo ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Success
                        , Toast.message text
                        , Toast.action (Copy.undo (Settings.locale model.settings)) (PagesMsg (Pages.undoInvitation undo))
                        , Toast.settings model.settings
                        ]
                        model.toasts
            in
            ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )

        ViewAsStarted tenantId ->
            ( model, Cmd.batch [ cmd, reload model (Route.Tenant tenantId) ] )

        Go url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        Replace url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )

        SessionEnded ->
            signedOut True model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        SetPreference key value ->
            choose key value model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

        SetName name ->
            case model.auth of
                SignedIn signedIn ->
                    let
                        user =
                            signedIn.user
                    in
                    ( { model | auth = SignedIn { signedIn | user = { user | name = name } } }, cmd )

                _ ->
                    ( model, cmd )


{-| Back to the sign-in page with nothing of the old session kept, except, when the session
ended by itself, an open draft. The address stays, so the person comes back to the page they
were on.
-}
signedOut : Bool -> Model -> ( Model, Cmd Msg )
signedOut ended model =
    let
        pages =
            if ended then
                Pages.keepDraft model.pages

            else
                Pages.init
    in
    ( { model
        | auth = SignedOut
        , signIn = Page.SignIn.init ended
        , accept =
            if model.accept.token == tokenOf model.route then
                model.accept

            else
                Page.AcceptInvitation.init (tokenOf model.route)
        , provider = Page.SsoLogin.init (slugOf model.route)
        , pages = pages
        , guard = LeaveGuard.setDirty () (Pages.isDirty pages) model.guard
        , demoUsers = []
        , bell = Bell.init
        , palette = Palette.init
        , shell = AppShell.setPage (Navigation.entries model.settings Nothing) model.route model.shell
      }
    , Cmd.batch
        [ Cmd.map SignInMsg (Page.SignIn.load model.settings)
        , if model.accept.token == tokenOf model.route then
            Cmd.none

          else
            loadAccept model.settings model.route
        , if slugOf model.route == "" then
            Cmd.none

          else
            loadAccept model.settings model.route
        ]
    )


{-| Open what the address names, when the person is signed in. A staff member's start page is
the dashboard; a member's is the own organisation. `/sign-in` while signed in is the start page.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn signedIn ->
            let
                shelled =
                    { model | shell = AppShell.setPage (Navigation.entries model.settings (Just signedIn)) (Navigation.current (Just signedIn) model.route) model.shell }

                context =
                    contextOf model signedIn

                start =
                    case ( signedIn.user.kind, signedIn.tenantId ) of
                        ( "member", Just _ ) ->
                            Route.Home

                        _ ->
                            Route.Home
            in
            if model.route == Route.SignIn && start == Route.Home then
                ( shelled, Nav.replaceUrl model.navKey (Route.href Route.Home) )

            else if (model.route == Route.Home || model.route == Route.SignIn) && start /= Route.Home then
                ( shelled, Nav.replaceUrl model.navKey (Route.href start) )

            else
                let
                    ( pages, cmd, outs ) =
                        Pages.enter context model.route model.query shelled.pages
                in
                applyAll outs ( { shelled | pages = pages }, Cmd.map PagesMsg cmd )

        SignedOut ->
            -- a link from the sign-in page to the identity provider: it has no shell and no session
            if slugOf model.route /= "" && model.provider.slug /= slugOf model.route then
                ( { model | provider = Page.SsoLogin.init (slugOf model.route) }, loadAccept model.settings model.route )

            else
                ( model, Cmd.none )

        Checking ->
            ( model, Cmd.none )
