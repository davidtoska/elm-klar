module Main exposing (main)

{-| Console: the admin console of Fjordbase AS. Main owns the session (`Checking`, `SignedOut`
or `SignedIn`), the shell, the settings, the toasts and which route is open; the pages live
behind `Pages`. Every request is made by `Klar.Api` and goes through `Transport`.
-}

import Api
import Api.Search as Search
import Api.Session
import Banner
import Browser
import Browser.Events
import Browser.Navigation as Nav
import Context exposing (Out(..))
import Copy
import Copy.Support as SupportTexts
import Dict
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard exposing (Change(..))
import Klar.Menu as Menu
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Theme as Theme
import Klar.Toast as Toast
import Live
import Navigation
import Page.AcceptInvitation
import Page.SignIn
import Page.SsoLogin
import Pages
import Preferences
import Route
import Shell.Bell as Bell
import Shell.Keys exposing (keyRoute, shortcuts)
import Shell.Palette as Palette
import Shell.Types exposing (Auth(..), Model, Msg(..))
import Shell.View as View
import Shell.Wiring exposing (apply, applyAll, contextOf, enter, enterHome, follow, keySeed, loadAccept, mayElse, originOf, peopleOf, placeOf, recheck, reload, session, signedInAnew, signedInAs, signedOut, slugOf, syncBell, tokenOf)
import Task
import Time
import Transport
import Url exposing (Url)


