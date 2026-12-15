module Main exposing (main)

import Api exposing (Actor, Failure)
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Browser
import Browser.Navigation as Nav
import Command
import Copy
import Dict
import File exposing (File)
import File.Select
import Html
import Json.Decode as D
import Klar
import Klar.AppShell as AppShell
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.LeaveGuard as LeaveGuard
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Home
import Page.List
import Page.Record
import Page.SignIn as SignIn
import Preferences
import Route exposing (Route)
import Task
import Time
import Ui
import Url exposing (Url)


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , actor : Remote Actor
    , previousActor : Maybe Actor
    , signIn : SignIn.Model
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , command : Command.State
    , generation : Int
    , notice : Maybe ( Theme.Tone, String )
    , uploading : Bool
    }


type Msg
    = ShellMsg AppShell.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Failure Actor)
    | WorkspaceReply Int (Result Failure Workspace)
    | PageReply Int (Result Failure Page)
    | DetailReply Int (Result Failure Detail)
    | SignInMsg SignIn.Msg
    | Logout
    | LoggedOut (Result Failure Bool)
    | TableMsg Table.Msg
    | CommandMsg Command.Msg
    | Refresh
    | Tick Time.Posix
    | GotZone Time.Zone
    | ToggleLocale
    | ToggleDensity
    | DismissNotice
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Failure Outcome)
    | SettingsReply String String (Result Failure Preferences.Saved)
    | NoOp


main : Program String Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Time.every 5000 Tick
        , onUrlRequest = LinkClicked
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }


init : String -> Url -> Nav.Key -> ( Model, Cmd Msg )
init nonce url key =
    let
        ( signIn, signInCmd ) =
            SignIn.init
    in
    ( { key = key
      , nonce = nonce
      , route = Route.parse url
      , shell = AppShell.init { id = "harbor", key = key, url = url }
      , guard = LeaveGuard.initAt "leave-harbor" key Route.parse url
      , settings = Settings.default |> Settings.withTheme Theme.ocean
      , actor = Remote.Loading
      , previousActor = Nothing
      , signIn = signIn
      , workspace = Remote.NotAsked
      , page = Remote.NotAsked
      , detail = Remote.NotAsked
      , table = Table.init "records"
      , command = Command.init
      , generation = 0
      , notice = Nothing
      , uploading = False
      }
    , Cmd.batch [ Api.get "session" Api.actorDecoder (SessionReply 0), Cmd.map SignInMsg signInCmd, Task.perform GotZone Time.here ]
    )


t : Model -> String -> String
t model =
    Copy.text (Settings.locale model.settings)


currentActor : Model -> Maybe Actor
currentActor model =
    Remote.toMaybe model.actor


scoped : Model -> String -> String
scoped model =
    Api.scoped (currentActor model)


