module Page.Issues.Types exposing
    ( Kind(..)
    , Model
    , Msg(..)
    , Undo(..)
    , fieldsFor
    , hiddenFields
    , listId
    , listParams
    , openingOf
    , pageShortcuts
    , presetOf
    , refreshMsg
    , scopeOf
    , succeeded
    , toastWith
    , today
    , undoMsg
    )

{-| The model, the messages and the pure helpers of the issue list (All issues and the tabs of My
issues), shared by `Page.Issues` (state) and the screens that read it.
-}

import Api exposing (Issue, Page, Project, ProjectDetail, Sprint, User)
import Api.Bulk as Bulk
import Api.Issues exposing (Summary)
import Api.Releases exposing (Release)
import Api.Views as Views
import Context exposing (Context)
import Copy
import Copy.Bulk as TextB
import Dict exposing (Dict)
import Klar.Api as KlarApi
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.BulkEdit as BulkEdit
import Page.IssueFields as Fields
import Route exposing (MyTab(..))


{-| All issues, or one tab of My issues: the same list with a fixed part of the filter that
stays out of the address and the person's views of their own scope.
-}
type Kind
    = AllIssues
    | MineIssues MyTab


type alias Model =
    { kind : Kind
    , viewRecords : List Views.Record
    , views : Remote (List Views.Record)
    , list : ServerList.State Int Issue
    , projects : Remote (List Project)
    , users : List User
    , details : Dict String ProjectDetail
    , sprints : Dict String (List Sprint)
    , releases : Dict String (List Release)
    , asked : List String
    , summary : Remote Summary
    , summaryGeneration : Int
    , bulk : BulkEdit.Model
    , toasts : Toast.State Msg
    , undo : Maybe Undo
    , keys : KlarApi.Keys
    }


{-| The newest change a toast offers to take back: a bulk operation, or one deleted issue.
-}
type Undo
    = UndoBulk Int
    | UndoDelete Int String


type Msg
    = ListMsg (ServerList.Msg Issue)
    | Refresh
    | Got ServerList.Request (Result Remote.Problem (Page Issue))
    | SummaryReply Int (Result Remote.Problem Summary)
    | ProjectsReply (Result Remote.Problem (List Project))
    | UsersReply (Result Remote.Problem (List User))
    | DetailReply String (Result Remote.Problem ProjectDetail)
    | SprintsReply String (Result Remote.Problem (Page Sprint))
    | ReleasesReply String (Result Remote.Problem (List Release))
    | AddressChanged String
    | OpenBulk String
    | BulkMsg BulkEdit.Msg
    | ToastMsg Toast.Msg
    | UndoNow
    | UndoneBulk (KlarApi.Reply Bulk.Undone)
    | DeleteIssue Issue
    | Deleted Issue (KlarApi.Reply ())
    | Restored (KlarApi.Reply Api.IssueDetail)
    | OpenIssue Issue
    | AssignMe Issue
    | Assigned (KlarApi.Reply Api.IssueDetail)
    | ClearParent
    | ViewsReply (Result Remote.Problem (List Views.Record))
    | ViewSaved (KlarApi.Reply Views.Record)
    | ViewRemoved (KlarApi.Reply ())
    | ReloadViews
    | NoFocus


listId : Kind -> String
listId kind =
    case kind of
        AllIssues ->
            "issues"

        MineIssues tab ->
            "my-" ++ Route.myCode tab


scopeOf : Kind -> Views.Scope
scopeOf kind =
    case kind of
        AllIssues ->
            Views.Issues

        MineIssues _ ->
            Views.Mine


{-| The part of the filter a tab of My issues fixes.
-}
presetOf : Kind -> List ( String, String )
presetOf kind =
    case kind of
        AllIssues ->
            []

        MineIssues MyAssigned ->
            [ ( "assignee", "me" ) ]

        MineIssues MyReported ->
            [ ( "reporter", "me" ) ]

        MineIssues MyWatching ->
            [ ( "watching", "1" ) ]


today : Context -> Date
today ctx =
    Date.fromIso ctx.today
        |> Maybe.withDefault (Settings.today ctx.settings |> Maybe.withDefault (Date.fromParts 2026 12 15 |> Maybe.withDefault (Date.fromEpochDay 0)))



-- FIELDS


fieldsFor : Context -> Model -> List (Rule.Field Issue)
fieldsFor ctx model =
    Fields.fieldsFor ctx
        { projects = Remote.toMaybe model.projects |> Maybe.withDefault []
        , users = model.users
        , details = model.details
        , sprints = model.sprints
        , releases = model.releases
        , hidden = hiddenFields model.kind
        , rule = ServerList.rule model.list
        }


