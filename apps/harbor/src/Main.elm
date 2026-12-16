port module Main exposing (main)

import Api exposing (Actor, DemoUser, Failure, User)
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Browser
import Browser.Navigation as Nav
import Command
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Dict
import File exposing (File)
import File.Select
import Html
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customers as Customers
import Page.Home
import Page.NoAccess
import Page.NotFound
import Page.Record
import Page.Settings
import Page.SignIn as SignIn
import Preferences
import Route exposing (Route)
import Screen exposing (Screen(..), isNoAccess, screenOf)
import Task
import Time
import Ui
import Ui.ActionForm as ActionForm
import Url exposing (Url)


{-| The one port besides printing (COMMON 1.14): the text `Settings.encodePreferences` wrote,
for `localStorage` under `harbor.preferences`, so the sign-in page is already in the person's
language and mode.
-}
port savePreferences : String -> Cmd msg


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , session : Remote User
    , previousActor : Maybe Actor
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , command : Command.State
    , generation : Int
    , notice : Maybe ( Theme.Tone, String )
    , uploading : Bool
    , customers : Customers.Model
    , query : String
    }


type Msg
    = ShellMsg AppShell.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Failure User)
    | WorkspaceReply Int (Result Failure Workspace)
    | PageReply Int (Result Failure Page)
    | DetailReply Int (Result Failure Detail)
    | SignInMsg SignIn.Msg
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser DemoUser
    | DemoSwitched (Result Failure User)
    | Logout
    | LoggedOut (Result Failure Bool)
    | TableMsg Table.Msg
    | CommandMsg Command.Msg
    | Refresh
    | Tick Time.Posix
    | ToggleLocale
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | DismissNotice
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Failure Outcome)
    | CustomersMsg Customers.Msg
    | NoOp


main : Program D.Value Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Time.every 5000 Tick
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        ( signIn, signInCmd ) =
            SignIn.init
    in
    ( { key = key
      , nonce = D.decodeValue (D.field "seed" D.string) flags |> Result.withDefault "seed"
      , route = Route.parse url
      , shell = AppShell.init { id = "harbor", key = key, url = url }
      , guard = LeaveGuard.initAt "leave-harbor" key Route.parse url
      , settings = Preferences.fromFlags flags
      , session = Remote.Loading
      , previousActor = Nothing
      , signIn = signIn
      , userMenu = Menu.init "user-menu"
      , workspace = Remote.NotAsked
      , page = Remote.NotAsked
      , detail = Remote.NotAsked
      , table = Table.init "records"
      , command = Command.init
      , generation = 0
      , notice = Nothing
      , uploading = False
      , customers = Customers.init
      , query = Route.query url
      }
    , Cmd.batch [ Api.get "session" Api.userDecoder (SessionReply 0), Cmd.map SignInMsg signInCmd, Task.perform Tick Time.now ]
    )


currentUser : Model -> Maybe User
currentUser model =
    Remote.toMaybe model.session


currentActor : Model -> Maybe Actor
currentActor model =
    currentUser model |> Maybe.map .actor


context : Model -> User -> Context
context model user =
    Context.init model.settings user model.nonce


scoped : Model -> String -> String
scoped model =
    Api.scoped (currentActor model)


get : Model -> String -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


refresh : Model -> ( Model, Cmd Msg )
refresh model =
    case currentUser model of
        Nothing ->
            ( model, Cmd.none )

        Just user ->
            if model.route.org /= user.actor.org then
                ( model, Nav.replaceUrl model.key (Route.href (Route.work user.actor.org)) )

            else
                let
                    generation =
                        model.generation + 1

                    base =
                        { model | generation = generation, workspace = Remote.refresh model.workspace }

                    workspaceCmd =
                        get model "workspace" Api.Records.workspaceDecoder (WorkspaceReply generation)
                in
                case ( screenOf user model.route, model.route.page ) of
                    ( ShowRecords, Route.Kind kind ) ->
                        ( { base | page = Remote.refresh model.page }, Cmd.batch [ workspaceCmd, get model (Api.listUrl kind (Table.query model.table)) Api.Records.pageDecoder (PageReply generation) ] )

                    ( ShowCustomers, _ ) ->
                        Customers.enter (scoped model) model.query model.customers |> customersDid base |> Tuple.mapSecond (\cmd -> Cmd.batch [ workspaceCmd, cmd ])

                    ( ShowRecords, Route.Item kind id ) ->
                        ( { base | detail = Remote.refresh model.detail }, Cmd.batch [ workspaceCmd, get model (kind ++ "/" ++ id) Api.Records.detailDecoder (DetailReply generation) ] )

                    _ ->
                        ( base, workspaceCmd )