get : Model -> String -> D.Decoder a -> (Result Failure a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


refresh : Model -> ( Model, Cmd Msg )
refresh model =
    case currentActor model of
        Nothing ->
            ( model, Cmd.none )

        Just actor ->
            if model.route.org /= actor.org then
                ( model, Nav.replaceUrl model.key (Route.href (Route actor.org "work" "")) )

            else
                let
                    generation =
                        model.generation + 1

                    base =
                        { model | generation = generation, workspace = Remote.refresh model.workspace }

                    workspaceCmd =
                        get model "workspace" Api.Records.workspaceDecoder (WorkspaceReply generation)
                in
                if isHome model.route then
                    ( base, workspaceCmd )

                else if model.route.record == "" then
                    ( { base | page = Remote.refresh model.page }, Cmd.batch [ workspaceCmd, get model (Page.List.path model.route.kind model.table) Api.Records.pageDecoder (PageReply generation) ] )

                else
                    ( { base | detail = Remote.refresh model.detail }, Cmd.batch [ workspaceCmd, get model (model.route.kind ++ "/" ++ model.route.record) Api.Records.detailDecoder (DetailReply generation) ] )


isHome : Route -> Bool
isHome route =
    List.member route.kind [ "work", "reports" ]


authenticationFailure : Failure -> Model -> Model
authenticationFailure failure model =
    if failure.status == 401 || failure.status == 403 then
        { model
            | actor = Remote.Failed (Api.failureProblem failure)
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
                                            , command = Command.closeEditor next.command
                                            , page = Remote.NotAsked
                                            , detail = Remote.NotAsked
                                            , table =
                                                if route.kind == model.route.kind then
                                                    model.table

                                                else
                                                    Table.init "records"
                                            , shell = AppShell.setPage (navigation next) route.kind shell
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
                        ( { model | actor = Remote.Failed (Api.failureProblem failure), signIn = SignIn.clearPassword model.signIn }, Cmd.none )

                    Ok actor ->
                        signedIn actor model

        SignInMsg inner ->
            case SignIn.update inner model.signIn of
                ( signIn, _, Just credentials ) ->
                    if Remote.isLoading model.actor then
                        ( model, Cmd.none )

                    else
                        ( { model | actor = Remote.Loading, generation = model.generation + 1, signIn = SignIn.hidePassword signIn }, SignIn.request credentials (SessionReply (model.generation + 1)) )

                ( signIn, cmd, Nothing ) ->
                    ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )

        Logout ->
            ( model, Api.request "DELETE" "session" Nothing (D.field "signedOut" D.bool) LoggedOut )

        LoggedOut result ->
            case result of
                Err failure ->
                    ( { model | notice = Just ( Theme.Danger, failure.message ) }, Cmd.none )

                Ok _ ->
                    ( { model | actor = Remote.NotAsked, previousActor = currentActor model, workspace = Remote.NotAsked, page = Remote.NotAsked, detail = Remote.NotAsked, command = Command.discard model.command, notice = Nothing, generation = model.generation + 1 }, Cmd.none )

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
                    (if model.route.record == "" then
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

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        ToggleLocale ->
            persistPreferences { model | settings = Preferences.toggleLocale model.settings }

        ToggleDensity ->
            persistPreferences { model | settings = Preferences.toggleDensity model.settings }

        SettingsReply org actor result ->
            case ( currentActor model |> Maybe.map (\a -> a.org == org && a.id == actor) |> Maybe.withDefault False, result ) of
                ( True, Ok saved ) ->
                    ( { model | settings = Preferences.apply saved model.settings }, Cmd.none )

                _ ->
                    ( model, Cmd.none )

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
                        ( { model | uploading = False, notice = Just ( Theme.Info, outcome.message ) }, Nav.pushUrl model.key (Route.href (Route model.route.org outcome.kind outcome.record)) )

                    Err failure ->
                        ( authenticationFailure failure { model | uploading = False, notice = Just ( Theme.Warning, failure.message ) }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| A session answer: the same person keeps the open editor and the pending command.
-}
signedIn : Actor -> Model -> ( Model, Cmd Msg )
signedIn actor model =
    let
        same =
            model.previousActor |> Maybe.map (\previous -> previous == actor) |> Maybe.withDefault False

        route =
            if model.route.org == actor.org then
                model.route

            else
                Route actor.org "work" ""

        next =
            { model
                | actor = Remote.Loaded actor
                , previousActor = Just actor
                , route = route
                , command = Command.keepFor same model.command
                , guard = LeaveGuard.setDirty "editor" (same && Command.isDirty model.command) model.guard
            }

        ( loaded, cmd ) =
            refresh next
    in
    ( loaded, Cmd.batch [ cmd, get next "preferences" Preferences.decoder (SettingsReply actor.org actor.id), Nav.replaceUrl model.key (Route.href route) ] )


commandEnv : Model -> Command.Env
commandEnv model =
    { nonce = model.nonce
    , scope = scoped model
    , locale = Settings.locale model.settings
    , kind = model.route.kind
    , record = model.route.record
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
            ( model, Nav.pushUrl model.key (Route.href (Route model.route.org kind record)) :: cmds )

        Command.Close ->
            case LeaveGuard.request model.route model.guard of
                LeaveGuard.Proceed _ ->
                    ( { model | command = Command.closeEditor model.command }, Klar.focus "record-actions" NoOp :: cmds )

                LeaveGuard.Hold guard cmd ->
                    ( { model | guard = guard }, Cmd.map GuardMsg cmd :: cmds )


persistPreferences : Model -> ( Model, Cmd Msg )
persistPreferences model =
    ( model, Api.request "PUT" (scoped model "preferences") (Just (Preferences.encode model.settings)) (D.field "locale" D.string) (\_ -> NoOp) )


navigation : Model -> List (SideNav.Entry String Msg)
navigation model =
    let
        actor =
            currentActor model
    in
    Ui.navigation (Settings.locale model.settings)
        (actor |> Maybe.map .org |> Maybe.withDefault model.route.org)
        (actor |> Maybe.map .role |> Maybe.withDefault "")


view : Model -> Browser.Document Msg
view model =
    { title = (Remote.toMaybe model.detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (Copy.label model.route.kind)) ++ " · Harbor"
    , body =
        [ Klar.stylesheetFor model.settings
        , case currentActor model of
            Nothing ->
                SignIn.view model.settings model.actor model.signIn |> Html.map SignInMsg

            Just actor ->
                AppShell.view
                    [ AppShell.state ShellMsg model.shell
                    , AppShell.settings model.settings
                    , AppShell.brand (AppShell.brandLink { name = "Harbor", href = Route.href (Route actor.org "work" ""), logo = Just (Icon.sized Icon.Large Icon.layers) })
                    , AppShell.userName (actor.name ++ " · " ++ actor.role)
                    , AppShell.userRole (Ui.organisationName actor)
                    , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (navigation model), SideNav.settings model.settings ] model.shell)
                    , AppShell.pageTitle (t model (Copy.label model.route.kind))
                    , AppShell.banner (Text.caption (Ui.organisationName actor ++ " · " ++ actor.name ++ " · " ++ actor.role ++ " · " ++ t model "Synthetic data · local demo"))
                    , AppShell.contentMaxWidth 1600
                    , AppShell.actions (Ui.shellActions model.settings { toggleLocale = ToggleLocale, toggleDensity = ToggleDensity, logout = Logout, canLogout = not (LeaveGuard.isDirty model.guard || Command.isBusy model.command) })
                    , AppShell.overlays [ LeaveGuard.view GuardMsg [ LeaveGuard.settings model.settings ] model.guard ]
                    , AppShell.onStrayDrop NoOp
                    ]
                    [ Layout.stack [ Layout.gap 6 ]
                        [ Ui.notice DismissNotice model.notice
                        , if isHome model.route then
                            Page.Home.view model.settings { refresh = Refresh } model.route.kind actor model.workspace

                          else
                            Page.Record.view model.settings
                                { refresh = Refresh
                                , chooseFile = ChooseFile
                                , command = CommandMsg
                                , table = TableMsg
                                , noOp = NoOp
                                , scope = scoped model
                                , canUpload = not (List.member actor.role [ "auditor", "admin" ])
                                , uploading = model.uploading
                                }
                                model.route
                                model.command
                                model.page
                                model.detail
                                model.table
                        ]
                    ]
        ]
    }