{-| The field a tab already fixes needs no chip.
-}
hiddenFields : Kind -> List String
hiddenFields kind =
    case kind of
        MineIssues MyAssigned ->
            [ "assignee" ]

        _ ->
            []


toastWith : Context -> String -> String -> Maybe String -> List (Toast.Attribute Msg)
toastWith ctx key text undoLabel =
    [ Toast.tone Theme.Success, Toast.message text, Toast.key key, Toast.duration 10000, Toast.settings ctx.settings ]
        ++ (case undoLabel of
                Just label ->
                    [ Toast.action label UndoNow ]

                Nothing ->
                    []
           )


{-| The parameters of the list as the server reads them: the filter bar, the tab and the search.
-}
listParams : Context -> Model -> List ( String, String )
listParams ctx model =
    Api.Issues.ruleParams (today ctx) (fieldsFor ctx model) (ServerList.rule model.list)
        ++ presetOf model.kind
        ++ ServerList.params model.list
        ++ (case (ServerList.query model.list).search of
                "" ->
                    []

                text ->
                    [ ( "q", text ) ]
           )


{-| What the bulk dialog opens on for the selection: the ids ticked, or all the rows the filters match.
-}
openingOf : Context -> Model -> String -> ServerList.Target Int -> Maybe BulkEdit.Opening
openingOf ctx model field target =
    case target of
        ServerList.Picked [] ->
            Nothing

        ServerList.Picked ids ->
            let
                rows =
                    ServerList.rows model.list |> Remote.toMaybe |> Maybe.withDefault [] |> List.filter (\r -> List.member r.id ids)

                projects =
                    List.foldl
                        (\r seen ->
                            if List.member ( r.projectId, r.projectKey ) seen then
                                seen

                            else
                                ( r.projectId, r.projectKey ) :: seen
                        )
                        []
                        rows
            in
            Just
                { target = Bulk.Ids ids
                , count = List.length ids
                , allMatching = False
                , single =
                    case projects of
                        [ one ] ->
                            if List.length rows == List.length ids then
                                Just one

                            else
                                Nothing

                        _ ->
                            Nothing
                , field = field
                }

        ServerList.Matching { except } ->
            Just
                { target = Bulk.Matching (listParams ctx model) except
                , count = max 0 (Maybe.withDefault 0 (ServerList.total model.list) - List.length except)
                , allMatching = True
                , single =
                    Fields.singleProject (fieldsFor ctx model) (ServerList.rule model.list)
                        |> Maybe.andThen (\key -> Remote.toMaybe model.projects |> Maybe.andThen (List.filter (\p -> p.key == key) >> List.head) |> Maybe.map (\p -> ( p.id, p.key )))
                , field = field
                }


{-| The keys of a selection: s, a, p and l (labels) open the bulk dialog on that field.
-}
pageShortcuts : Locale -> List (Shortcut.Shortcut Msg)
pageShortcuts l =
    [ Shortcut.shortcut (Shortcut.char 's') (Copy.editSelected l) (TextB.keyHelp l (Copy.status l)) (OpenBulk "status")
    , Shortcut.shortcut (Shortcut.char 'a') (Copy.editSelected l) (TextB.keyHelp l (Copy.assignee l)) (OpenBulk "assignee")
    , Shortcut.shortcut (Shortcut.char 'p') (Copy.editSelected l) (TextB.keyHelp l (Copy.priority l)) (OpenBulk "priority")
    , Shortcut.shortcut (Shortcut.char 'l') (Copy.editSelected l) (TextB.keyHelp l (Copy.labelsLabel l)) (OpenBulk "labels")
    ]


{-| The live poll names a change: ask for the list again, keeping the old rows on screen.
-}
refreshMsg : Msg
refreshMsg =
    Refresh


{-| Ctrl+Z: the newest change a toast still offers to undo.
-}
undoMsg : Msg
undoMsg =
    UndoNow


{-| A change of the person's own that went through.
-}
succeeded : Msg -> Bool
succeeded msg =
    let
        went reply =
            case KlarApi.result reply of
                Ok _ ->
                    True

                Err _ ->
                    False
    in
    case msg of
        Assigned reply ->
            went reply

        Deleted _ reply ->
            went reply

        Restored reply ->
            went reply

        UndoneBulk reply ->
            went reply

        ViewSaved reply ->
            went reply

        _ ->
            False