{-| A step of the customer list: its commands, and the address it says the list is at now.
-}
customersDid : Model -> ( Customers.Model, Cmd Customers.Msg, Customers.Out ) -> ( Model, Cmd Msg )
customersDid model ( customers, cmd, out ) =
    let
        next =
            { model | customers = customers }
    in
    case out of
        Err () ->
            ( authenticationFailure (Failure 401 "unauthenticated" "" Dict.empty) next, Cmd.map CustomersMsg cmd )

        Ok (Just query) ->
            ( { next | query = query }
            , Cmd.batch
                [ Cmd.map CustomersMsg cmd
                , if query == model.query then
                    Cmd.none

                  else
                    Nav.replaceUrl model.key (Route.href model.route ++ Route.withQuery query)
                ]
            )

        Ok Nothing ->
            ( next, Cmd.map CustomersMsg cmd )


authenticationFailure : Failure -> Model -> Model
authenticationFailure failure model =
    if failure.status == 401 || failure.status == 403 then
        { model
            | session = Remote.Failed (Api.failureProblem failure)
            , previousActor = currentActor model |> Maybe.map Just |> Maybe.withDefault model.previousActor
            , workspace = Remote.NotAsked
            , page = Remote.NotAsked
            , detail = Remote.NotAsked
            , generation = model.generation + 1
        }

    else
        model


