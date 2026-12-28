module Types exposing
    ( Mark
    , Model
    , Msg(..)
    , SessionState(..)
    , context
    , draftFor
    , draftTaken
    , isOfPage
    , isOfSession
    , languageOf
    , localeOf
    , recentAfter
    , sessionOf
    , shortcutsOf
    )

{-| The model and the messages of `Main`, with the small readers of them that both `Main` and
`AppView` use. Nothing here updates anything.
-}

import Api exposing (Session)
import Api.Views
import Browser
import Browser.Navigation as Nav
import Context exposing (Context)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.ConfirmDialog as ConfirmDialog
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.ShortcutHelp as ShortcutHelp
import Klar.Toast as Toast
import Live
import Navigation exposing (Entry)
import Page.Account as Account
import Page.Admin as Admin
import Page.Backlog as Backlog
import Page.Board as Board
import Page.Home as Home
import Page.Issue as Issue
import Page.IssueForm as IssueForm
import Page.Issues as Issues
import Page.Issues.Types as IssuesT
import Page.Logs as Logs
import Page.Projects as Projects
import Page.QuickCreate as QuickCreate
import Page.ReportVelocity as ReportVelocity
import Page.Search as Search
import Page.Settings as PageSettings
import Page.SignIn as SignIn
import Page.Sprints.Types as SprintsT
import Page.Views as Views
import Page.Workspace as Workspace
import Pages exposing (Pages)
import Palette
import Route exposing (Route(..))
import Shortcuts exposing (Target)
import Time


type SessionState
    = Checking
    | SignedOut
    | SignedIn Session


{-| `keys` are for the writes of the frame itself (the way out, the preferences, the current project); a page
has its own. `person` counts the people who have used this page, `signIns` the sessions and `sequence` the pages
opened: every command carries them (see `Main.update`). `owner` is the last one signed in, whose draft and dialogs wait for them,
and `leaving` says that a sign-out is on its way. `browser` is the language and the look of somebody who has
chosen none.
-}
type alias Model =
    { key : Nav.Key
    , seed : String
    , keys : KlarApi.Keys
    , person : Int
    , signIns : Int
    , owner : Maybe Int
    , leaving : Bool
    , route : Route
    , query : String
    , shell : AppShell.State Entry
    , settings : Settings
    , browser : Settings
    , session : SessionState
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , sequence : Int
    , pages : Pages
    , listKeys : List String
    , listReturn : String
    , notice : Maybe String
    , refusals : Toast.State Msg
    , guard : LeaveGuard.Guard () Route
    , draft : Maybe { owner : Int, address : String, typed : E.Value }
    , quick : QuickCreate.Model
    , shortcuts : Shortcut.State
    , palette : Palette.Model
    , help : ShortcutHelp.State
    , recent : List String
    , views : List Api.Views.Record
    , live : Live.Model
    , refreshAsk : ConfirmDialog.State
    }


type alias Mark =
    { person : Int, signIns : Int, sequence : Int }


type Msg
    = From Mark Msg
    | ShellMsg AppShell.Msg
    | SessionReply (Result Remote.Problem Session)
    | SignInMsg SignIn.Msg
    | SignOut
    | LinkClicked Browser.UrlRequest
    | GuardMsg LeaveGuard.Msg
    | SignedOutReply (KlarApi.Reply ())
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser String
    | SwitchedUser (Result Remote.Problem Session)
    | IssuesMsg IssuesT.Msg
    | MyMsg IssuesT.Msg
    | ViewsMsg Views.Msg
    | ViewsLoaded (Result Remote.Problem (List Api.Views.Record))
    | IssueMsg Issue.Msg
    | IssueFormMsg IssueForm.Msg
    | QuickMsg QuickCreate.Msg
    | ShortcutMsg Shortcut.Msg
    | OpenQuick
    | OpenPalette
    | OpenHelp
    | PaletteMsg Palette.Msg
    | HelpMsg ShortcutHelp.Msg
    | GoTarget Target
    | FocusSearch
    | UndoNewest
    | SearchMsg Search.Msg
    | ProjectStored (Maybe String) (KlarApi.Reply ())
    | NoOp
    | ProjectsMsg Projects.Msg
    | SprintsMsg SprintsT.Msg
    | BoardMsg Board.Msg
    | BacklogMsg Backlog.Msg
    | DashboardMsg Home.Msg
    | VelocityMsg ReportVelocity.Msg
    | WorkspaceMsg Workspace.Msg
    | LogsMsg Logs.Msg
    | AdminMsg Admin.Msg
    | SettingsMsg PageSettings.Msg
    | AccountMsg Account.Msg
    | LiveMsg Live.Msg
    | RefreshPage
    | RefreshAskMsg ConfirmDialog.Msg
    | RefreshAnyway
    | PreferencesSaved (KlarApi.Reply ())
    | DismissNotice
    | RefusalMsg Toast.Msg
    | Tick Time.Posix


