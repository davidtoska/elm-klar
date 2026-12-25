module Page.Sprints.Plan exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , isFor
    , start
    , update
    , view
    )

{-| The planning half of the sprint page (screen 16): the backlog of the project on the left, the
sprint on the right in rank order (drag or move buttons), an estimate per issue, and the capacity of
each person against the points they carry. Every move saves at once; adding and removing can be undone.
-}

import Api exposing (Failure, Issue, Sprint)
import Api.Backlog as Backlog
import Api.Bulk as Bulk
import Api.Sprint as ApiSprint
import Context exposing (Context)
import Copy
import Copy.Backlog as T
import Copy.Count as Count
import Copy.Sprint as CopySprint
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.NumberInput as NumberInput
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable as Sortable
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Rank
import Ui


type Event
    = Expired
    | Changed


{-| Where the keyboard goes after a move: the button that made it is gone.
-}
type Wake
    = ToTable
    | ToElement String


type alias Undo =
    { into : Bool, ids : List Int }


type alias Model =
    { sprintId : Int
    , projectId : Int
    , answer : Remote Backlog.Answer
    , report : Remote ApiSprint.Report
    , table : Table.State Int
    , split : Splitter.State
    , sortable : Sortable.State Int
    , estimates : Dict Int (Select.State Int)
    , capacity : Dict Int NumberInput.State
    , problem : Maybe String
    , notice : Maybe String
    , undo : Maybe Undo
    , keys : Api.KeyBook
    , generation : Int
    }


type Msg
    = BacklogReply Int (Result Failure Backlog.Answer)
    | ReportReply Int (Result Failure ApiSprint.Report)
    | TableMsg Table.Msg
    | SplitMsg Splitter.Msg
    | SortableMsg Sortable.Msg
    | EstimateMsg Int (Select.Msg Int)
    | CapacityMsg Int NumberInput.Msg
    | AddSelected
    | Remove Int
    | UndoLast
    | Moved Int Wake Undo (Result Failure E.Value)
    | RankReply Int (Result Failure E.Value)
    | EstimateReply Int (Result Failure E.Value)
    | SaveCapacity
    | CapacityReply Int (Result Failure ApiSprint.Report)
    | Retry
    | NoOp


init : String -> Model
init prefix =
    { sprintId = 0
    , projectId = 0
    , answer = Remote.NotAsked
    , report = Remote.NotAsked
    , table = Table.init "plan-backlog"
    , split = Splitter.init "plan-split" [ Splitter.percent 50, Splitter.percent 50 ]
    , sortable = Sortable.init "plan-sprint"
    , estimates = Dict.empty
    , capacity = Dict.empty
    , problem = Nothing
    , notice = Nothing
    , undo = Nothing
    , keys = Api.newKeyBook prefix
    , generation = 0
    }


isFor : Int -> Model -> Bool
isFor id model =
    model.sprintId == id


{-| Read the backlog of the sprint's project and the report (capacity, velocity).
-}
start : Sprint -> Model -> ( Model, Cmd Msg )
start sprint model =
    let
        generation =
            model.generation + 1
    in
    ( { model
        | sprintId = sprint.id
        , projectId = sprint.projectId
        , generation = generation
        , answer = Remote.refresh model.answer
        , report = Remote.refresh model.report
      }
    , Cmd.batch
        [ Api.get ("projects/" ++ String.fromInt sprint.projectId ++ "/backlog") Backlog.answerDecoder (BacklogReply generation)
        , Api.get ("sprints/" ++ String.fromInt sprint.id ++ "/report") ApiSprint.reportDecoder (ReportReply generation)
        ]
    )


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


failureText : Failure -> String
failureText failure =
    String.join " " (failure.message :: failure.details)


{-| The usual steps, and the estimate the issue has when that is another number.
-}
estimateChoices : Int -> List Int
estimateChoices current =
    let
        steps =
            [ 0, 1, 2, 3, 5, 8, 13, 21 ]
    in
    if List.member current steps then
        steps

    else
        List.sort (current :: steps)


rowsOf : Model -> List Backlog.Row
rowsOf model =
    Remote.toMaybe model.answer |> Maybe.map .items |> Maybe.withDefault []


