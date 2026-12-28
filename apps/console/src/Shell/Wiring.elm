port module Shell.Wiring exposing (apply, applyAll, contextOf, enter, enterHome, follow, keySeed, loadAccept, mayElse, originOf, peopleOf, placeOf, recheck, reload, session, signedInAnew, signedInAs, signedOut, slugOf, syncBell, title, tokenOf)

{-| What Main does with a session, an address and the answers pages give: sign in and out, open a
route, apply a page's request.
-}

import Api.Session exposing (Session)
import Browser
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Dict
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Api as KlarApi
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
import Transport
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
    Context.fromSession model.settings model.origin (keySeed model) model.zoneKey (placeOf model) signedIn


{-| Has the person's role or what it may do changed since the session was read? Then the menu, the
header and the page are out of date.
-}
mayElse : Session -> Session -> Bool
mayElse before after =
    let
        rights session_ =
            ( ( session_.user.staffRole, session_.user.roleId )
            , List.sort session_.permissions
            , List.sort session_.tenantPermissions
            )
    in
    rights before /= rights after


{-| The entities in the changes answer that may change what this person may do.
-}
peopleOf : Session -> List String
peopleOf signedIn =
    if signedIn.user.kind == "staff" then
        [ "staff" ]

    else
        [ "user", "role" ]


{-| The organisation whose page a staff member has open. A member has one organisation, the shell
says nothing about it.
-}
placeOf : Model -> Maybe Context.Place
placeOf model =
    case ( session model |> Maybe.map (.user >> .kind), Route.tenantOf model.route ) of
        ( Just "staff", Just id ) ->
            Just { id = id, name = Maybe.withDefault "" (Dict.get id model.tenantNames) }

        _ ->
            Nothing


{-| The name of the organisation whose page is opened, for the side navigation, the trail above
the page and the tab. The overview asks again: it is where a new name is seen.
-}
loadTenantName : Model -> Cmd Msg
loadTenantName model =
    case placeOf model of
        Just place ->
            if String.isEmpty place.name || model.route == Route.Tenant place.id then
                Transport.send (Settings.locale model.settings)
                    (KlarApi.get ("/api/tenants/" ++ String.fromInt place.id) (Decode.field "name" Decode.string))
                    (GotTenantName place.id)

            else
                Cmd.none

        Nothing ->
            Cmd.none


{-| The seed of the Idempotency-Keys of this message: the page load's own text and the number of the
message (Main counts them), so no two writes a person makes get the same key.
-}
keySeed : Model -> String
keySeed model =
    model.seed ++ "-" ++ String.fromInt model.counter


{-| The title of the page; for staff on a page of an organisation with its name, so two tabs with
two customers can be told apart.
-}
title : Model -> String
title model =
    let
        page =
            Route.title (Settings.locale model.settings) model.route
    in
    case placeOf model of
        Just place ->
            if String.isEmpty place.name then
                page

            else
                page ++ " - " ++ place.name

        Nothing ->
            page


{-| Is the session still the one the screen shows? Asked while a staff member views as a member
(the customer may switch support access off at any time) and after a change that may demand more
of the session (two-step sign-in).
-}
recheck : Model -> Cmd Msg
recheck model =
    Transport.send (Settings.locale model.settings) (KlarApi.get "/api/session" Api.Session.sessionDecoder) Rechecked


{-| Ask for the session again (after a view as starts or stops) and open this route with it.
-}
reload : Model -> Route -> Cmd Msg
reload model route =
    Transport.send (Settings.locale model.settings) (KlarApi.get "/api/session" Api.Session.sessionDecoder) (Reloaded route)


{-| The changes poll says how the inbox stands; the bell asks for it again when it shows something else.
-}
syncBell : { news | unread : Int, newestNotification : Int } -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
syncBell news ( model, cmd ) =
    if hasBell model then
        let
            ( bell, bellCmd ) =
                Bell.sync model.settings news model.bell
        in
        ( { model | bell = bell }, Cmd.batch [ cmd, Cmd.map BellMsg bellCmd ] )

    else
        ( model, cmd )


{-| A person has an inbox; a staff member who views as somebody has not theirs.
-}
hasBell : Model -> Bool
hasBell model =
    case session model of
        Just signedIn ->
            signedIn.impersonation == Nothing

        Nothing ->
            False


