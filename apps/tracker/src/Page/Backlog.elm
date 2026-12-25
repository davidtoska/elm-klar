module Page.Backlog exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , update
    , view
    )

{-| The backlog of the current project (screen 12): the triaged open issues in rank order in one
client table with groups, footers, search, export and rows that scroll.
-}

import Api exposing (Failure, Issue)
import Api.Backlog as Backlog
import Array
import Context exposing (Context)
import Copy
import Copy.Backlog as T
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type Event
    = Expired


type alias Model =
    { rows : Remote (Table.Rows Issue)
    , summary : Maybe Backlog.Answer
    , table : Table.State Int
    , group : String
    , generation : Int
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | BacklogReply Int (Result Failure Backlog.Answer)
    | TableMsg Table.Msg
    | GroupBy String
    | Reload


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { rows = Remote.Loading
      , summary = Nothing
      , table = Table.init "backlog-table"
      , group = "none"
      , generation = 0
      }
    , case ctx.currentProject of
        Just _ ->
            Api.get "projects" Api.projectsDecoder ProjectsReply

        Nothing ->
            Cmd.none
    )


columns : Settings -> List (Table.Column Issue Msg)
columns settings =
    let
        l =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
    , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 260, Table.wrap ]
    , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( Ui.categoryTone i.statusCategory, i.statusName )) [ Table.width 140 ]
    , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( Ui.priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 120 ]
    , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> Ui.assigneeText l i.assigneeName) [ Table.width 160 ]
    , Table.maybeInt (Table.columnId "estimate") (Copy.estimate l) Api.pointsOf [ Table.width 100, Table.alignRight, Table.footerSum ]
    ]


priorityOrder : Issue -> Int
priorityOrder issue =
    case issue.priority of
        "urgent" ->
            0

        "high" ->
            1

        "medium" ->
            2

        _ ->
            3


statusOrder : Issue -> Int
statusOrder issue =
    case issue.statusCategory of
        "doing" ->
            0

        _ ->
            1


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        ProjectsReply result ->
            case result of
                Ok projects ->
                    let
                        found =
                            ctx.currentProject
                                |> Maybe.andThen (\key -> List.filter (\p -> p.key == key) projects |> List.head)

                        generation =
                            model.generation + 1
                    in
                    case found of
                        Just project ->
                            ( { model | generation = generation }
                            , Api.get ("projects/" ++ String.fromInt project.id ++ "/backlog") Backlog.answerDecoder (BacklogReply generation)
                            , Nothing
                            )

                        Nothing ->
                            ( { model | rows = Remote.Loaded (Table.prepareRows (Settings.locale ctx.settings) (columns ctx.settings) Array.empty) }, Cmd.none, Nothing )

                Err failure ->
                    ( { model | rows = Remote.settle model.rows (Err (Api.failureProblem failure)) }, Cmd.none, expiredOf result )

        BacklogReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        let
                            issues =
                                List.map .issue answer.items
                        in
                        ( { model
                            | rows = Remote.Loaded (Table.prepareRows (Settings.locale ctx.settings) (columns ctx.settings) (Array.fromList issues))
                            , summary = Just answer
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err failure ->
                        ( { model | rows = Remote.settle model.rows (Err (Api.failureProblem failure)) }, Cmd.none, expiredOf result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        GroupBy group ->
            ( { model | group = group }, Cmd.none, Nothing )

        Reload ->
            ( { model | rows = Remote.refresh model.rows }, Api.get "projects" Api.projectsDecoder ProjectsReply, Nothing )


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        header =
            PageHeader.view [ PageHeader.title (T.backlogTitle l ++ Maybe.withDefault "" (Maybe.map (\k -> " " ++ k) ctx.currentProject)), PageHeader.subtitle (T.backlogHint l) ]
    in
    case ctx.currentProject of
        Nothing ->
            Layout.stack [ Layout.gap 4 ]
                [ header
                , EmptyState.view [ EmptyState.title (T.chooseProject l), EmptyState.description (T.noProjectBody l), EmptyState.settings settings ]
                ]

        Just _ ->
            Layout.stack [ Layout.gap 4 ]
                [ header
                , SegmentedControl.view
                    [ SegmentedControl.id "backlog-group"
                    , SegmentedControl.label (T.groupByLabel l)
                    , SegmentedControl.options
                        [ SegmentedControl.option "none" (T.groupNone l)
                        , SegmentedControl.option "status" (Copy.status l)
                        , SegmentedControl.option "priority" (Copy.priority l)
                        , SegmentedControl.option "assignee" (Copy.assignee l)
                        ]
                    , SegmentedControl.selected model.group
                    , SegmentedControl.onChange GroupBy
                    , SegmentedControl.settings settings
                    ]
                , case model.summary of
                    Just answer ->
                        Layout.stack [ Layout.gap 2 ]
                            [ Html.div [ Html.Attributes.id "backlog-summary" ] [ Text.text (T.total l answer.total answer.points) ]
                            , if answer.truncated then
                                Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (T.truncatedNote l (List.length answer.items))

                              else
                                Html.text ""
                            ]

                    Nothing ->
                        Html.text ""
                , Table.view TableMsg
                    ([ Table.columns (columns settings)
                     , Table.remotePrepared model.rows
                     , Table.rowId Ids.int .id
                     , Table.rowLabel .key
                     , Table.ariaLabel (T.tableLabel l)
                     , Table.settings settings
                     , Table.searchable
                     , Table.virtual
                     , Table.maxHeight 560
                     , Table.exportCsv "backlog"
                     , Table.onRetry Reload
                     , Table.onRefresh Reload
                     , Table.rowActions (\i -> [ Menu.link (T.openIssue l) (Link.internal ("/issues/" ++ i.key)) ])
                     , Table.emptyState [ EmptyState.title (T.noBacklog l), EmptyState.settings settings ]
                     ]
                        ++ groupAttributes model.group
                    )
                    model.table
                ]


groupAttributes : String -> List (Table.Attribute Int Issue Msg)
groupAttributes group =
    case group of
        "status" ->
            [ Table.groupBy (Table.columnId "status"), Table.groupOrder statusOrder ]

        "priority" ->
            [ Table.groupBy (Table.columnId "priority"), Table.groupOrder priorityOrder ]

        "assignee" ->
            [ Table.groupBy (Table.columnId "assignee") ]

        _ ->
            []