inSprint : Model -> List Issue
inSprint model =
    rowsOf model |> List.map .issue |> List.filter (\i -> i.sprintId == Just model.sprintId)


candidates : Model -> List Issue
candidates model =
    rowsOf model |> List.map .issue |> List.filter (\i -> i.sprintId == Nothing)


{-| One state per estimate select, kept across a reload when it is there already.
-}
estimateStates : List Issue -> Dict Int (Select.State Int) -> Dict Int (Select.State Int)
estimateStates issues old =
    issues
        |> List.map
            (\i ->
                ( i.id
                , Dict.get i.id old
                    |> Maybe.withDefault (Select.init ("plan-estimate-" ++ i.key))
                    |> Select.setValue (Api.pointsOf i)
                )
            )
        |> Dict.fromList


bulkMove : Wake -> Bool -> List Int -> Model -> ( Model, Cmd Msg, Maybe Event )
bulkMove wake into ids model =
    if List.isEmpty ids then
        ( model, Cmd.none, Nothing )

    else
        let
            body =
                Bulk.body (Bulk.Ids ids)
                    [ ( "sprintId"
                      , if into then
                            E.int model.sprintId

                        else
                            E.null
                      )
                    ]
                    False

            ( key, keys ) =
                Api.keyFor body model.keys
        in
        ( { model | keys = keys, problem = Nothing, notice = Nothing }
        , Api.send { method = "POST", path = "issues/bulk", body = Just body, key = Just key } D.value (Moved model.generation wake { into = into, ids = ids })
        , Nothing
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        BacklogReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        let
                            loaded =
                                { model | answer = Remote.Loaded answer }
                        in
                        ( { loaded | estimates = estimateStates (inSprint loaded) model.estimates }, Cmd.none, Nothing )

                    Err failure ->
                        ( { model | answer = Remote.settle model.answer (Err (Api.failureProblem failure)) }, Cmd.none, expiredOf result )

        ReportReply generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                case result of
                    Ok report ->
                        ( withReport report model, Cmd.none, Nothing )

                    Err failure ->
                        ( { model | report = Remote.settle model.report (Err (Api.failureProblem failure)) }, Cmd.none, expiredOf result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, Nothing )

        SortableMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable

                rows =
                    rowsOf model

                reordered =
                    Sortable.reorder Ids.int (.issue >> .id) model.sortable sortable rows

                oldIds =
                    List.map (.issue >> .id) rows |> List.filter (\id -> List.member id (List.map .id (inSprint model)))

                newIds =
                    List.map (.issue >> .id) reordered |> List.filter (\id -> List.member id oldIds)

                base =
                    { model | sortable = sortable }
            in
            case Rank.moved oldIds newIds |> Maybe.andThen (\id -> Rank.neighbour id newIds |> Maybe.map (Tuple.pair id)) of
                Just ( id, neighbour ) ->
                    let
                        body =
                            E.object [ ( Rank.field neighbour, Rank.value neighbour ) ]

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { base
                        | answer = Remote.map (\a -> { a | items = reordered }) model.answer
                        , keys = keys
                        , problem = Nothing
                      }
                    , Cmd.batch
                        [ Cmd.map SortableMsg cmd
                        , Api.send { method = "POST", path = "issues/" ++ String.fromInt id ++ "/rank", body = Just body, key = Just key } D.value (RankReply model.generation)
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( base, Cmd.map SortableMsg cmd, Nothing )

        RankReply generation result ->
            case result of
                Ok _ ->
                    ( { model | keys = Api.keyDone model.keys }, Cmd.none, Nothing )

                Err failure ->
                    -- The server refused: read the order it has.
                    let
                        ( next, cmd ) =
                            reload generation model
                    in
                    ( { next | problem = Just (failureText failure) }, cmd, expiredOf result )

        EstimateMsg id inner ->
            case Dict.get id model.estimates of
                Nothing ->
                    ( model, Cmd.none, Nothing )

                Just state ->
                    let
                        ( next, cmd ) =
                            Select.update inner state

                        moved =
                            { model | estimates = Dict.insert id next model.estimates }

                        issue =
                            inSprint model |> List.filter (\i -> i.id == id) |> List.head
                    in
                    case issue of
                        Just i ->
                            if Select.value next /= Api.pointsOf i then
                                let
                                    body =
                                        E.object [ ( "version", E.int i.version ), ( "set", E.object [ ( "estimate", Select.value next |> Maybe.map E.int |> Maybe.withDefault E.null ) ] ) ]

                                    ( key, keys ) =
                                        Api.keyFor body model.keys
                                in
                                ( { moved | keys = keys, problem = Nothing }
                                , Cmd.batch
                                    [ Cmd.map (EstimateMsg id) cmd
                                    , Api.send { method = "PATCH", path = "issues/" ++ String.fromInt id, body = Just body, key = Just key } D.value (EstimateReply model.generation)
                                    ]
                                , Nothing
                                )

                            else
                                ( moved, Cmd.map (EstimateMsg id) cmd, Nothing )

                        Nothing ->
                            ( moved, Cmd.map (EstimateMsg id) cmd, Nothing )

        EstimateReply generation result ->
            case result of
                Ok _ ->
                    let
                        ( next, cmd ) =
                            reload generation { model | keys = Api.keyDone model.keys }
                    in
                    ( next, cmd, Just Changed )

                Err failure ->
                    let
                        ( next, cmd ) =
                            reload generation model
                    in
                    ( { next | problem = Just (failureText failure) }, cmd, expiredOf result )

        CapacityMsg user inner ->
            case Dict.get user model.capacity of
                Nothing ->
                    ( model, Cmd.none, Nothing )

                Just state ->
                    let
                        ( next, cmd ) =
                            NumberInput.update inner state
                    in
                    ( { model | capacity = Dict.insert user next model.capacity, notice = Nothing }, Cmd.map (CapacityMsg user) cmd, Nothing )

        SaveCapacity ->
            let
                members =
                    Dict.toList model.capacity
                        |> List.filterMap (\( user, state ) -> NumberInput.value state |> Maybe.map (\points -> ( user, round points )))

                body =
                    Backlog.capacityBody members

                ( key, keys ) =
                    Api.keyFor body model.keys
            in
            if List.isEmpty members then
                ( model, Cmd.none, Nothing )

            else
                ( { model | keys = keys, problem = Nothing }
                , Api.send { method = "PUT", path = "sprints/" ++ String.fromInt model.sprintId ++ "/capacity", body = Just body, key = Just key } ApiSprint.reportDecoder (CapacityReply model.generation)
                , Nothing
                )

        CapacityReply _ result ->
            case result of
                Ok report ->
                    let
                        saved =
                            withReport report model
                    in
                    ( { saved | keys = Api.keyDone model.keys, notice = Just (T.capacitySaved l) }, Cmd.none, Just Changed )

                Err failure ->
                    ( { model | problem = Just (failureText failure) }, Cmd.none, expiredOf result )

        AddSelected ->
            bulkMove ToTable True (Table.selectedIds Ids.int model.table) model

        Remove id ->
            bulkMove
                (Ui.beside .id id (inSprint model)
                    |> Maybe.map (.key >> removeId >> ToElement)
                    |> Maybe.withDefault ToTable
                )
                False
                [ id ]
                model

        UndoLast ->
            case model.undo of
                Just undo ->
                    bulkMove (ToElement "plan-undo") (not undo.into) undo.ids { model | undo = Nothing }

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Moved generation wake done result ->
            case result of
                Ok value ->
                    let
                        skipped =
                            D.decodeValue (D.field "skipped" (D.list (D.field "reason" D.string))) value |> Result.withDefault []

                        ( next, cmd ) =
                            reload generation { model | keys = Api.keyDone model.keys, table = Table.clearSelection model.table }

                        count =
                            List.length done.ids
                    in
                    ( { next
                        | undo = Just done
                        , problem =
                            if List.isEmpty skipped then
                                Nothing

                            else
                                Just (String.join "; " (List.take 3 skipped))
                        , notice =
                            Just
                                (if done.into then
                                    T.addedToSprint l count

                                 else
                                    T.removedFromSprint l count
                                )
                      }
                    , Cmd.batch
                        [ cmd
                        , case wake of
                            ToTable ->
                                Cmd.map TableMsg (Table.focus model.table)

                            ToElement id ->
                                Klar.focus id NoOp
                        ]
                    , Just Changed
                    )

                Err failure ->
                    ( { model | problem = Just (failureText failure) }, Cmd.none, expiredOf result )

        NoOp ->
            ( model, Cmd.none, Nothing )

        Retry ->
            let
                ( next, cmd ) =
                    reload model.generation model
            in
            ( next, cmd, Nothing )


removeId : String -> String
removeId key =
    "plan-remove-" ++ key


withReport : ApiSprint.Report -> Model -> Model
withReport report model =
    { model
        | report = Remote.Loaded report
        , capacity =
            report.capacity
                |> List.map (\c -> ( c.user, NumberInput.init ("plan-capacity-" ++ String.fromInt c.user) |> NumberInput.setValue (Just (toFloat c.points)) ))
                |> Dict.fromList
    }


{-| Read the backlog and the report again, for the sprint this page shows.
-}
reload : Int -> Model -> ( Model, Cmd Msg )
reload _ model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation }
    , Cmd.batch
        [ Api.get ("projects/" ++ String.fromInt model.projectId ++ "/backlog") Backlog.answerDecoder (BacklogReply generation)
        , Api.get ("sprints/" ++ String.fromInt model.sprintId ++ "/report") ApiSprint.reportDecoder (ReportReply generation)
        ]
    )


