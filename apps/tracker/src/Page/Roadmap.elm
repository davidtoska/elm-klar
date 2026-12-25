module Page.Roadmap exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The roadmap of a project (screen 28): its epics grouped by the quarter they are due, with
progress, the projected finish the server computed and how far that is from the due date. A row
opens to the epic's issues, and the due date is edited in place.

KLAR GAP: Klar has no component that draws bars over quarters on a horizontal time axis (`TimeGrid` ends
at a month, `Timeline` is a list of events, `Chart.bar` has no start), so this is a grouped table, and the
schedule beside it draws the spans in a month.

-}

import Api exposing (Failure, Issue, ProjectDetail)
import Api.Issues
import Api.Roadmap as Roads exposing (Epic, Roadmap)
import Context exposing (Context)
import Copy
import Copy.Roadmap as T
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Page.Roadmap.Tabs as Tabs
import Route exposing (ProjectsTarget(..))
import Ui


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , roadmap : Remote Roadmap
    , table : Table.State Int
    , children : Dict Int (Remote (List Issue))
    , due : Dict Int InlineEdit.State
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotRoadmap (Result Failure Roadmap)
    | TableMsg Table.Msg
    | GotChildren Int (Result Failure (Api.Page Issue))
    | RetryChildren Epic
    | DueMsg Epic InlineEdit.Msg
    | DueSaved Int (Result Failure ())
    | Switch ProjectsTarget
    | Reload


