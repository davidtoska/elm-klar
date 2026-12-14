port module Main exposing (main)

{-| Console: the admin console of Fjordbase AS. Main owns the session (`Checking`, `SignedOut`
or `SignedIn`), the shell, the settings, the toasts and which route is open; the pages live
behind `Pages`. Every request goes through `Api`.
-}

import Api
import Api.Session exposing (Session)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Flags
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Navigation
import Page.SignIn
import Pages
import Route exposing (Route)
import Task
import Time
import Url exposing (Url)


port savePreferences : Encode.Value -> Cmd msg



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn Session


type alias Model =
    { route : Route
    , query : String
    , settings : Settings
    , shell : AppShell.State Route
    , navKey : Nav.Key
    , auth : Auth
    , seed : String
    , counter : Int
    , signIn : Page.SignIn.Model
    , userMenu : Menu.State
    , toasts : Toast.State Msg
    , pages : Pages.Model
    }


type Msg
    = ShellMsg AppShell.Msg
    | UserMenuMsg Menu.Msg
    | ToastMsg Toast.Msg
    | GotSession (Result Api.Failure Session)
    | SignInMsg Page.SignIn.Msg
    | SignOutClicked
    | GotSignOut (Result Api.Failure ())
    | PagesMsg Pages.Msg
    | GotTime ( Time.Zone, Time.Posix )


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Sub.none
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Flags.decode raw

        route =
            Route.parse url
    in
    ( { route = route
      , query = Route.queryOf url
      , settings = flags.settings
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries flags.settings Nothing) (Route.section route)
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , signIn = Page.SignIn.init False
      , userMenu = Menu.init "user-menu"
      , toasts = Toast.init "toasts"
      , pages = Pages.init
      }
    , Cmd.batch
        [ Api.request
            { locale = Settings.locale flags.settings
            , method = "GET"
            , path = "/api/session"
            , key = ""
            , body = Nothing
            , decoder = Api.Session.sessionDecoder
            , toMsg = GotSession
            }
        , Task.map2 Tuple.pair Time.here Time.now |> Task.perform GotTime
        ]
    )


session : Model -> Maybe Session
session model =
    case model.auth of
        SignedIn signedIn ->
            Just signedIn

        _ ->
            Nothing


contextOf : Model -> Session -> Context
contextOf model signedIn =
    Context.fromSession model.settings model.seed signedIn


{-| The language, mode, density and theme the server keeps for this person.
-}
withPreferences : Decode.Value -> Settings -> Settings
withPreferences preferences settings =
    let
        themed =
            case Decode.decodeValue (Decode.field "theme" Decode.string) preferences |> Result.toMaybe |> Maybe.andThen Theme.fromKey of
                Just theme ->
                    Settings.withTheme theme settings

                Nothing ->
                    settings
    in
    Decode.decodeValue (Settings.preferencesDecoder themed) preferences |> Result.withDefault themed


title : Model -> String
title model =
    Route.title (Settings.locale model.settings) model.route



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            Route.parse url

                        ( next, enterCmd ) =
                            enter { model | route = route, query = Route.queryOf url, shell = shell }
                    in
                    ( next, Cmd.batch [ Cmd.map ShellMsg cmd, enterCmd ] )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        GotTime ( zone, now ) ->
            ( { model | settings = model.settings |> Settings.withZone zone |> Settings.withNow now }, Cmd.none )

        GotSession (Ok signedIn) ->
            signedInAs signedIn model

        GotSession (Err _) ->
            signedOut False model

        SignInMsg inner ->
            let
                ( form, cmd, result ) =
                    Page.SignIn.update model.settings model.seed inner model.signIn
            in
            case result of
                Just signedIn ->
                    signedInAs signedIn { model | signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        SignOutClicked ->
            ( { model | counter = model.counter + 1 }
            , Api.request
                { locale = Settings.locale model.settings
                , method = "DELETE"
                , path = "/api/session"
                , key = "console-" ++ model.seed ++ "-out-" ++ String.fromInt model.counter
                , body = Nothing
                , decoder = Decode.succeed ()
                , toMsg = GotSignOut
                }
            )

        GotSignOut _ ->
            signedOut False model

        PagesMsg inner ->
            case session model of
                Just signedIn ->
                    let
                        ( pages, cmd, outs ) =
                            Pages.update (contextOf model signedIn) inner model.pages
                    in
                    applyAll outs ( { model | pages = pages }, Cmd.map PagesMsg cmd )

                Nothing ->
                    ( model, Cmd.none )


{-| The person is signed in: take over their preferences (and keep them for the sign-in page),
then open the page the address names.
-}
signedInAs : Session -> Model -> ( Model, Cmd Msg )
signedInAs signedIn model =
    let
        settings =
            withPreferences signedIn.preferences model.settings

        ( next, cmd ) =
            enter { model | auth = SignedIn signedIn, settings = settings }
    in
    ( next, Cmd.batch [ cmd, savePreferences signedIn.preferences ] )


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

        Go url ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.navKey url ] )

        Replace url ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.navKey url ] )

        SessionEnded ->
            signedOut True model |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])


