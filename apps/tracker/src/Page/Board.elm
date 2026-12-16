module Page.Board exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , update
    , view
    )

{-| The board: Klar.Kanban by workflow status for one project, filtered by sprint. A move is
written to the server at once (PUT /issues/{id} with the version the card had, under an
Idempotency-Key) and taken back, with the reason shown on the card, when the server refuses.
-}

import Api exposing (Failure, Issue)
import Copy
import Copy.Sprint as Copy
import CopyReports as Text
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as KText
import Klar.Theme as Theme
import Reports exposing (Board)


type Event
    = Expired
    | Open String


type alias Meta =
    { key : String, name : String, total : Int, shown : Int }


type alias Loaded =
    { metas : List Meta
    , columns : List (Kanban.Column String Issue)
    }


type alias Model =
    { projects : Remote (List Api.Project)
    , preferred : Maybe String
    , projectFilter : Select.State Int
    , sprintFilter : Select.State String
    , sprints : List Api.Sprint
    , data : Remote Loaded
    , kanban : Kanban.State
    , before : List (Kanban.Column String Issue)
    , pending : Maybe (Kanban.Move Int String)
    , movedId : Maybe Int
    , moveSave : Remote ()
    , moveProblem : Maybe String
    , keys : Api.KeyBook
    , generation : Int
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | ProjectMsg (Select.Msg Int)
    | SprintMsg (Select.Msg String)
    | SprintsReply Int (Result Failure (Api.Page Api.Sprint))
    | BoardReply Int (Result Failure Board)
    | KanbanMsg Kanban.Msg
    | MoveReply Int (Result Failure Api.IssueDetail)
    | RetryMove Int
    | Reload
    | OpenCard Int


cardIds : Ids Int
cardIds =
    Ids.int


columnIds : Ids String
columnIds =
    Ids.string


init : String -> Maybe String -> ( Model, Cmd Msg )
init prefix preferred =
    ( { projects = Remote.Loading
      , preferred = preferred
      , projectFilter = Select.init "board-project"
      , sprintFilter = Select.init "board-sprint" |> Select.setValue (Just "active")
      , sprints = []
      , data = Remote.NotAsked
      , kanban = Kanban.init "board"
      , before = []
      , pending = Nothing
      , movedId = Nothing
      , moveSave = Remote.NotAsked
      , moveProblem = Nothing
      , keys = Api.newKeyBook prefix
      , generation = 0
      }
    , Api.get "projects" Api.projectsDecoder ProjectsReply
    )


loadBoard : Model -> ( Model, Cmd Msg )
loadBoard model =
    case Select.value model.projectFilter of
        Nothing ->
            ( { model | data = Remote.NotAsked }, Cmd.none )

        Just project ->
            let
                generation =
                    model.generation + 1

                sprint =
                    case Select.value model.sprintFilter of
                        Just value ->
                            "&sprint=" ++ value

                        Nothing ->
                            ""
            in
            ( { model
                | generation = generation
                , data = Remote.refresh model.data
                , pending = Nothing
                , moveSave = Remote.NotAsked
                , moveProblem = Nothing
              }
            , Api.get ("board?project=" ++ String.fromInt project ++ sprint) Reports.boardDecoder (BoardReply generation)
            )


{-| The first item that passes the test.
-}
firstOf : (a -> Bool) -> List a -> Maybe a
firstOf test items =
    List.filter test items |> List.head


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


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


toLoaded : Board -> Loaded
toLoaded board =
    { metas = List.map (\c -> { key = c.key, name = c.name, total = c.total, shown = List.length c.items }) board.columns
    , columns = List.map (\c -> Kanban.column c.key c.name c.items) board.columns
    }


{-| The same columns with one card replaced by the server's version of it.
-}
replaceCard : Issue -> List (Kanban.Column String Issue) -> List Meta -> List (Kanban.Column String Issue)
replaceCard issue columns metas =
    List.map2
        (\meta column ->
            Kanban.column meta.key
                meta.name
                (List.map
                    (\card ->
                        if card.id == issue.id then
                            issue

                        else
                            card
                    )
                    (Kanban.cards column)
                )
        )
        metas
        columns


findCard : Int -> List (Kanban.Column String Issue) -> Maybe Issue
findCard id columns =
    columns
        |> List.concatMap Kanban.cards
        |> List.filter (\card -> card.id == id)
        |> List.head


sendMove : Int -> Issue -> String -> Model -> ( Model, Cmd Msg )
sendMove _ card target model =
    let
        body =
            E.object [ ( "version", E.int card.version ), ( "status", E.string target ) ]

        ( key, keys ) =
            Api.keyFor body model.keys
    in
    ( { model | keys = keys }
    , Api.send { method = "PUT", path = "issues/" ++ String.fromInt card.id, body = Just body, key = Just key } Api.issueDetailDecoder (MoveReply card.id)
    )


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update settings msg model =
    let
        l =
            Settings.locale settings
    in
    case msg of
        ProjectsReply result ->
            let
                projects =
                    settle model.projects result

                firstProject =
                    Remote.toMaybe projects
                        |> Maybe.map (List.filter (not << .archived))
                        |> Maybe.andThen (\open -> firstOf (\p -> Just p.key == model.preferred) open |> orElse (List.head open))
                        |> Maybe.map .id

                withProject =
                    { model | projects = projects, projectFilter = Select.setValue firstProject model.projectFilter }
            in
            case result of
                Ok _ ->
                    let
                        ( loaded, cmd ) =
                            loadAll withProject
                    in
                    ( loaded, cmd, Nothing )

                Err _ ->
                    ( { withProject | data = Remote.Failed (Remote.problem Remote.network) }, Cmd.none, expiredOf result )

        ProjectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.projectFilter

                moved =
                    { model | projectFilter = select }
            in
            if Select.value select /= Select.value model.projectFilter then
                let
                    ( loaded, request ) =
                        loadAll { moved | sprintFilter = Select.setValue (Just "active") model.sprintFilter, sprints = [] }
                in
                ( loaded, Cmd.batch [ Cmd.map ProjectMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map ProjectMsg cmd, Nothing )

        SprintMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.sprintFilter

                moved =
                    { model | sprintFilter = select }
            in
            if Select.value select /= Select.value model.sprintFilter then
                let
                    ( loaded, request ) =
                        loadBoard moved
                in
                ( loaded, Cmd.batch [ Cmd.map SprintMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map SprintMsg cmd, Nothing )

        SprintsReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | sprints = Result.map .items result |> Result.withDefault model.sprints }, Cmd.none, expiredOf result )

        Reload ->
            let
                ( loaded, cmd ) =
                    loadBoard model
            in
            ( loaded, cmd, Nothing )

        BoardReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok board ->
                        let
                            loaded =
                                toLoaded board

                            done =
                                board.columns |> List.filter (\c -> c.category == "done") |> List.map .key
                        in
                        ( { model
                            | data = Remote.settle model.data (Ok loaded)
                            , kanban = Kanban.init "board" |> Kanban.setCollapsedIds columnIds done
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err _ ->
                        ( { model | data = settle model.data (Result.map toLoaded result) }, Cmd.none, expiredOf result )

        OpenCard id ->
            case Remote.toMaybe model.data |> Maybe.andThen (\d -> findCard id d.columns) of
                Just card ->
                    ( model, Cmd.none, Just (Open card.key) )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        KanbanMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.kanban

                next =
                    { model | kanban = board }

                keep =
                    ( next, Cmd.map KanbanMsg cmd, Nothing )
            in
            case ( Kanban.move cardIds columnIds model.kanban board, Remote.toMaybe model.data ) of
                ( Just change, Just data ) ->
                    if Kanban.source change == Kanban.target change then
                        ( { next | moveProblem = Just (Text.moveSameColumn l) }, Cmd.map KanbanMsg cmd, Nothing )

                    else
                        case ( Kanban.applyMove cardIds columnIds .id change data.columns, findCard (Kanban.cardId change) data.columns ) of
                            ( Ok columns, Just card ) ->
                                let
                                    ( sent, request ) =
                                        sendMove card.id card (Kanban.target change) next
                                in
                                ( { sent
                                    | data = Remote.map (\d -> { d | columns = columns }) model.data
                                    , before = data.columns
                                    , pending = Just change
                                    , movedId = Just card.id
                                    , moveSave = Remote.Loading
                                    , moveProblem = Nothing
                                  }
                                , Cmd.batch [ Cmd.map KanbanMsg cmd, request ]
                                , Nothing
                                )

                            ( Err problem, _ ) ->
                                ( { next | moveProblem = Just (Kanban.problemText (Settings.locale settings) problem), pending = Nothing, moveSave = Remote.NotAsked }, Cmd.map KanbanMsg cmd, Nothing )

                            ( Ok _, Nothing ) ->
                                keep

                _ ->
                    keep

        MoveReply id result ->
            if model.movedId /= Just id then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        ( { model
                            | data =
                                Remote.map
                                    (\d -> { d | columns = replaceCard detail.issue d.columns d.metas })
                                    model.data
                            , keys = Api.keyDone model.keys
                            , moveSave = Remote.settle model.moveSave (Ok ())
                            , pending = Nothing
                          }
                        , Cmd.map KanbanMsg (Kanban.focusCard cardIds id model.kanban)
                        , Nothing
                        )

                    Err failure ->
                        ( { model
                            | data = Remote.map (\d -> { d | columns = model.before }) model.data
                            , moveSave = Remote.settle model.moveSave (Err (Api.failureProblem failure))
                            , pending =
                                if failure.status == 409 || failure.status == 422 then
                                    Nothing

                                else
                                    model.pending
                            , keys =
                                if failure.status == 409 || failure.status == 422 then
                                    Api.keyDone model.keys

                                else
                                    model.keys
                          }
                        , Cmd.none
                        , expiredOf result
                        )

        RetryMove id ->
            case ( model.pending, Remote.toMaybe model.data ) of
                ( Just change, Just data ) ->
                    case ( Kanban.applyMove cardIds columnIds .id change data.columns, findCard id data.columns ) of
                        ( Ok columns, Just card ) ->
                            let
                                ( sent, request ) =
                                    sendMove id card (Kanban.target change) model
                            in
                            ( { sent
                                | data = Remote.map (\d -> { d | columns = columns }) model.data
                                , before = data.columns
                                , moveSave = Remote.refresh model.moveSave
                              }
                            , request
                            , Nothing
                            )

                        _ ->
                            ( { model | pending = Nothing, moveSave = Remote.NotAsked, moveProblem = Just (Text.reloadBoard l) }, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )


loadAll : Model -> ( Model, Cmd Msg )
loadAll model =
    let
        ( loaded, boardCmd ) =
            loadBoard model
    in
    case Select.value model.projectFilter of
        Just project ->
            ( loaded
            , Cmd.batch
                [ boardCmd
                , Api.get ("sprints?pageSize=100&project=" ++ String.fromInt project) Api.sprintPageDecoder (SprintsReply loaded.generation)
                ]
            )

        Nothing ->
            ( loaded, boardCmd )


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "urgent" ->
            Theme.Danger

        "high" ->
            Theme.Warning

        "medium" ->
            Theme.Info

        _ ->
            Theme.Neutral


viewCard : Settings -> Issue -> Html msg
viewCard settings issue =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Badge.status Theme.Neutral (Copy.issueType l issue.issueType)
            , Badge.status (priorityTone issue.priority) (Copy.priorityName l issue.priority)
            , if issue.estimate > 0 then
                Badge.view [ Badge.outline, Badge.settings settings ] (String.fromInt issue.estimate ++ " " ++ Copy.estimate l)

              else
                Html.text ""
            ]
        , KText.caption
            (if issue.assigneeName == "" then
                Copy.unassigned l

             else
                issue.assigneeName
            )
        ]


view : Settings -> Bool -> Model -> Html Msg
view settings canMove model =
    let
        l =
            Settings.locale settings

        moving =
            Remote.isLoading model.moveSave

        truncated =
            Remote.toMaybe model.data
                |> Maybe.map (\d -> List.filter (\m -> m.total > m.shown) d.metas)
                |> Maybe.withDefault []

        sprintOptions =
            Select.option "active" (Text.activeSprintOption l)
                :: Select.option "none" (Text.noSprintOption l)
                :: List.map (\s -> Select.option (String.fromInt s.id) (s.name ++ " (" ++ Copy.sprintState l s.state ++ ")")) model.sprints
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.boardTitle l), PageHeader.subtitle (Text.boardHint l) ]
        , Layout.row [ Layout.gap 4, Layout.wrap ]
            [ Select.view ProjectMsg
                [ Select.label (Copy.project l)
                , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.filter (not << .archived) |> List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name)))
                , Select.placeholder (Text.chooseProject l)
                , Select.settings settings
                ]
                model.projectFilter
            , Select.view SprintMsg
                [ Select.label (Text.sprintFilter l)
                , Select.options sprintOptions
                , Select.clearable
                , Select.placeholder (Text.sprintAny l)
                , Select.settings settings
                ]
                model.sprintFilter
            ]
        , if canMove then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Text.boardViewerHint l)
        , case model.moveProblem of
            Just message ->
                Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , if Remote.isFailed model.moveSave then
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.small, Button.onClick Reload, Button.id "board-reload", Button.settings settings ] (Text.reloadBoard l) ]

          else
            Html.text ""
        , Layout.stack [ Layout.gap 2 ]
            (List.map
                (\m -> Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Text.boardTruncated l m.name m.shown m.total))
                truncated
            )
        , Kanban.view KanbanMsg
            [ Kanban.onOpen OpenCard
            , Kanban.disabled (not canMove || moving)
            , Kanban.onRetry Reload
            , Kanban.saves
                (\id ->
                    if model.movedId == Just id then
                        model.moveSave

                    else
                        Remote.NotAsked
                )
            , Kanban.onRetrySave RetryMove
            , Kanban.headingLevel 2
            , Kanban.settings settings
            ]
            { label = Text.boardTitle l
            , columns = Remote.map (\d -> d.columns) model.data
            , columnIds = columnIds
            , cardIds = cardIds
            , cardId = .id
            , title = \issue -> issue.key ++ " · " ++ issue.title
            , content = viewCard settings
            }
            model.kanban
        ]