loadOf : Model -> Int -> Int
loadOf model user =
    inSprint model
        |> List.filter (\i -> i.assigneeId == Just user)
        |> List.map .estimate
        |> List.sum


{-| The planning body: messages, the two panes and the capacity of the people.
-}
view : Settings -> Bool -> Sprint -> Model -> Html Msg
view settings editable sprint model =
    let
        l =
            Settings.locale settings

        velocity =
            Remote.toMaybe model.answer |> Maybe.map .velocity |> Maybe.withDefault 0

        over =
            Remote.toMaybe model.report
                |> Maybe.map .capacity
                |> Maybe.withDefault []
                |> List.filter (\c -> loadOf model c.user > c.points)
    in
    Layout.stack [ Layout.gap 4 ]
        [ if editable then
            Text.paragraph (T.planHint l)

          else
            Text.paragraph (T.planReadOnly l)
        , Html.div [ Html.Attributes.id "plan-velocity" ] [ Text.text (T.velocityHint l velocity) ]
        , Html.div [ Html.Attributes.id "plan-over-capacity" ]
            (List.map (\c -> Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (T.overCapacity l c.name)) over)
        , case model.problem of
            Just message ->
                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , case ( model.notice, model.undo ) of
            ( Just message, Just _ ) ->
                Layout.row [ Layout.gap 3, Layout.alignCenter ]
                    [ Html.div [ Html.Attributes.id "plan-notice" ] [ Text.text message ]
                    , Button.view [ Button.id "plan-undo", Button.small, Button.onClick UndoLast, Button.settings settings ] (T.undo l)
                    ]

            ( Just message, Nothing ) ->
                Html.div [ Html.Attributes.id "plan-notice" ] [ Text.text message ]

            _ ->
                Html.text ""
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "plan-remote", RemoteView.onRetry Retry, RemoteView.settings settings ]
                model.answer
                (\_ ->
                    [ Splitter.view SplitMsg
                        [ Splitter.height 560, Splitter.stackBelow 800, Splitter.settings settings ]
                        model.split
                        [ Splitter.pane (CopySprint.backlogCandidates l) (candidateTable settings editable model) |> Splitter.minPixels 280
                        , Splitter.pane (CopySprint.inSprint l) (sprintList settings editable model) |> Splitter.minPixels 320
                        ]
                    ]
                )
            )
        , capacityView settings editable sprint model
        ]


