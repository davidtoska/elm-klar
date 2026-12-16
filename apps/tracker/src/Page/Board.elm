module Page.Board exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , overlays
    , subscriptions
    , update
    , view
    )

{-| The board of one project (plan screen 13): `Klar.Kanban` by workflow status, the active sprint or all
work in play, an assignee filter, and the issue drawer. A move is written at once (`POST /board/move`
under an Idempotency-Key) and taken back, with the server's sentence, when the server refuses.

WIP limits have two paths. A member gets the limit on the column (`Kanban.withLimit`): the component
refuses the move and the page shows `Kanban.problemText`. A lead gets the same column with
`allowOverLimit`: the move is sent, the server answers 409 `wipLimitReached`, and a `Modal` asks for a
reason before the move is sent again with `override`. With a filter or the wider scope no column has a
component limit and the server is the guard.

-}

import Api exposing (Failure, Issue)
import Browser.Events
import Context exposing (Context)
import Copy
import Copy.Board as T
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
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as KText
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Board.Card as Card
import Page.Board.Data as Data exposing (Loaded, Meta, Req, findCard, firstOf, limitsOn, neighbourOf, orElse, toLoaded)
import Page.Board.Drawer as Drawer
import Reports exposing (Board)


type Event
    = Expired
    | Open String


type alias Ask =
    { req : Req, text : String, problem : Maybe String }


type alias Model =
    { projects : Remote (List Api.Project)
    , preferred : Maybe String
    , projectFilter : Select.State Int
    , scope : Maybe String
    , assigneeFilter : Select.State String
    , data : Remote Loaded
    , quiet : Bool
    , kanban : Kanban.State
    , before : List (Kanban.Column String Issue)
    , pending : Maybe (Kanban.Move Int String)
    , last : Maybe Req
    , movedId : Maybe Int
    , moveSave : Remote ()
    , moveProblem : Maybe String
    , ask : Maybe Ask
    , askModal : Modal.State
    , drawer : Drawer.Model
    , keys : Api.KeyBook
    , generation : Int
    , round : Int
    }


type Msg
    = ProjectsReply (Result Failure (List Api.Project))
    | ProjectMsg (Select.Msg Int)
    | ScopeChanged String
    | AssigneeMsg (Select.Msg String)
    | BoardReply Int (Result Failure Board)
    | KanbanMsg Kanban.Msg
    | MoveReply Int Int (Result Failure Api.IssueDetail)
    | RetryMove Int
    | Reload
    | OpenCard Int
    | DrawerMsg Drawer.Msg
    | AskInput String
    | AskModalMsg Modal.Msg
    | AskSubmit
    | Resized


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
      , scope = Nothing
      , assigneeFilter = Select.init "board-assignee"
      , data = Remote.NotAsked
      , quiet = False
      , kanban = Kanban.init "board"
      , before = []
      , pending = Nothing
      , last = Nothing
      , movedId = Nothing
      , moveSave = Remote.NotAsked
      , moveProblem = Nothing
      , ask = Nothing
      , askModal = Modal.init "board-override"
      , drawer = Drawer.init
      , keys = Api.newKeyBook prefix
      , generation = 0
      , round = 0
      }
    , Api.get "projects" Api.projectsDecoder ProjectsReply
    )


subscriptions : Model -> Sub Msg
subscriptions model =
    if Drawer.isOpen model.drawer then
        Browser.Events.onResize (\_ _ -> Resized)

    else
        Sub.none


loadBoard : Bool -> Model -> ( Model, Cmd Msg )
loadBoard quiet model =
    case Select.value model.projectFilter of
        Nothing ->
            ( { model | data = Remote.NotAsked }, Cmd.none )

        Just project ->
            let
                generation =
                    model.generation + 1

                param name value =
                    case value of
                        Just v ->
                            "&" ++ name ++ "=" ++ v

                        Nothing ->
                            ""
            in
            ( { model
                | generation = generation
                , quiet = quiet
                , data = Remote.refresh model.data
                , pending = Nothing
                , moveSave = Remote.NotAsked
                , moveProblem = Nothing
              }
            , Api.get
                ("board?project="
                    ++ String.fromInt project
                    ++ param "scope" model.scope
                    ++ param "assignee" (Select.value model.assigneeFilter)
                )
                Reports.boardDecoder
                (BoardReply generation)
            )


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