{-| A reply for the current generation: a 401 or 403 ends the session, and the data is
settled unless the session ended.
-}
settleReply : Int -> Result Failure a -> Model -> (Remote a -> Model -> Model) -> (Result Failure a -> Remote a) -> ( Model, Cmd Msg )
settleReply generation result model set settled =
    if generation /= model.generation then
        ( model, Cmd.none )

    else
        let
            next =
                case result of
                    Err failure ->
                        authenticationFailure failure model

                    Ok _ ->
                        model
        in
        if currentActor next == Nothing then
            ( set Remote.NotAsked next, Cmd.none )

        else
            ( set (settled result) next, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ShellMsg inner ->
            let
                ( shell, cmd, changed ) =
                    AppShell.update inner model.shell
            in
            case changed of
                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

                Just url ->
                    if Route.parse url == model.route then
                        { model | shell = shell, query = Route.query url }
                            |> (\next ->
                                    case currentUser next |> Maybe.map (\user -> screenOf user next.route) of
                                        Just ShowCustomers ->
                                            Customers.enter (scoped next) next.query next.customers |> customersDid next

                                        _ ->
                                            ( next, Cmd.none )
                               )
                            |> Tuple.mapSecond (\c -> Cmd.batch [ Cmd.map ShellMsg cmd, c ])

                    else
                        let
                            ( guard, guardCmd, change ) =
                                LeaveGuard.onUrlChange Route.parse url model.guard

                            next =
                                { model | shell = shell, guard = guard }
                        in
                        case change of
                            LeaveGuard.Enter route ->
                                let
                                    ( loaded, loadCmd ) =
                                        refresh
                                            { next
                                                | route = route
                                                , query = Route.query url
                                                , command = Command.closeEditor next.command
                                                , page = Remote.NotAsked
                                                , detail = Remote.NotAsked
                                                , table =
                                                    if Route.kind route == Route.kind model.route then
                                                        model.table

                                                    else
                                                        Table.init "records"
                                                , shell = AppShell.setPage (navigation next) (Route.kind route) shell
                                            }
                                in
                                ( loaded, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd, loadCmd ] )

                            _ ->
                                ( next, Cmd.batch [ Cmd.map ShellMsg cmd, Cmd.map GuardMsg guardCmd ] )

        LinkClicked request ->
            case request of
                Browser.Internal url ->
                    case LeaveGuard.request (Route.parse url) model.guard of
                        LeaveGuard.Proceed _ ->
                            AppShell.follow request model.shell |> Tuple.mapBoth (\shell -> { model | shell = shell }) (Cmd.map ShellMsg)

                        LeaveGuard.Hold guard cmd ->
                            ( { model | guard = guard }, Cmd.map GuardMsg cmd )

                Browser.External href ->
                    ( model, Nav.load href )

        GuardMsg inner ->
            let
                ( guard, cmd, decision ) =
                    LeaveGuard.update inner model.guard
            in
            case decision of
                Just answer ->
                    ( { model | guard = guard, command = Command.closeEditor model.command }, Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ] )

                Nothing ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd )

        SessionReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none )

            else
                case result of
                    Err failure ->
                        ( { model | session = Remote.Failed (Api.failureProblem failure), signIn = SignIn.clearPassword model.signIn }, Cmd.none )

                    Ok user ->
                        signedIn user model

        SignInMsg inner ->
            case SignIn.update inner model.signIn of
                ( signIn, _, Just credentials ) ->
                    if Remote.isLoading model.session then
                        ( model, Cmd.none )

                    else
                        ( { model | session = Remote.Loading, generation = model.generation + 1, signIn = SignIn.hidePassword signIn }, SignIn.request credentials (SessionReply (model.generation + 1)) )

                ( signIn, cmd, Nothing ) ->
                    ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )

        UserMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner model.userMenu
            in
            ( { model | userMenu = menu }, Cmd.map UserMenuMsg cmd )

        SwitchDemoUser user ->
            ( model, Api.post "demo-session" (E.object [ ( "email", E.string user.email ) ]) Api.userDecoder DemoSwitched )

        DemoSwitched result ->
            case result of
                Err failure ->
                    ( authenticationFailure failure { model | notice = Just ( Theme.Warning, failure.message ) }, Cmd.none )

                Ok user ->
                    let
                        route =
                            -- The address stays when the new role may open it; else home.
                            if model.route.org == user.actor.org && not (isNoAccess (screenOf user model.route)) then
                                model.route

                            else
                                Route.work user.actor.org
                    in
                    signedIn user
                        { model
                            | route = route
                            , generation = model.generation + 1
                            , workspace = Remote.NotAsked
                            , page = Remote.NotAsked
                            , detail = Remote.NotAsked
                            , notice = Nothing
                        }

        Logout ->
            let
                ( sequence, command ) =
                    Command.takeSequence model.command
            in
            ( { model | command = command }, Api.change (model.nonce ++ "-signout-" ++ String.fromInt sequence) "DELETE" "session" Nothing (D.field "signedOut" D.bool) LoggedOut )

        LoggedOut result ->
            case result of
                Err failure ->
                    ( { model | notice = Just ( Theme.Danger, failure.message ) }, Cmd.none )

                Ok _ ->
                    ( { model | session = Remote.NotAsked, previousActor = currentActor model, workspace = Remote.NotAsked, page = Remote.NotAsked, detail = Remote.NotAsked, command = Command.discard model.command, notice = Nothing, generation = model.generation + 1 }, Cmd.none )

        WorkspaceReply generation result ->
            let
                checked =
                    case result of
                        Ok workspace ->
                            if currentActor model == Just workspace.actor then
                                result

                            else
                                Err { status = 403, code = "sessionChanged", message = "Your workspace permissions changed. Sign in again to use your current access.", fields = Dict.empty }

                        Err _ ->
                            result
            in
            settleReply generation checked model (\remote m -> { m | workspace = remote }) (\_ -> Remote.settle model.workspace (Result.mapError Api.failureProblem result))

        PageReply generation result ->
            settleReply generation result model (\remote m -> { m | page = remote }) (Result.mapError Api.failureProblem >> Remote.settle model.page)

        DetailReply generation result ->
            settleReply generation result model (\remote m -> { m | detail = remote }) (Page.Record.settle model.detail)

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, request ) =
                    if Table.query table /= Table.query model.table then
                        refresh { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        CommandMsg inner ->
            let
                ( command, cmd, outs ) =
                    Command.update (commandEnv model) inner model.command

                ( next, cmds ) =
                    List.foldl applyOut ( { model | command = command }, [] ) outs
            in
            ( next, Cmd.batch (Cmd.map CommandMsg cmd :: List.reverse cmds) )

        Refresh ->
            let
                ( next, cmd ) =
                    refresh model
            in
            ( next
            , Cmd.batch
                [ cmd
                , Klar.focus
                    (if Route.record model.route == "" then
                        "records"

                     else
                        "record-detail"
                    )
                    NoOp
                ]
            )

        Tick instant ->
            let
                next =
                    { model | settings = Settings.withNow instant model.settings }
            in
            if Remote.isRefreshing model.workspace || Remote.isLoading model.workspace || model.uploading then
                ( next, Cmd.none )

            else
                refresh next

        ToggleLocale ->
            persistPreferences
                { model
                    | settings =
                        Settings.withLocale
                            (if Settings.locale model.settings == Locale.en then
                                Locale.nb

                             else
                                Locale.en
                            )
                            model.settings
                }

        SetLocale locale ->
            persistPreferences { model | settings = Settings.withLocale locale model.settings }

        SetMode mode ->
            persistPreferences { model | settings = Settings.withMode mode model.settings }

        SetDensity density ->
            persistPreferences { model | settings = Settings.withDensity density model.settings }

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        ChooseFile ->
            ( model, File.Select.file [] FileChosen )

        FileChosen file ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( sequence, command ) =
                            Command.takeSequence model.command
                    in
                    ( { model | uploading = True, command = command }, Api.upload (scoped model ("files/" ++ detail.record.id ++ "/stage")) (model.nonce ++ "-upload-" ++ String.fromInt sequence) detail.record.revision file Api.Records.outcomeDecoder (FileUploaded model.generation) )

                Nothing ->
                    ( model, Cmd.none )

        FileUploaded generation result ->
            if generation /= model.generation then
                ( { model | uploading = False }, Cmd.none )

            else
                case result of
                    Ok outcome ->
                        ( { model | uploading = False, notice = Just ( Theme.Info, outcome.message ) }, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org outcome.kind outcome.record)) )

                    Err failure ->
                        ( authenticationFailure failure { model | uploading = False, notice = Just ( Theme.Warning, failure.message ) }, Cmd.none )

        CustomersMsg inner ->
            Customers.update (scoped model) inner model.customers |> customersDid model

        NoOp ->
            ( model, Cmd.none )