candidateTable : Settings -> Bool -> Model -> Html Msg
candidateTable settings editable model =
    let
        l =
            Settings.locale settings
    in
    Table.view TableMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (CopySprint.backlogCandidates l)
         , Table.remote (Remote.map (\_ -> candidates model) model.answer)
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 200, Table.wrap ]
            , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( Ui.priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 110 ]
            , Table.maybeInt (Table.columnId "estimate") (Copy.estimate l) Api.pointsOf [ Table.width 90, Table.alignRight, Table.footerSum ]
            ]
         , Table.settings settings
         , Table.searchable
         , Table.virtual
         , Table.maxHeight 440
         , Table.emptyState [ EmptyState.title (T.noBacklog l), EmptyState.settings settings ]
         ]
            ++ (if editable then
                    [ Table.selectable
                    , Table.bulkActions [ Button.view [ Button.id "plan-add", Button.small, Button.primary, Button.onClick AddSelected, Button.settings settings ] (CopySprint.addToSprint l) ]
                    ]

                else
                    []
               )
        )
        model.table


sprintList : Settings -> Bool -> Model -> Html Msg
sprintList settings editable model =
    let
        l =
            Settings.locale settings
    in
    Sortable.view SortableMsg
        [ Sortable.ariaLabel (T.sortableLabel l)
        , Sortable.moveButtons
        , Sortable.disabled (not editable)
        , Sortable.emptyText (CopySprint.inSprint l)
        , Sortable.settings settings
        ]
        model.sortable
        (List.map (\i -> Sortable.item Ids.int i.id i.key (sprintRow settings editable model i)) (inSprint model))