{-| Somebody signed in. The same person after a session that ended comes back to the draft that was kept;
for everybody else the page starts afresh, and nothing of the person before is left in it.
-}
signedInAs : Session -> Model -> ( Model, Cmd Msg )
signedInAs signedIn model =
    if model.resume == Just signedIn.user.id then
        begin signedIn { model | resume = Nothing }

    else
        signedInAnew signedIn { model | resume = Nothing, tenantNames = Dict.empty, toasts = Toast.dismissAll model.toasts }


{-| The session is another one: every page model is dropped, and so are the answers that are on their way.
-}
signedInAnew : Session -> Model -> ( Model, Cmd Msg )
signedInAnew signedIn model =
    begin signedIn { model | pages = Pages.init, guard = LeaveGuard.setDirty () False model.guard, session = model.session + 1 }


{-| Take over the person's preferences (and keep them for the sign-in page), then open the page the address names.
-}
begin : Session -> Model -> ( Model, Cmd Msg )
begin signedIn model =
    let
        ( settings, zoneKey ) =
            Preferences.fromSession signedIn.preferences { zone = model.browserZone, settings = model.browser } model.settings

        ( next, cmd ) =
            enter True { model | auth = SignedIn signedIn, settings = settings, zoneKey = zoneKey, bell = Bell.init model.bell.keys, palette = Palette.init }

        ( bell, bellCmd ) =
            if hasBell next then
                Bell.load settings next.bell

            else
                ( next.bell, Cmd.none )

        demoCmd =
            if signedIn.demo then
                Transport.send (Settings.locale settings) (KlarApi.get "/api/demo-users" Api.Session.demoUsersDecoder) GotDemoUsers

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

        ( keys, request ) =
            KlarApi.writeAnew
                { method = "PUT", url = "/api/preferences", body = Just (Encode.object [ ( key, Encode.string value ) ]) }
                (Decode.succeed ())
                model.keys

        ( pages, pagesCmd ) =
            Pages.reworded settings model.pages
    in
    ( { model | settings = settings, zoneKey = zoneKey, keys = keys, pages = pages }
    , Cmd.batch
        [ savePreferences (Settings.encodePreferences settings)
        , Transport.send (Settings.locale settings) request PreferenceSaved
        , Cmd.map PagesMsg pagesCmd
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

        FocusOn id ->
            ( model, Cmd.batch [ cmd, Klar.focus id Focused ] )

        CheckSession ->
            ( model, Cmd.batch [ cmd, recheck model ] )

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
ended by itself, an open draft (and whose it is). The address stays, so the person comes back to the
page they were on. A session that has ended ends only once: the answers of two requests may both say so.
-}
signedOut : Bool -> Model -> ( Model, Cmd Msg )
signedOut ended model =
    if ended && model.auth == SignedOut then
        ( model, Cmd.none )

    else
        leave ended model


leave : Bool -> Model -> ( Model, Cmd Msg )
leave ended model =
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
        , resume =
            if ended then
                session model |> Maybe.map (.user >> .id)

            else
                Nothing
        , session = model.session + 1
        , bell = Bell.init model.bell.keys
        , palette = Palette.init
        , shell = AppShell.setPage (Navigation.entries model.settings Nothing Nothing) model.route model.shell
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
`opened` says that the person came from another page, or signed in: the page reads its rows again.
-}
enter : Bool -> Model -> ( Model, Cmd Msg )
enter opened model =
    case model.auth of
        SignedIn signedIn ->
            let
                shelled =
                    { model | shell = AppShell.setPage (Navigation.entries model.settings (placeOf model) (Just signedIn)) (Navigation.current model.route) model.shell }

                context =
                    contextOf model signedIn |> (\it -> { it | opened = opened })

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
                applyAll outs
                    ( { shelled | pages = pages }
                    , Cmd.batch
                        [ Cmd.map PagesMsg cmd
                        , loadTenantName model
                        , if signedIn.impersonation == Nothing then
                            Cmd.none

                          else
                            recheck model
                        ]
                    )

        SignedOut ->
            -- a link from the sign-in page to the identity provider: it has no shell and no session
            if slugOf model.route /= "" && model.provider.slug /= slugOf model.route then
                ( { model | provider = Page.SsoLogin.init (slugOf model.route) }, loadAccept model.settings model.route )

            else
                ( model, Cmd.none )

        Checking ->
            ( model, Cmd.none )