{-| A session answer: the same person keeps the open editor and the pending command. The
saved preferences and the organisation's zone from the answer become the settings, and are
written to `localStorage` so the sign-in page speaks the person's language next time.
-}
signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        same =
            model.previousActor |> Maybe.map (\previous -> previous == user.actor) |> Maybe.withDefault False

        route =
            if model.route.org == user.actor.org then
                model.route

            else
                Route.work user.actor.org

        settings =
            Preferences.withUser user model.settings

        next =
            { model
                | session = Remote.Loaded user
                , previousActor = Just user.actor
                , route = route
                , settings = settings
                , command = Command.keepFor same model.command
                , guard = LeaveGuard.setDirty "editor" (same && Command.isDirty model.command) model.guard
            }

        ( loaded, cmd ) =
            refresh next
    in
    ( loaded
    , Cmd.batch
        [ cmd
        , savePreferences (E.encode 0 (Settings.encodePreferences settings))
        , Nav.replaceUrl model.key
            (Route.href route
                ++ (if route == model.route then
                        Route.withQuery model.query

                    else
                        ""
                   )
            )
        ]
    )


commandEnv : Model -> Command.Env
commandEnv model =
    { nonce = model.nonce
    , scope = scoped model
    , locale = Settings.locale model.settings
    , kind = Route.kind model.route
    , record = Route.record model.route
    , revision = Remote.toMaybe model.detail |> Maybe.map (.record >> .revision) |> Maybe.withDefault 0
    }


{-| What the command lifecycle asks of Main, in order.
-}
applyOut : Command.Out -> ( Model, List (Cmd Msg) ) -> ( Model, List (Cmd Msg) )
applyOut out ( model, cmds ) =
    case out of
        Command.Dirty dirty ->
            ( { model | guard = LeaveGuard.setDirty "editor" dirty model.guard }, cmds )

        Command.Notify notice ->
            ( { model | notice = notice }, cmds )

        Command.AuthFailure failure ->
            ( authenticationFailure failure model, cmds )

        Command.Reload ->
            refresh model |> Tuple.mapSecond (\cmd -> cmd :: cmds)

        Command.Go kind record ->
            ( model, Nav.pushUrl model.key (Route.href (Route.forRecord model.route.org kind record)) :: cmds )

        Command.Close ->
            case LeaveGuard.request model.route model.guard of
                LeaveGuard.Proceed _ ->
                    ( { model | command = Command.closeEditor model.command }, Klar.focus "record-actions" NoOp :: cmds )

                LeaveGuard.Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd :: cmds )