{-| Whether a message is of a page, which begins anew each time it is opened (`Driver.enterRoute`).
-}
isOfPage : Msg -> Bool
isOfPage msg =
    case msg of
        IssuesMsg _ ->
            True

        MyMsg _ ->
            True

        ViewsMsg _ ->
            True

        IssueMsg _ ->
            True

        IssueFormMsg _ ->
            True

        SearchMsg _ ->
            True

        ProjectsMsg _ ->
            True

        SprintsMsg _ ->
            True

        BoardMsg _ ->
            True

        BacklogMsg _ ->
            True

        DashboardMsg _ ->
            True

        VelocityMsg _ ->
            True

        WorkspaceMsg _ ->
            True

        LogsMsg _ ->
            True

        AdminMsg _ ->
            True

        AccountMsg _ ->
            True

        _ ->
            False


{-| Whether a message is about what the person who is signed in sees, and not about the frame, which is
the same for everybody. The keys of the frame are settled whoever asked.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        From _ inner ->
            isOfSession inner

        ShellMsg _ ->
            False

        SessionReply _ ->
            False

        SignInMsg _ ->
            False

        LinkClicked _ ->
            False

        GuardMsg _ ->
            False

        SignedOutReply _ ->
            False

        UserMenuMsg _ ->
            False

        SwitchedUser _ ->
            False

        ShortcutMsg _ ->
            False

        HelpMsg _ ->
            False

        ProjectStored _ _ ->
            False

        PreferencesSaved _ ->
            False

        RefreshAskMsg _ ->
            False

        RefusalMsg _ ->
            False

        NoOp ->
            False

        Tick _ ->
            False

        _ ->
            True


localeOf : Model -> Locale
localeOf model =
    Settings.locale model.settings


languageOf : Settings -> String
languageOf settings =
    Locale.toCode (Settings.locale settings)


sessionOf : Model -> Maybe Session
sessionOf model =
    case model.session of
        SignedIn session ->
            Just session

        _ ->
            Nothing


{-| The keys of a page instance start with the key seed, so no two pages share a key.
-}
context : Model -> Context
context model =
    let
        made =
            Context.make model.settings (sessionOf model) (model.seed ++ "-p" ++ String.fromInt model.sequence ++ "-") model.query
    in
    { made | listKeys = model.listKeys, listReturn = model.listReturn }


{-| The one list of the keys of the frame (`Shortcuts.all`); the issue page adds its own.
-}
shortcutsOf : Model -> List (Shortcut.Shortcut Msg)
shortcutsOf model =
    let
        ctx =
            context model

        bulkKeys toMsg =
            if ctx.can "issue.bulk" then
                List.map (Shortcut.map toMsg) (Issues.pageKeys (localeOf model))

            else
                []
    in
    Shortcuts.all ctx.can
        (localeOf model)
        { palette = OpenPalette, help = OpenHelp, create = OpenQuick, search = FocusSearch, undo = UndoNewest, go = GoTarget }
        ++ (case ( model.route, model.pages.workspace ) of
                ( WorkspaceRoute _, Just page ) ->
                    List.map (Shortcut.map WorkspaceMsg) (Workspace.shortcuts (localeOf model) page)

                ( IssueRoute _, _ ) ->
                    model.pages.issue |> Maybe.map (Issue.pageKeys ctx >> List.map (Shortcut.map IssueMsg)) |> Maybe.withDefault []

                ( BacklogRoute, _ ) ->
                    bulkKeys IssuesMsg

                ( MyRoute _, _ ) ->
                    bulkKeys MyMsg

                _ ->
                    []
           )


{-| What was typed when the session ended, for the same person on the same address: nobody else sees it.
-}
draftFor : Model -> Maybe E.Value
draftFor model =
    case model.draft of
        Just { owner, address, typed } ->
            if address == Route.href model.route && Maybe.map (.user >> .id) (sessionOf model) == Just owner then
                Just typed

            else
                Nothing

        Nothing ->
            Nothing


draftTaken : Model -> Model
draftTaken model =
    case draftFor model of
        Just _ ->
            { model | draft = Nothing }

        Nothing ->
            model


{-| The last issues opened, newest first.
-}
recentAfter : Model -> Route -> List String
recentAfter model route =
    case route of
        IssueRoute key ->
            key :: List.filter (\k -> k /= key) model.recent |> List.take 5

        _ ->
            model.recent
