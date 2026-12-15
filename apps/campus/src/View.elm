module View exposing (view)

{-| The document of the application: the sign-in page, the frame and the page the route opens.
`Main` does the updating; this module only draws what the model says.
-}

import Api.Session exposing (Session)
import Browser
import Chrome
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Frame
import Html exposing (Html)
import Html.Attributes
import Klar
import Klar.LeaveGuard as LeaveGuard
import Klar.Overlay as Overlay
import Klar.Settings as Settings
import Page.Checking
import Page.Guardian
import Page.Guardians
import Page.NoAccess
import Page.NotFound
import Page.Portal
import Page.Settings
import Page.SignIn
import Page.Start
import Page.Student
import Page.StudentForm
import Page.Students
import Route
import Types exposing (Auth(..), Model, Msg(..), Page(..))


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case model.auth of
            SignedIn _ _ ->
                Route.title locale model.route

            _ ->
                Shell.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.auth of
            Checking ->
                Page.Checking.view model.settings locale

            SignedOut ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.demoUsers model.signIn)

            SignedIn session _ ->
                viewShell model session
        ]
    }


viewShell : Model -> Session -> Html Msg
viewShell model session =
    Frame.view
        { settings = model.settings
        , session = session
        , route = model.route
        , shell = model.shell
        , userMenu = model.userMenu
        , toShell = ShellMsg
        , toUserMenu = UserMenuMsg
        , signOut = SignOutClicked
        , shortcuts = Html.Attributes.map ChromeMsg (Chrome.listen (Types.env model) model.chrome)
        , overlays =
            LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard
                :: (if model.route == Route.Students then
                        List.map (Overlay.map StudentsMsg) (Page.Students.overlays model.settings model.students)

                    else
                        []
                   )
                ++ (case model.page of
                        GuardianPage page ->
                            List.map (Overlay.map GuardianMsg) (Page.Guardian.overlays (Context.fromSession model.settings model.seed session) page)

                        _ ->
                            []
                   )
                ++ List.map (Overlay.map ChromeMsg) (Chrome.overlays (Types.env model) model.chrome)
        }
        (viewPage model session)


viewPage : Model -> Session -> Html Msg
viewPage model session =
    let
        context =
            Context.fromSession model.settings model.seed session
    in
    case Route.permission model.route of
        Just permission ->
            if List.member permission session.permissions then
                viewOpen model context

            else
                Page.NoAccess.view context permission

        Nothing ->
            viewOpen model context


viewOpen : Model -> Context -> Html Msg
viewOpen model context =
    case ( model.route, model.page ) of
        ( Route.Students, _ ) ->
            Html.map StudentsMsg (Page.Students.view context model.students)

        ( Route.Settings, _ ) ->
            Html.map SettingsMsg (Page.Settings.view context)

        ( Route.NotFound, _ ) ->
            Page.NotFound.view context

        ( _, StartPage page ) ->
            Html.map StartMsg (Page.Start.view context page)

        ( _, StudentPage page ) ->
            Html.map StudentMsg (Page.Student.view context page)

        ( _, StudentFormPage page ) ->
            Html.map StudentFormMsg (Page.StudentForm.view context page)

        ( _, GuardiansPage page ) ->
            Html.map GuardiansMsg (Page.Guardians.view context page)

        ( _, GuardianPage page ) ->
            Html.map GuardianMsg (Page.Guardian.view context page)

        ( _, PortalPage page ) ->
            Html.map PortalMsg (Page.Portal.view context page)

        _ ->
            Html.text ""