init : Context -> String -> ( Model, Cmd Msg )
init _ key =
    load
        { key = key
        , detail = Remote.NotAsked
        , roadmap = Remote.NotAsked
        , table = Table.init "roadmap-table"
        , children = Dict.empty
        , due = Dict.empty
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail, roadmap = Remote.refresh model.roadmap }
    , Cmd.batch
        [ Api.get ("projects/" ++ model.key) Api.projectDetailDecoder GotDetail
        , Roads.get model.key GotRoadmap
        ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        Switch target ->
            ( model, Cmd.none, Just (Event.GoTo target) )

        GotDetail result ->
            ( { model | detail = settle model.detail result }, Cmd.none, expired result )

        GotRoadmap result ->
            ( { model
                | roadmap = settle model.roadmap result
                , due =
                    case result of
                        Ok roadmap ->
                            List.foldl refreshDue model.due roadmap.items

                        Err _ ->
                            model.due
              }
            , Cmd.none
            , expired result
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                missing =
                    epics model
                        |> List.filter (\e -> List.member e.id (Table.expandedIds Ids.int table) && not (Dict.member e.id model.children) && e.children > 0)
            in
            ( { model | table = table, children = List.foldl (\e -> Dict.insert e.id Remote.Loading) model.children missing }
            , Cmd.batch (Cmd.map TableMsg cmd :: List.map loadChildren missing)
            , Nothing
            )

        RetryChildren e ->
            ( { model | children = Dict.insert e.id Remote.Loading model.children }, loadChildren e, Nothing )

        GotChildren id result ->
            ( { model | children = Dict.insert id (settle Remote.Loading (Result.map .items result)) model.children }, Cmd.none, expired result )

        DueMsg e inner ->
            let
                before =
                    dueState model e

                ( after, cmd ) =
                    InlineEdit.update inner before

                next =
                    { model | due = Dict.insert e.id after model.due }
            in
            case ( InlineEdit.isSaving after && not (InlineEdit.isSaving before), InlineEdit.pending after ) of
                ( True, Just text ) ->
                    ( next
                    , Cmd.batch
                        [ Cmd.map (DueMsg e) cmd
                        , Api.Issues.patch e.id
                            e.version
                            ( "dueDate", E.string text )
                            (String.join "-" [ ctx.keySeed, "due", String.fromInt e.id, String.fromInt e.version, text ])
                            (Result.map (always ()) >> DueSaved e.id)
                        ]
                    , Nothing
                    )

                _ ->
                    ( next, Cmd.map (DueMsg e) cmd, Nothing )

        DueSaved id (Ok ()) ->
            -- The projection, the slip and the quarter follow the date: read them again.
            let
                ( next, cmd ) =
                    load { model | due = Dict.update id (Maybe.map InlineEdit.saved) model.due }
            in
            ( next, cmd, Nothing )

        DueSaved id (Err failure) ->
            let
                ( next, cmd ) =
                    load { model | due = Dict.update id (Maybe.map (InlineEdit.failed (Api.failureProblem failure))) model.due }
            in
            ( next, cmd, expired (Err failure) )


{-| A refreshed due date reaches its field; what a person is typing there stays (InlineEdit's rule).
-}
refreshDue : Epic -> Dict Int InlineEdit.State -> Dict Int InlineEdit.State
refreshDue e =
    Dict.update e.id (Maybe.map (InlineEdit.setValue e.dueDate))


dueState : Model -> Epic -> InlineEdit.State
dueState model e =
    Dict.get e.id model.due |> Maybe.withDefault (InlineEdit.init ("roadmap-due-" ++ String.fromInt e.id) e.dueDate)


loadChildren : Epic -> Cmd Msg
loadChildren e =
    Api.get ("issues?pageSize=" ++ String.fromInt shownChildren ++ "&parent=" ++ e.key) Api.issuePageDecoder (GotChildren e.id)


{-| How many issues an open row lists; the link under them leads to the rest.
-}
shownChildren : Int
shownChildren =
    10


epics : Model -> List Epic
epics model =
    Remote.toMaybe model.roadmap |> Maybe.map .items |> Maybe.withDefault []


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expired : Result Failure a -> Maybe Event
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Nav.view ctx.settings (Nav.rights ctx (Remote.toMaybe model.detail)) model.key (Remote.toMaybe model.detail) (ProjectsRoadmap model.key) <|
        Layout.stack [ Layout.gap 4 ]
            [ Tabs.view ctx.settings Switch model.key (ProjectsRoadmap model.key)
            , Text.muted (T.hint l)
            , if Remote.toMaybe model.roadmap |> Maybe.map .truncated |> Maybe.withDefault False then
                Alert.view [ Alert.tone Theme.Info, Alert.id "roadmap-truncated", Alert.settings ctx.settings ] (T.truncatedEpics l)

              else
                Html.text ""
            , Table.view TableMsg
                [ Table.columns (columns ctx model)
                , Table.remote (Remote.map .items model.roadmap)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\e -> e.key ++ " " ++ e.title)
                , Table.groupBy quarterColumn
                , Table.groupOrder quarterOrder
                , Table.expandedRow (expandedView ctx.settings model)
                , Table.unpaged
                , Table.ariaLabel (T.roadmap l ++ " " ++ model.key)
                , Table.settings ctx.settings
                , Table.onRetry Reload
                , Table.emptyState [ EmptyState.title (T.empty l), EmptyState.description (T.emptyHint l), EmptyState.settings ctx.settings ]
                ]
                model.table
            ]


quarterColumn : Table.ColumnId
quarterColumn =
    Table.columnId "quarter"


{-| Quarters in time order, and the epics without a due date last.
-}
quarterOrder : Epic -> Int
quarterOrder e =
    Date.fromIso e.dueDate |> Maybe.map (\d -> Date.year d * 4 + Date.quarter d) |> Maybe.withDefault 99999


quarterText : Locale -> Epic -> String
quarterText l e =
    Date.fromIso e.dueDate |> Maybe.map (\d -> T.quarterOf l (Date.quarter d) (Date.year d)) |> Maybe.withDefault (T.noDate l)


columns : Context -> Model -> List (Table.Column Epic Msg)
columns ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        editable =
            ctx.can "issue.edit" && not (Remote.toMaybe model.detail |> Maybe.map (.project >> .archived) |> Maybe.withDefault True)
    in
    [ Table.text quarterColumn (T.quarterLabel l) (quarterText l) []
    , Table.link (Table.columnId "title") (T.epic l) { text = \e -> e.key ++ " · " ++ e.title, target = \e -> Link.internal ("/issues/" ++ e.key) } [ Table.minWidth 200, Table.wrap ]
    , Table.status (Table.columnId "risk") (T.risk l) (outlook l) [ Table.width 110 ]
    , Table.custom (Table.columnId "progress") (T.progress l) (progressCell settings) [ Table.width 130, Table.sortNumber share, Table.exportAs (\e -> T.ofPoints l e.donePoints e.points) ]
    , Table.maybeDate (Table.columnId "due") (Copy.dueDate l) (.dueDate >> Date.fromIso) [ Table.width 165, Table.cell (dueCell settings editable model) ]
    , Table.maybeDate (Table.columnId "projected") (T.projected l) (.projected >> Date.fromIso) [ Table.width 150, Table.cell (.projected >> Date.fromIso >> Maybe.map (Format.dateLong l) >> Maybe.withDefault "–" >> Html.text) ]
    , Table.custom (Table.columnId "slip") (T.slip l) (slipCell settings) [ Table.width 130, Table.hint (T.slipHint l), Table.sortMaybeNumber (.slip >> Maybe.map toFloat), Table.exportAs (.slip >> Maybe.map String.fromInt >> Maybe.withDefault "") ]
    , Table.int (Table.columnId "open") (T.openIssues l) Roads.openChildren [ Table.width 120, Table.alignRight ]
    ]


share : Epic -> Float
share e =
    if e.points == 0 then
        0

    else
        toFloat e.donePoints / toFloat e.points


progressCell : Settings -> Epic -> Html msg
progressCell settings e =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 1 ]
        [ Text.caption (T.ofPoints l e.donePoints e.points)
        , Progress.view
            [ Progress.outOf e.donePoints (max 1 e.points)
            , Progress.ariaLabel (T.progress l ++ " " ++ e.key)
            , Progress.size Theme.Small
            , Progress.settings settings
            ]
        ]


dueCell : Settings -> Bool -> Model -> Epic -> Html Msg
dueCell settings editable model e =
    InlineEdit.view (DueMsg e)
        [ InlineEdit.date
        , InlineEdit.ariaLabel (Copy.dueDate (Settings.locale settings) ++ " " ++ e.key)
        , InlineEdit.emptyText (T.noDate (Settings.locale settings))
        , InlineEdit.disabled (not editable)
        , InlineEdit.settings settings
        ]
        (dueState model e)


slipCell : Settings -> Epic -> Html msg
slipCell settings e =
    case e.slip of
        Nothing ->
            Html.text ""

        Just n ->
            Badge.view
                [ Badge.settings settings
                , Badge.tone
                    (if n > 0 then
                        Theme.Danger

                     else
                        Theme.Success
                    )
                ]
                (T.slipDays (Settings.locale settings) n)


outlook : Locale -> Epic -> ( Theme.Tone, String )
outlook l e =
    if e.category == "done" then
        ( Theme.Success, T.done l )

    else if e.risk == "atRisk" then
        ( Theme.Danger, T.atRisk l )

    else if e.risk == "stalled" then
        ( Theme.Warning, T.stalled l )

    else if Roads.openChildren e == 0 then
        ( Theme.Neutral, T.nothingOpen l )

    else
        ( Theme.Info, T.onTrack l )


expandedView : Settings -> Model -> Epic -> Html Msg
expandedView settings model e =
    let
        l =
            Settings.locale settings
    in
    if e.children == 0 then
        Text.muted (T.noChildren l)

    else
        Layout.stack [ Layout.gap 2 ]
            (RemoteView.view
                [ RemoteView.id ("roadmap-children-" ++ String.fromInt e.id), RemoteView.onRetry (RetryChildren e), RemoteView.settings settings ]
                (Dict.get e.id model.children |> Maybe.withDefault Remote.Loading)
                (\issues ->
                    [ ListItem.list [ ListItem.ariaLabel (T.childrenOf l e.key) ] (List.map (childRow l) issues)
                    , Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                        [ Link.view [ Link.id ("roadmap-all-" ++ String.fromInt e.id), Link.settings settings ] (Link.internal ("/issues/" ++ e.key)) (T.allChildren l e.children)
                        , if e.notEstimated > 0 then
                            Text.caption (T.notEstimated l e.notEstimated)

                          else
                            Html.text ""
                        ]
                    ]
                )
            )


childRow : Locale -> Issue -> Html Msg
childRow l issue =
    ListItem.view
        [ ListItem.href ("/issues/" ++ issue.key)
        , ListItem.secondary (Ui.assigneeText l issue.assigneeName)
        , ListItem.trailing [ Ui.statusBadge issue ]
        ]
        (issue.key ++ " · " ++ issue.title)