{-| The person's choices go to the browser (the port) and, signed in, to the server.
-}
persistPreferences : Model -> ( Model, Cmd Msg )
persistPreferences model =
    let
        encoded =
            Settings.encodePreferences model.settings

        ( sequence, command ) =
            Command.takeSequence model.command
    in
    ( { model | command = command }
    , Cmd.batch
        [ savePreferences (E.encode 0 encoded)
        , case currentActor model of
            Just _ ->
                Api.change (model.nonce ++ "-preferences-" ++ String.fromInt sequence) "PUT" (scoped model "preferences") (Just encoded) (D.field "locale" D.string) (\_ -> NoOp)

            Nothing ->
                Cmd.none
        ]
    )


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    case currentUser model of
        Just user ->
            Ui.navigation (context model user)

        Nothing ->
            []


pageTitle : Model -> User -> String
pageTitle model user =
    Screen.title (Settings.locale model.settings) (screenOf user model.route) model.route (Remote.toMaybe model.detail |> Maybe.map (.record >> .title))


view : Model -> Browser.Document Msg
view model =
    case currentUser model of
        Nothing ->
            { title = Copy.signIn (Settings.locale model.settings) ++ " - " ++ Shell.appName
            , body = [ Klar.stylesheetFor model.settings, SignIn.view model.settings model.session model.signIn |> Html.map SignInMsg ]
            }

        Just user ->
            { title = pageTitle model user ++ " - " ++ Shell.appName
            , body = [ Klar.stylesheetFor model.settings, shellView model user ]
            }


shellView : Model -> User -> Html.Html Msg
shellView model user =
    let
        ctx =
            context model user

        actor =
            user.actor

        organisation =
            Ui.organisationName actor
    in
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        , AppShell.brand (AppShell.brandLink { name = Shell.appName, href = Route.href (Route.work actor.org), logo = Just (Icon.sized Icon.Large Icon.layers) })
        , AppShell.userName (actor.name ++ " · " ++ actor.role)
        , AppShell.userRole organisation
        , AppShell.userMenu (Ui.userMenu ctx UserMenuMsg model.userMenu { switchTo = SwitchDemoUser, users = SignIn.demoUsersOf model.signIn })
        , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
        , AppShell.pageTitle (pageTitle model user)
        , AppShell.banner (Text.caption (Shell.signedInAs ctx.locale organisation actor.name actor.role))
        , AppShell.contentMaxWidth 1600
        , AppShell.actions (Ui.shellActions model.settings { toggleLocale = ToggleLocale, logout = Logout, canLogout = not (LeaveGuard.isDirty model.guard || Command.isBusy model.command) })
        , AppShell.overlays [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ]
        , AppShell.onStrayDrop NoOp
        ]
        [ Layout.stack [ Layout.gap 6 ]
            [ Ui.notice model.settings DismissNotice model.notice
            , screenView model ctx
            ]
        ]


screenView : Model -> Context -> Html.Html Msg
screenView model ctx =
    case screenOf ctx.user model.route of
        ShowNotFound path ->
            Page.NotFound.view ctx model.route.org path

        ShowNoAccess permission ->
            Page.NoAccess.view ctx permission

        ShowSettings ->
            Page.Settings.view ctx { setLocale = SetLocale, setMode = SetMode, setDensity = SetDensity }

        ShowHome ->
            Page.Home.view ctx { refresh = Refresh } model.route model.workspace

        ShowCustomers ->
            Customers.view ctx
                { openCreate = Command.OpenAction >> CommandMsg
                , toMsg = CustomersMsg
                , editor =
                    model.command.editor
                        |> Maybe.map (ActionForm.view model.settings model.command >> Html.map CommandMsg)
                        |> Maybe.withDefault (Html.text "")
                , scope = scoped model
                }
                model.customers

        ShowRecords ->
            Page.Record.view ctx
                { refresh = Refresh
                , chooseFile = ChooseFile
                , command = CommandMsg
                , table = TableMsg
                , noOp = NoOp
                , scope = scoped model
                , canUpload = not (List.member ctx.user.actor.role [ "auditor", "admin" ])
                , uploading = model.uploading
                }
                model.route
                model.command
                model.page
                model.detail
                model.table