{-| Back to the sign-in page with nothing of the old session kept. The address stays, so the
person comes back to the page they were on.
-}
signedOut : Bool -> Model -> ( Model, Cmd Msg )
signedOut ended model =
    ( { model
        | auth = SignedOut
        , signIn = Page.SignIn.init ended
        , pages = Pages.init
        , shell = AppShell.setPage (Navigation.entries model.settings Nothing) (Route.section model.route) model.shell
      }
    , Cmd.map SignInMsg (Page.SignIn.load model.settings)
    )


{-| Open what the address names, when the person is signed in. A staff member's start page is
the Tenants list; `/sign-in` while signed in is the start page too.
-}
enter : Model -> ( Model, Cmd Msg )
enter model =
    case model.auth of
        SignedIn signedIn ->
            let
                shelled =
                    { model | shell = AppShell.setPage (Navigation.entries model.settings (Just signedIn)) (Route.section model.route) model.shell }

                context =
                    contextOf model signedIn
            in
            if (model.route == Route.Home || model.route == Route.SignIn) && Context.can context "tenant.read" && signedIn.user.kind == "staff" then
                ( shelled, Nav.replaceUrl model.navKey (Route.href Route.Tenants) )

            else
                let
                    ( pages, cmd, outs ) =
                        Pages.enter context model.route model.query shelled.pages
                in
                applyAll outs ( { shelled | pages = pages }, Cmd.map PagesMsg cmd )

        _ ->
            ( model, Cmd.none )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    let
        locale =
            Settings.locale model.settings
    in
    { title =
        (case model.auth of
            SignedIn _ ->
                title model

            _ ->
                Copy.signIn locale
        )
            ++ " - "
            ++ Copy.appName locale
    , body =
        [ Klar.stylesheetFor model.settings
        , case model.auth of
            Checking ->
                Layout.container [ Layout.maxWidth 420, Layout.padding 6 ]
                    [ Text.title (Copy.appName locale)
                    , Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings model.settings ] (Copy.checkingSession locale)
                    ]

            SignedOut ->
                Html.map SignInMsg (Page.SignIn.view model.settings model.signIn)

            SignedIn signedIn ->
                viewShell model signedIn
        ]
    }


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
                [ SideNav.entries (Navigation.entries model.settings (Just signedIn)), SideNav.settings model.settings ]
                model.shell
            )
         , AppShell.userName signedIn.user.name
         , AppShell.userRole
            (if signedIn.user.kind == "staff" then
                Copy.roleName locale (Maybe.withDefault "" signedIn.user.staffRole)

             else
                signedIn.user.roleName
            )
         , AppShell.userMenu
            (Menu.view UserMenuMsg
                [ Menu.kebab (Copy.userMenu locale)
                , Menu.alignEnd
                , Menu.settings model.settings
                , Menu.items [ Menu.item (Copy.signOut locale) SignOutClicked |> Menu.withIcon Icon.logOut ]
                ]
                model.userMenu
            )
         , AppShell.pageTitle (title model)
         , AppShell.contentMaxWidth 1400
         , AppShell.overlays [ Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts ]
         ]
            ++ banners model
        )
        [ Html.map PagesMsg page.header
        , Html.map PagesMsg page.body
        ]


{-| The slot above the page for banners (impersonation, S8). None yet.
-}
banners : Model -> List (AppShell.Attribute Msg)
banners _ =
    []