main : Program Decode.Value Model Msg
main =
    Browser.application
        { init = init
        , view = View.view
        , update = update
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


{-| While a staff member views as a member the clock ticks, so the banner's minutes left count down
and the end of the session is noticed.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ case session model |> Maybe.andThen .impersonation of
            Just _ ->
                Time.every (toFloat Banner.tickMs) Tick

            Nothing ->
                Sub.none
        , Browser.Events.onVisibilityChange VisibilityChanged
        , case session model of
            Just _ ->
                Shortcut.subscription ShortcutMsg (shortcuts (Settings.locale model.settings)) model.shortcuts

            Nothing ->
                Sub.none
        , case session model of
            Just signedIn ->
                if Live.isRunning model.live then
                    Time.every (toFloat signedIn.pollMs) PollTick

                else
                    Sub.none

            Nothing ->
                Sub.none
        ]


init : Decode.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init raw url key =
    let
        flags =
            Flags.decode raw

        route =
            Route.parse url
    in
    ( { route = route
      , origin = originOf url
      , query = Route.queryOf url
      , settings = flags.settings
      , browser = flags.browser
      , shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (Navigation.entries flags.settings Nothing Nothing) route
      , navKey = key
      , auth = Checking
      , seed = flags.seed
      , counter = 0
      , keys = KlarApi.keys flags.seed
      , resume = Nothing
      , session = 0
      , zoneKey = "browser"
      , browserZone = Time.utc
      , demoUsers = []
      , signIn = Page.SignIn.init False
      , accept = Page.AcceptInvitation.init (tokenOf route)
      , provider = Page.SsoLogin.init (slugOf route)
      , userMenu = Menu.init "user-menu"
      , toasts = Toast.init "toasts"
      , pages = Pages.init
      , guard = LeaveGuard.initAt "leave-dialog" key Route.parse url
      , live = Live.init
      , bell = Bell.init (KlarApi.keys (flags.seed ++ "-bell"))
      , palette = Palette.init
      , help = ShortcutHelp.init "shortcut-help"
      , shortcuts = Shortcut.init
      , tenantNames = Dict.empty
      }
    , Cmd.batch
        [ Transport.send (Settings.locale flags.settings) (KlarApi.get "/api/session" Api.Session.sessionDecoder) GotSession
        , Task.map2 Tuple.pair Time.here Time.now |> Task.perform GotTime
        , loadAccept flags.settings route
        ]
    )



-- UPDATE


{-| Every command is marked with the session it was sent in, and each sign-in is another one, also the same
person's. What comes back to the pages and the shell from an earlier one is dropped: somebody else may use the
page now, and must not get their rows, and a late "you are not signed in" is not about the session of today.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            step msg model
    in
    ( next, Cmd.map (From next.session) cmd )


{-| The answers that belong to the person who asked. The sign-in page, the drawing and the clock do not.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        PagesMsg _ ->
            True

        BellMsg _ ->
            True

        PaletteMsg _ ->
            True

        GotTenantName _ _ ->
            True

        GotChanges _ ->
            True

        Rechecked _ ->
            True

        Reloaded _ _ ->
            True

        GotStop _ ->
            True

        _ ->
            False


{-| Every message is counted: the count is in the seed of the Idempotency-Keys (`Shell.Wiring.keySeed`).
-}
step : Msg -> Model -> ( Model, Cmd Msg )
step msg previous =
    let
        model =
            { previous | counter = previous.counter + 1 }
    in
    case msg of
        From sent inner ->
            case ( sent == model.session, inner ) of
                ( False, GotSignOut reply ) ->
                    -- it ended a session that is over: whoever is here has signed in since
                    ( { previous | keys = Tuple.first (KlarApi.settle reply previous.keys) }, Cmd.none )

                ( False, GotSwitch (Err _) ) ->
                    ( previous, Cmd.none )

                ( False, _ ) ->
                    if isOfSession inner then
                        ( previous, Cmd.none )

                    else
                        step inner previous

                ( True, _ ) ->
                    step inner previous

        ShellMsg inner ->
            let
                ( shell, cmd, address ) =
                    AppShell.update inner model.shell
            in
            case address of
                Just url ->
                    -- The shell reports the address, the guard says whether to open it (a Back
                    -- press with unsaved work is held and asks first).
                    let
                        ( guard, guardCmd, change ) =
                            LeaveGuard.onUrlChange Route.parse url model.guard

                        cmds =
                            Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ]
                    in
                    if change == Unchanged then
                        ( { model | shell = shell, guard = guard }, cmds )

                    else
                        enter (Route.parse url /= model.route) { model | route = Route.parse url, query = Route.queryOf url, shell = shell, guard = guard }
                            |> Tuple.mapSecond (\enterCmd -> Cmd.batch [ cmds, enterCmd ])

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        LinkClicked (Browser.Internal url) ->
            case LeaveGuard.request (Route.parse url) model.guard of
                LeaveGuard.Proceed _ ->
                    follow (Browser.Internal url) model

                LeaveGuard.Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        LinkClicked request ->
            follow request model

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    -- "Leave": the draft is given up, the edit page starts from the server next time.
                    ( { model | guard = guard, pages = Pages.discard model.pages }
                    , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
                    )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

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
            ( { model
                | browserZone = zone
                , settings = model.settings |> Settings.withZone (Preferences.zoneOf model.zoneKey zone) |> Settings.withNow now
              }
            , Cmd.none
            )

        GotDemoUsers (Ok users) ->
            ( { model | demoUsers = users }, Cmd.none )

        GotDemoUsers (Err _) ->
            ( model, Cmd.none )

        SwitchTo email ->
            ( model
            , Transport.send (Settings.locale model.settings)
                (KlarApi.query "/api/session/switch" (Encode.object [ ( "email", Encode.string email ) ]) Api.Session.sessionDecoder)
                GotSwitch
            )

        GotSwitch (Ok signedIn) ->
            enterHome signedIn { model | resume = Nothing }

        GotSwitch (Err problem) ->
            if KlarApi.sessionEnded problem then
                signedOut True model

            else
                apply (Notify Theme.Danger (Copy.switchFailed (Settings.locale model.settings) (Api.message (Settings.locale model.settings) problem))) ( model, Cmd.none )

        Focused ->
            ( model, Cmd.none )

        PreferenceSaved reply ->
            ( { model | keys = Tuple.first (KlarApi.settle reply model.keys) }, Cmd.none )

        StopViewing ->
            let
                ( keys, request ) =
                    Banner.stop model.keys
            in
            ( { model | keys = keys }, Transport.send (Settings.locale model.settings) request GotStop )

        GotStop reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok tenantId ->
                    ( settled, reload settled (Route.Tenant tenantId) )

                Err problem ->
                    if KlarApi.sessionEnded problem then
                        signedOut True settled

                    else
                        apply (Notify Theme.Danger (SupportTexts.stopFailed (Settings.locale model.settings))) ( settled, Cmd.none )

        Reloaded route (Ok signedIn) ->
            -- Start or stop of a view as a member. The keys start afresh too: the end of the view before,
            -- when its answer was lost, is not the end of the next one, though the request is the same.
            let
                ( next, cmd ) =
                    signedInAnew signedIn { model | keys = KlarApi.keys (keySeed model ++ "-shell"), route = route, query = "" }
            in
            ( next, Cmd.batch [ cmd, Nav.pushUrl model.navKey (Route.href route) ] )

        Reloaded _ (Err _) ->
            signedOut False model

        Rechecked (Ok answered) ->
            case session model of
                Just signedIn ->
                    case ( signedIn.impersonation, answered.impersonation ) of
                        ( Just viewing, Nothing ) ->
                            -- the customer switched support access off, a colleague ended it, or the time was up
                            step (Reloaded (Route.Tenant viewing.tenantId) (Ok answered)) model
                                |> apply (Notify Theme.Warning (SupportTexts.sessionOver (Settings.locale model.settings) viewing.tenantName))

                        _ ->
                            if signedIn.user.id == answered.user.id && signedIn.secondFactor /= answered.secondFactor then
                                step (Reloaded model.route (Ok answered)) model

                            else if signedIn.user.id == answered.user.id && mayElse signedIn answered then
                                -- another role: the menu, the header and the page follow at once
                                enter True { model | auth = SignedIn answered }

                            else if signedIn.user.id == answered.user.id then
                                ( { model | auth = SignedIn { signedIn | user = answered.user, impersonation = answered.impersonation } }, Cmd.none )

                            else
                                ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Rechecked (Err failure) ->
            if KlarApi.sessionEnded failure then
                signedOut True model

            else
                ( model, Cmd.none )

        GotTenantName id (Ok name) ->
            let
                named =
                    { model | tenantNames = Dict.insert id name model.tenantNames }
            in
            ( { named | shell = AppShell.setPage (Navigation.entries named.settings (placeOf named) (session named)) (Navigation.current named.route) named.shell }
            , Cmd.none
            )

        GotTenantName _ (Err _) ->
            ( model, Cmd.none )

        Tick now ->
            case model.auth of
                SignedIn signedIn ->
                    let
                        counted =
                            Banner.countDown signedIn
                    in
                    ( { model | settings = Settings.withNow now model.settings, auth = SignedIn counted }
                    , recheck model
                    )

                _ ->
                    ( { model | settings = Settings.withNow now model.settings }, Cmd.none )

        LiveToggled ->
            ( { model | live = Live.toggle model.live }, Cmd.none )

        VisibilityChanged visibility ->
            ( { model | live = Live.setVisible (visibility == Browser.Events.Visible) model.live }, Cmd.none )

        PollTick _ ->
            case model.auth of
                SignedIn _ ->
                    ( model, Live.request model.settings model.live GotChanges )

                _ ->
                    ( model, Cmd.none )

        GotChanges (Err failure) ->
            if KlarApi.sessionEnded failure then
                signedOut True model

            else if KlarApi.code failure == "mfaRequired" then
                -- the organisation asks for two-step sign-in now: the page that sets it up is next
                ( model, recheck model )

            else
                ( model, Cmd.none )

        GotChanges (Ok answer) ->
            case session model of
                Just signedIn ->
                    let
                        first =
                            model.live.latest == 0

                        live =
                            Live.withLatest answer.latest model.live

                        -- the first answer only learns where the log is: what changed before it is not in it
                        mayDiffer =
                            first || List.any (\entity -> List.member entity (peopleOf signedIn)) answer.entities

                        ( pages, cmd, outs ) =
                            if first || List.isEmpty answer.entities then
                                ( model.pages, Cmd.none, [] )

                            else
                                Pages.refresh (contextOf model signedIn) model.route answer.entities model.pages
                    in
                    applyAll outs
                        ( { model | live = live, pages = pages }
                        , Cmd.batch
                            [ Cmd.map PagesMsg cmd
                            , if mayDiffer then
                                recheck model

                              else
                                Cmd.none
                            ]
                        )
                        |> syncBell answer

                Nothing ->
                    ( model, Cmd.none )

        BellMsg inner ->
            let
                ( bell, cmd, outs ) =
                    Bell.update model.settings inner model.bell
            in
            applyAll outs ( { model | bell = bell }, Cmd.map BellMsg cmd )

        PaletteMsg inner ->
            case session model of
                Just signedIn ->
                    let
                        ( palette, cmd, outs ) =
                            Palette.update (contextOf model signedIn) inner model.palette
                    in
                    applyAll outs ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        PaletteRun action ->
            case action of
                Palette.GoTo url ->
                    apply (Go url) ( model, Cmd.none )

                Palette.OpenHit hit ->
                    apply (Go (Search.hitHref hit)) ( { model | palette = Palette.remember hit model.palette }, Cmd.none )

                Palette.Choose key value ->
                    apply (SetPreference key value) ( model, Cmd.none )

                Palette.StopViewing ->
                    step StopViewing model

        HelpMsg inner ->
            let
                ( help, cmd ) =
                    ShortcutHelp.update inner model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        OpenPalette ->
            let
                ( palette, cmd ) =
                    Palette.open model.palette
            in
            ( { model | palette = palette }, Cmd.map PaletteMsg cmd )

        OpenHelp ->
            let
                ( help, cmd ) =
                    ShortcutHelp.open "" model.help
            in
            ( { model | help = help }, Cmd.map HelpMsg cmd )

        ShortcutMsg inner ->
            let
                ( state, fired ) =
                    Shortcut.update (shortcuts (Settings.locale model.settings)) inner model.shortcuts

                next =
                    { model | shortcuts = state }
            in
            case ( fired, session model ) of
                ( Just fire, Just _ ) ->
                    step fire next

                _ ->
                    ( next, Cmd.none )

        KeyGo key ->
            case session model |> Maybe.andThen (\signedIn -> keyRoute (contextOf model signedIn) key) of
                Just route ->
                    apply (Go (Route.href route)) ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        KeyNew ->
            case session model of
                Just signedIn ->
                    if model.route == Route.Tenants && signedIn.user.kind == "staff" && List.member "tenant.create" signedIn.permissions then
                        apply (Go (Route.href Route.TenantNew)) ( model, Cmd.none )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        KeyEdit ->
            case ( session model, model.route ) of
                ( Just signedIn, Route.Tenant id ) ->
                    if Context.canInTenant (contextOf model signedIn) "org.update" then
                        apply (Go (Route.href (Route.TenantEdit id))) ( model, Cmd.none )

                    else
                        ( model, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        GotSession (Ok signedIn) ->
            signedInAs signedIn model

        GotSession (Err _) ->
            signedOut False model

        SignInMsg inner ->
            let
                ( form, cmd, result ) =
                    Page.SignIn.update model.settings inner model.signIn
            in
            case result of
                Just signedIn ->
                    signedInAs signedIn { model | signIn = form }

                Nothing ->
                    ( { model | signIn = form }, Cmd.map SignInMsg cmd )

        AcceptMsg inner ->
            let
                ( accept, cmd, result ) =
                    Page.AcceptInvitation.update model.settings inner model.accept
            in
            case result of
                Just signedIn ->
                    -- The person has an account now and is signed in: leave the invitation address.
                    enterHome signedIn { model | accept = accept }

                Nothing ->
                    ( { model | accept = accept }, Cmd.map AcceptMsg cmd )

        ProviderMsg inner ->
            let
                ( provider, cmd, result ) =
                    Page.SsoLogin.update model.settings inner model.provider
            in
            case result of
                Just signedIn ->
                    enterHome signedIn { model | provider = provider }

                Nothing ->
                    ( { model | provider = provider }, Cmd.map ProviderMsg cmd )

        SignOutClicked ->
            let
                ( keys, request ) =
                    KlarApi.write { method = "DELETE", url = "/api/session", body = Nothing } (Decode.succeed ()) model.keys
            in
            ( { model | keys = keys }, Transport.send (Settings.locale model.settings) request GotSignOut )

        GotSignOut reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case ( result, model.auth ) of
                ( Err problem, SignedIn _ ) ->
                    if KlarApi.sessionEnded problem then
                        signedOut False settled

                    else
                        -- the cookie still opens the session: the sign-in page would say something else
                        apply (Notify Theme.Danger (Copy.signOutFailed (Settings.locale model.settings) (Api.message (Settings.locale model.settings) problem))) ( settled, Cmd.none )

                _ ->
                    signedOut False settled

        PagesMsg inner ->
            case session model of
                Just signedIn ->
                    let
                        ( pages, cmd, outs ) =
                            Pages.update (contextOf model signedIn) inner model.pages

                        -- Only a page message edits a form, so the guard learns of it here.
                        guard =
                            LeaveGuard.setDirty () (Pages.isDirty pages) model.guard
                    in
                    applyAll outs ( { model | pages = pages, guard = guard }, Cmd.map PagesMsg cmd )

                Nothing ->
                    ( model, Cmd.none )