sprintRow : Settings -> Bool -> Model -> Issue -> Html Msg
sprintRow settings editable model issue =
    let
        l =
            Settings.locale settings
    in
    -- The key and the title on lines of their own: the pane is narrow beside the backlog.
    Layout.stack [ Layout.gap 1 ]
        [ Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ issue.key)) issue.key
        , Text.paragraph issue.title
        , case ( editable, Dict.get issue.id model.estimates ) of
            ( True, Just state ) ->
                Layout.row [ Layout.gap 2, Layout.alignCenter ]
                    [ Layout.stack [ Layout.width 150 ]
                        [ Select.view (EstimateMsg issue.id)
                            [ Select.label (T.setEstimate l issue.key)
                            , Select.labelHidden
                            , Select.options (List.map (\n -> Select.option n (Count.points l n)) (estimateChoices issue.estimate))
                            , Select.clearable
                            , Select.placeholder (Copy.notEstimated l)
                            , Select.settings settings
                            ]
                            state
                        ]
                    , Button.view [ Button.id (removeId issue.key), Button.small, Button.onClick (Remove issue.id), Button.settings settings ] (CopySprint.removeFromSprint l)
                    ]

            _ ->
                Text.caption (Api.pointsOf issue |> Maybe.map (Count.points l) |> Maybe.withDefault (Copy.notEstimated l))
        ]


capacityView : Settings -> Bool -> Sprint -> Model -> Html Msg
capacityView settings editable _ model =
    let
        l =
            Settings.locale settings
    in
    case Remote.toMaybe model.report of
        Just report ->
            if List.isEmpty report.capacity then
                Html.text ""

            else
                Layout.stack [ Layout.gap 3 ]
                    (Text.text (T.capacityPoints l)
                        :: List.map
                            (\c ->
                                let
                                    load =
                                        loadOf model c.user
                                in
                                Layout.row [ Layout.gap 3, Layout.alignCenter ]
                                    [ case Dict.get c.user model.capacity of
                                        Just state ->
                                            NumberInput.view (CapacityMsg c.user)
                                                [ NumberInput.label c.name, NumberInput.min 0, NumberInput.max 200, NumberInput.disabled (not editable), NumberInput.settings settings ]
                                                state

                                        Nothing ->
                                            Html.text c.name
                                    , Html.div [ Html.Attributes.id ("plan-load-" ++ String.fromInt c.user) ]
                                        [ Progress.view
                                            [ Progress.outOf load (max 1 c.points)
                                            , Progress.label (T.capacityOf l c.name load c.points)
                                            , Progress.showValue
                                            , Progress.tone
                                                (if load > c.points then
                                                    Theme.Danger

                                                 else
                                                    Theme.Primary
                                                )
                                            , Progress.settings settings
                                            ]
                                        ]
                                    ]
                            )
                            report.capacity
                        ++ [ if editable then
                                Button.view [ Button.id "plan-capacity-save", Button.onClick SaveCapacity, Button.settings settings ] (Copy.save l)

                             else
                                Html.text ""
                           ]
                    )

        Nothing ->
            Html.text ""