sendMove : Req -> Maybe String -> Model -> ( Model, Cmd Msg )
sendMove req reason model =
    let
        round =
            model.round + 1

        body =
            E.object
                (List.concat
                    [ [ ( "issue", E.int req.card.id ), ( "version", E.int req.card.version ), ( "status", E.string req.target ) ]
                    , case req.neighbour of
                        Just ( side, id ) ->
                            [ ( side, E.int id ) ]

                        Nothing ->
                            []
                    , case reason of
                        Just text ->
                            [ ( "override", E.bool True ), ( "reason", E.string text ) ]

                        Nothing ->
                            []
                    ]
                )

        ( key, keys ) =
            Api.keyFor body model.keys
    in
    ( { model | keys = keys, round = round, last = Just req, movedId = Just req.card.id }
    , Api.send { method = "POST", path = "board/move", body = Just body, key = Just key } Api.issueDetailDecoder (MoveReply round req.card.id)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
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
                            loadBoard False withProject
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
                        loadBoard False { moved | scope = Nothing, assigneeFilter = Select.setValue Nothing model.assigneeFilter }
                in
                ( loaded, Cmd.batch [ Cmd.map ProjectMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map ProjectMsg cmd, Nothing )

        ScopeChanged scope ->
            let
                ( loaded, cmd ) =
                    loadBoard False { model | scope = Just scope }
            in
            ( loaded, cmd, Nothing )

        AssigneeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.assigneeFilter

                moved =
                    { model | assigneeFilter = select }
            in
            if Select.value select /= Select.value model.assigneeFilter then
                let
                    ( loaded, request ) =
                        loadBoard False moved
                in
                ( loaded, Cmd.batch [ Cmd.map AssigneeMsg cmd, request ], Nothing )

            else
                ( moved, Cmd.map AssigneeMsg cmd, Nothing )

        Reload ->
            let
                ( loaded, cmd ) =
                    loadBoard False model
            in
            ( loaded, cmd, Nothing )

        BoardReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok board ->
                        let
                            done =
                                board.columns |> List.filter (\c -> c.category == "done") |> List.map .key
                        in
                        ( { model
                            | data = Remote.settle model.data (Ok (toLoaded board))
                            , kanban =
                                if model.quiet then
                                    model.kanban

                                else
                                    Kanban.init "board" |> Kanban.setCollapsedIds columnIds done
                            , quiet = False
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err _ ->
                        ( { model | data = settle model.data (Result.map toLoaded result), quiet = False }, Cmd.none, expiredOf result )

        OpenCard id ->
            let
                ( drawer, cmd ) =
                    Drawer.open id model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Nothing )

        DrawerMsg inner ->
            let
                ( drawer, cmd, event ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }
            , Cmd.map DrawerMsg cmd
            , case event of
                Just Drawer.Expired ->
                    Just Expired

                Just (Drawer.OpenIssue key) ->
                    Just (Open key)

                Nothing ->
                    Nothing
            )

        Resized ->
            ( model, Cmd.map DrawerMsg (Drawer.resized model.drawer), Nothing )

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
                                        sendMove
                                            { card = card, target = Kanban.target change, neighbour = neighbourOf card.id (Kanban.target change) data columns }
                                            Nothing
                                            next
                                in
                                ( { sent
                                    | data = Remote.map (\d -> { d | columns = columns }) model.data
                                    , before = data.columns
                                    , pending = Just change
                                    , moveSave = Remote.Loading
                                    , moveProblem = Nothing
                                  }
                                , Cmd.batch [ Cmd.map KanbanMsg cmd, request ]
                                , Nothing
                                )

                            ( Err problem, _ ) ->
                                ( { next | moveProblem = Just (Kanban.problemText l problem), pending = Nothing, moveSave = Remote.NotAsked }, Cmd.map KanbanMsg cmd, Nothing )

                            ( Ok _, Nothing ) ->
                                keep

                _ ->
                    keep

        MoveReply round id result ->
            if round /= model.round || model.movedId /= Just id then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        let
                            ( reloaded, reload ) =
                                loadBoard True
                                    { model
                                        | data = Remote.map (\d -> { d | columns = Kanban.replaceCard cardIds .id detail.issue d.columns }) model.data
                                        , keys = Api.keyDone model.keys
                                        , moveSave = Remote.settle model.moveSave (Ok ())
                                        , ask = Nothing
                                    }
                        in
                        ( { reloaded | moveSave = Remote.settle model.moveSave (Ok ()), movedId = Just id }
                        , Cmd.batch [ Cmd.map KanbanMsg (Kanban.focusCard cardIds id model.kanban), reload ]
                        , Nothing
                        )

                    Err failure ->
                        let
                            refused =
                                failure.status == 409 || failure.status == 422

                            overridable =
                                failure.code == "wipLimitReached" && ctx.can "board.override"

                            reverted =
                                { model
                                    | data = Remote.map (\d -> { d | columns = model.before }) model.data
                                    , keys =
                                        if refused then
                                            Api.keyDone model.keys

                                        else
                                            model.keys
                                }
                        in
                        if overridable then
                            case model.last of
                                Just req ->
                                    let
                                        -- klar-lint: verified a column has no opener element of its own; the board keeps focus on its card
                                        ( modal, cmd ) =
                                            Modal.open "" model.askModal
                                    in
                                    ( { reverted
                                        | ask = Just { req = req, text = "", problem = Nothing }
                                        , askModal = modal
                                        , moveSave = Remote.NotAsked
                                        , moveProblem = Nothing
                                      }
                                    , Cmd.map AskModalMsg cmd
                                    , Nothing
                                    )

                                Nothing ->
                                    ( reverted, Cmd.none, Nothing )

                        else
                            ( { reverted
                                | moveSave = Remote.settle model.moveSave (Err (Api.failureProblem failure))
                                , moveProblem =
                                    if refused then
                                        Just failure.message

                                    else
                                        model.moveProblem
                                , pending =
                                    if refused then
                                        Nothing

                                    else
                                        model.pending
                              }
                            , Cmd.none
                            , expiredOf result
                            )

        RetryMove id ->
            case ( model.pending, Remote.toMaybe model.data, model.last ) of
                ( Just change, Just data, Just req ) ->
                    case Kanban.applyMove cardIds columnIds .id change data.columns of
                        Ok columns ->
                            let
                                ( sent, request ) =
                                    sendMove req Nothing model
                            in
                            ( { sent
                                | data = Remote.map (\d -> { d | columns = columns }) model.data
                                , before = data.columns
                                , moveSave = Remote.refresh model.moveSave
                                , movedId = Just id
                              }
                            , request
                            , Nothing
                            )

                        Err _ ->
                            ( { model | pending = Nothing, moveSave = Remote.NotAsked, moveProblem = Just (Text.reloadBoard l) }, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        AskInput text ->
            ( { model | ask = Maybe.map (\a -> { a | text = text, problem = Nothing }) model.ask }, Cmd.none, Nothing )

        AskModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.askModal
            in
            ( { model
                | askModal = modal
                , ask =
                    if Modal.isOpen modal then
                        model.ask

                    else
                        Nothing
                , pending =
                    if Modal.isOpen modal then
                        model.pending

                    else
                        Nothing
              }
            , Cmd.map AskModalMsg cmd
            , Nothing
            )

        AskSubmit ->
            case ( model.ask, model.pending, Remote.toMaybe model.data ) of
                ( Just ask, Just change, Just data ) ->
                    if String.length (String.trim ask.text) < 3 then
                        ( { model | ask = Just { ask | problem = Just (T.reasonShort l) } }, Cmd.none, Nothing )

                    else
                        case Kanban.applyMove cardIds columnIds .id change data.columns of
                            Ok columns ->
                                let
                                    ( sent, request ) =
                                        sendMove ask.req (Just (String.trim ask.text)) model

                                    ( modal, close ) =
                                        Modal.close model.askModal
                                in
                                ( { sent
                                    | data = Remote.map (\d -> { d | columns = columns }) model.data
                                    , before = data.columns
                                    , moveSave = Remote.Loading
                                    , askModal = modal
                                    , ask = Nothing
                                  }
                                , Cmd.batch [ request, Cmd.map AskModalMsg close ]
                                , Nothing
                                )

                            Err _ ->
                                ( { model | ask = Nothing, pending = Nothing, moveProblem = Just (Text.reloadBoard l) }, Cmd.none, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        canMove =
            ctx.can "board.move"

        loaded =
            Remote.toMaybe model.data

        moving =
            Remote.isLoading model.moveSave

        truncated =
            loaded
                |> Maybe.map (\d -> List.filter (\m -> m.count > m.shown) d.metas)
                |> Maybe.withDefault []

        blocked =
            Maybe.map .blocked loaded |> Maybe.withDefault []

        people =
            Maybe.map .people loaded |> Maybe.withDefault []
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
            , case loaded of
                Just d ->
                    if d.hasActive then
                        SegmentedControl.view
                            [ SegmentedControl.id "board-scope"
                            , SegmentedControl.label (T.scopeLabel l)
                            , SegmentedControl.options
                                [ SegmentedControl.option "sprint" (T.scopeSprint l)
                                , SegmentedControl.option "all" (T.scopeAll l)
                                ]
                            , SegmentedControl.selected d.scope
                            , SegmentedControl.onChange ScopeChanged
                            , SegmentedControl.settings settings
                            ]

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""
            , Select.view AssigneeMsg
                [ Select.label (T.assigneeFilter l)
                , Select.options (List.map (\p -> Select.option (String.fromInt p.id) p.name) people)
                , Select.clearable
                , Select.placeholder (T.anyone l)
                , Select.settings settings
                ]
                model.assigneeFilter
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
                (\m -> Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Text.boardTruncated l m.name m.shown m.count))
                truncated
            )
        , Kanban.view KanbanMsg
            [ Kanban.onOpen OpenCard
            , Kanban.disabled (not canMove || moving)
            , Kanban.allowOverLimit (ctx.can "board.override")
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
            , content = Card.view settings blocked
            }
            model.kanban
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        question =
            case model.ask of
                Just ask ->
                    Remote.toMaybe model.data
                        |> Maybe.andThen (\d -> firstOf (\m -> m.key == ask.req.target) d.metas)
                        |> Maybe.map (\m -> T.overrideQuestion l m.name (Maybe.withDefault 0 m.limit))
                        |> Maybe.withDefault ""

                Nothing ->
                    ""
    in
    [ Overlay.map DrawerMsg (Drawer.overlay ctx model.drawer)
    , Modal.view AskModalMsg
        [ Modal.settings ctx.settings
        , Modal.footer
            [ Button.view [ Button.id "board-override-submit", Button.primary, Button.onClick AskSubmit, Button.settings ctx.settings ] (T.moveAnyway l) ]
        ]
        model.askModal
        (T.overrideTitle l)
        [ Layout.stack [ Layout.gap 3 ]
            [ KText.paragraph question
            , TextInput.view
                [ TextInput.id "board-override-reason"
                , TextInput.label (T.reasonLabel l)
                , TextInput.value (Maybe.map .text model.ask |> Maybe.withDefault "")
                , TextInput.onInput AskInput
                , TextInput.onEnter AskSubmit
                , TextInput.errorMaybe (Maybe.andThen .problem model.ask)
                , TextInput.settings ctx.settings
                ]
            ]
        ]
    ]
