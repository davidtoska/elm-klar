module Page.Sequence exposing (Model, Msg(..), Status(..), dirty, draft, failure, init, overlays, plan, poolRows, reload, update)

{-| The sequence editor of one route (plan screen 11, section 5.1): the stops in order, the crew,
and the plan the server computes for them after every change, before anything is saved.

Every change (a move, an added or removed stop, another driver or vehicle) is one step of a
`History`, so it can be undone; then the page asks `preview` for the plan of the new draft. Each
change counts a generation up, and an answer is drawn only if it answers the newest change
(`Sequence.accept`), so a slow answer never paints over a later one. Saving sends the crew first
(if it changed) and then the whole sequence, both with the version the page loaded; a 409 shows
"Load theirs" and "Save mine over theirs". The view is `Page.Sequence.View`.

-}

import Api exposing (Failure)
import Api.Routes as Routes exposing (Day, Detail, Plan)
import Context exposing (Context)
import Copy.Sequence as Words
import Json.Encode as E
import Klar
import Klar.History as History exposing (History)
import Klar.Ids as Ids
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Sortable as Sortable
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import Sequence exposing (Draft, Item)
import Ui
import Ui.Proposal as Proposal


type Status
    = Idle
    | Saving
    | Conflict
    | Failed Failure
    | Publishing
    | PublishFailed Failure


type alias Model =
    { id : Int
    , route : Remote Detail
    , day : Remote Day
    , history : History () Draft
    , plan : Remote Plan
    , generation : Int
    , sortable : Sortable.State Int
    , split : Splitter.State
    , pool : Table.State Int
    , driver : Select.State Int
    , vehicle : Select.State Int
    , status : Status
    , overwrite : Bool
    , toasts : Toast.State Msg
    , seed : String
    , counter : Int
    , attempt : Ui.Attempt
    , proposal : Proposal.Model
    }


type Msg
    = GotRoute (Result Failure Detail)
    | GotDay (Result Failure Day)
    | GotPlan Int (Result Failure Plan)
    | Reload
    | SortableMsg Sortable.Msg
    | SplitMsg Splitter.Msg
    | PoolMsg Table.Msg
    | DriverMsg (Select.Msg Int)
    | VehicleMsg (Select.Msg Int)
    | Add Int
    | Remove Int
    | Undo
    | Redo
    | Save
    | SavedCrew (Result Failure Detail)
    | Saved (Result Failure Detail)
    | LoadTheirs
    | SaveOver
    | Publish
    | Published (Result Failure Detail)
    | ToastMsg Toast.Msg
    | Propose
    | ProposalMsg Proposal.Msg
    | AcceptProposal
    | CancelProposal
    | Focused


init : String -> Int -> ( Model, Cmd Msg )
init seed id =
    ( { id = id
      , route = Remote.Loading
      , day = Remote.NotAsked
      , history = History.init { items = [], driver = Nothing, vehicle = Nothing }
      , plan = Remote.Loading
      , generation = 0
      , sortable = Sortable.init "sequence-stops"
      , split = Splitter.init "sequence-split" [ Splitter.percent 55, Splitter.percent 45 ]
      , pool = Table.init "sequence-pool"
      , driver = Select.init "sequence-driver"
      , vehicle = Select.init "sequence-vehicle"
      , status = Idle
      , overwrite = False
      , toasts = Toast.init "sequence-toasts"
      , seed = seed
      , counter = 0
      , attempt = Nothing
      , proposal = Proposal.init "sequence-proposal"
      }
    , loadRoute id
    )


loadRoute : Int -> Cmd Msg
loadRoute id =
    Api.get ("/api/routes/" ++ String.fromInt id) Routes.decoder GotRoute


loadDay : Detail -> Cmd Msg
loadDay detail =
    Api.get ("/api/plan/" ++ detail.route.plannedOn ++ "?depot=" ++ String.fromInt detail.route.depotId) Routes.dayDecoder GotDay


reload : Msg
reload =
    Reload


draft : Model -> Draft
draft model =
    History.present model.history


plan : Model -> Remote Plan
plan model =
    model.plan


{-| Unsaved changes: the draft differs from what was loaded or last saved.
-}
dirty : Model -> Bool
dirty model =
    not (History.isAtSavedPoint model.history)


{-| A reply's failure, so that Main ends the session on a 401.
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotRoute (Err f) ->
            Just f

        GotDay (Err f) ->
            Just f

        Saved (Err f) ->
            Just f

        SavedCrew (Err f) ->
            Just f

        ProposalMsg inner ->
            Proposal.failure inner

        _ ->
            Nothing


{-| The orders that can be added: the day's unplanned orders and the route's own pending stops that
the draft has taken off, without those that are on the draft now.
-}
poolRows : Model -> List Item
poolRows model =
    let
        onDraft =
            Sequence.orderIds (draft model)

        stored =
            Remote.toMaybe model.route |> Maybe.map (Sequence.draftOf >> .items) |> Maybe.withDefault []

        unplanned =
            Remote.toMaybe model.day |> Maybe.map (.unplanned >> List.map Sequence.fromOrder) |> Maybe.withDefault []
    in
    (List.filter (not << .recorded) stored ++ unplanned)
        |> List.filter (\i -> not (List.member i.orderId onDraft))


ids : Ids.Ids Int
ids =
    Ids.int



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotRoute result ->
            case result of
                Ok detail ->
                    if model.overwrite then
                        -- "Save mine over theirs": the draft stays, the version is theirs
                        save { model | route = Remote.Loaded detail, overwrite = False }

                    else
                        ( loaded detail model, loadDay detail )

                Err f ->
                    ( { model | route = Remote.settle model.route (Err (Api.failureProblem f)), overwrite = False, status = Idle }, Cmd.none )

        GotDay result ->
            ( { model | day = Remote.settle model.day (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotPlan generation result ->
            if Sequence.accept { answer = generation, newest = model.generation } then
                ( { model | plan = Remote.settle model.plan (Result.mapError Api.failureProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        Reload ->
            ( { model | route = Remote.refresh model.route, status = Idle }, loadRoute model.id )

        SortableMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable

                before =
                    draft model

                items =
                    Sortable.reorder ids .orderId model.sortable sortable before.items

                moved =
                    List.map2 Tuple.pair before.items items
                        |> List.filter (\( a, b ) -> a.orderId /= b.orderId)
                        |> List.head
                        |> Maybe.map (Tuple.second >> .number)
                        |> Maybe.withDefault ""

                ( next, previewCmd ) =
                    if items == before.items then
                        ( { model | sortable = sortable }, Cmd.none )

                    else
                        change ctx (Words.stepLabel ctx.locale "move" moved) { before | items = items } { model | sortable = sortable }
            in
            ( next, Cmd.batch [ Cmd.map SortableMsg cmd, previewCmd ] )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd )

        PoolMsg inner ->
            let
                ( pool, cmd ) =
                    Table.update inner model.pool
            in
            ( { model | pool = pool }, Cmd.map PoolMsg cmd )

        DriverMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.driver

                before =
                    draft model
            in
            if Select.value select /= before.driver then
                change ctx (Words.stepLabel ctx.locale "driver" "") { before | driver = Select.value select } { model | driver = select }
                    |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map DriverMsg cmd ])

            else
                ( { model | driver = select }, Cmd.map DriverMsg cmd )

        VehicleMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.vehicle

                before =
                    draft model
            in
            if Select.value select /= before.vehicle then
                change ctx (Words.stepLabel ctx.locale "vehicle" "") { before | vehicle = Select.value select } { model | vehicle = select }
                    |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map VehicleMsg cmd ])

            else
                ( { model | vehicle = select }, Cmd.map VehicleMsg cmd )

        Add orderId ->
            case List.filter (\i -> i.orderId == orderId) (poolRows model) of
                item :: _ ->
                    let
                        before =
                            draft model
                    in
                    change ctx (Words.stepLabel ctx.locale "add" item.number) { before | items = before.items ++ [ item ] } model
                        |> focusing (poolRows model |> Sequence.neighbour orderId |> Maybe.map (\i -> "add-" ++ i.number))

                [] ->
                    ( model, Cmd.none )

        Remove orderId ->
            let
                before =
                    draft model

                number =
                    List.filter (\i -> i.orderId == orderId) before.items |> List.head |> Maybe.map .number |> Maybe.withDefault ""
            in
            change ctx (Words.stepLabel ctx.locale "remove" number) { before | items = List.filter (\i -> i.orderId /= orderId || i.recorded) before.items } model
                |> focusing (List.filter (not << .recorded) before.items |> Sequence.neighbour orderId |> Maybe.map (\i -> "remove-" ++ i.number))

        Undo ->
            travel (History.undo model.history) model

        Redo ->
            travel (History.redo model.history) model

        Save ->
            if model.status == Saving || model.status == Publishing || not (dirty model) then
                ( model, Cmd.none )

            else
                save model

        SavedCrew result ->
            case result of
                Ok detail ->
                    sendStops { model | route = Remote.Loaded detail, attempt = Nothing } detail.route.version

                Err f ->
                    answered f model

        Saved result ->
            case result of
                Ok detail ->
                    let
                        ( toasts, toastCmd ) =
                            push ctx Theme.Success (Words.saved ctx.locale detail.route.code) model.toasts

                        fresh =
                            Sequence.draftOf detail
                    in
                    ( { model
                        | route = Remote.Loaded detail
                        , history = History.markSavedAs fresh model.history
                        , plan = Remote.Loaded detail.plan
                        , generation = model.generation + 1
                        , status = Idle
                        , attempt = Nothing
                        , toasts = toasts
                      }
                    , Cmd.batch [ Cmd.map ToastMsg toastCmd, loadDay detail ]
                    )

                Err f ->
                    answered f model

        LoadTheirs ->
            ( { model | status = Idle, overwrite = False }, loadRoute model.id ) |> focusing Nothing

        SaveOver ->
            ( { model | status = Saving, overwrite = True }, loadRoute model.id ) |> focusing Nothing

        Focused ->
            ( model, Cmd.none )

        Publish ->
            case Remote.toMaybe model.route of
                Just detail ->
                    if model.status == Saving || model.status == Publishing then
                        ( model, Cmd.none )

                    else
                        let
                            body =
                                Routes.statusBody "published" detail.route.version

                            ( key, attempt ) =
                                Ui.attemptKey (freshKey model) model.attempt (E.encode 0 body)
                        in
                        ( { model | status = Publishing, attempt = attempt, counter = model.counter + 1 }
                        , Api.send "POST" ("/api/routes/" ++ String.fromInt model.id ++ "/status") (Just key) (Just body) Routes.decoder Published
                        )

                Nothing ->
                    ( model, Cmd.none )

        Published result ->
            case result of
                Ok detail ->
                    let
                        ( toasts, toastCmd ) =
                            push ctx Theme.Success (Words.word ctx.locale "published") model.toasts
                    in
                    ( { model | route = Remote.Loaded detail, status = Idle, attempt = Nothing, toasts = toasts }, Cmd.map ToastMsg toastCmd )

                Err f ->
                    ( { model | status = PublishFailed f, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        Propose ->
            let
                ( proposal, cmd ) =
                    Proposal.open "sequence-propose" model.id model.proposal
            in
            ( { model | proposal = proposal }, Cmd.map ProposalMsg cmd )

        ProposalMsg inner ->
            let
                ( proposal, cmd ) =
                    Proposal.update inner model.proposal
            in
            ( { model | proposal = proposal }, Cmd.map ProposalMsg cmd )

        CancelProposal ->
            closeProposal model

        AcceptProposal ->
            case Proposal.orderIds model.proposal of
                Just wanted ->
                    let
                        before =
                            draft model

                        items =
                            List.filterMap (\id -> List.filter (\i -> i.orderId == id) before.items |> List.head) wanted

                        ( closed, closeCmd ) =
                            closeProposal model

                        ( next, previewCmd ) =
                            if List.length items == List.length before.items && items /= before.items then
                                change ctx (Words.stepLabel ctx.locale "propose" "") { before | items = items } closed

                            else
                                ( closed, Cmd.none )
                    in
                    ( next, Cmd.batch [ closeCmd, previewCmd ] )

                Nothing ->
                    ( model, Cmd.none )


{-| The button that was pressed goes away with its row or its notice: the focus goes to the same button of the
row beside it, else to Save.
-}
focusing : Maybe String -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
focusing target =
    Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus (Maybe.withDefault "sequence-save" target) Focused ])


closeProposal : Model -> ( Model, Cmd Msg )
closeProposal model =
    let
        ( proposal, cmd ) =
            Proposal.close model.proposal
    in
    ( { model | proposal = proposal }, Cmd.map ProposalMsg cmd )


{-| A route was loaded (first time, or "Load theirs"): the draft starts from it.
-}
loaded : Detail -> Model -> Model
loaded detail model =
    let
        fresh =
            Sequence.draftOf detail
    in
    { model
        | route = Remote.Loaded detail
        , history = History.reset fresh model.history
        , plan = Remote.Loaded detail.plan
        , generation = model.generation + 1
        , driver = Select.setValue fresh.driver model.driver
        , vehicle = Select.setValue fresh.vehicle model.vehicle
        , day = Remote.refresh model.day
        , status = Idle
    }


{-| One change of the draft: a step of the history, and a preview of the new draft.
-}
change : Context -> String -> Draft -> Model -> ( Model, Cmd Msg )
change _ label next model =
    preview { model | history = History.record [ History.label label ] next model.history }


{-| Undo or redo: the selects follow the draft, and the plan is asked for again.
-}
travel : History () Draft -> Model -> ( Model, Cmd Msg )
travel history model =
    let
        present =
            History.present history
    in
    preview
        { model
            | history = history
            , driver = Select.setValue present.driver model.driver
            , vehicle = Select.setValue present.vehicle model.vehicle
        }


preview : Model -> ( Model, Cmd Msg )
preview model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, plan = Remote.refresh model.plan }
    , Api.get (Sequence.previewPath model.id (draft model)) Routes.planDecoder (GotPlan generation)
    )


freshKey : Model -> String
freshKey model =
    model.seed ++ "-sequence-" ++ String.fromInt model.counter


{-| Save: the crew first when it changed (`PUT /api/routes/{id}`), then the sequence
(`PUT /api/routes/{id}/stops`), each with the version the page holds.
-}
save : Model -> ( Model, Cmd Msg )
save model =
    case Remote.toMaybe model.route of
        Just detail ->
            let
                present =
                    draft model
            in
            if present.driver /= detail.route.driverId || present.vehicle /= detail.route.vehicleId then
                let
                    crew value =
                        Maybe.map E.int value |> Maybe.withDefault E.null

                    body =
                        E.object
                            [ ( "version", E.int detail.route.version )
                            , ( "driverId", crew present.driver )
                            , ( "vehicleId", crew present.vehicle )
                            ]

                    ( key, attempt ) =
                        Ui.attemptKey (freshKey model) model.attempt (E.encode 0 body)
                in
                ( { model | status = Saving, attempt = attempt, counter = model.counter + 1 }
                , Api.send "PUT" ("/api/routes/" ++ String.fromInt model.id) (Just key) (Just body) Routes.decoder SavedCrew
                )

            else
                sendStops model detail.route.version

        Nothing ->
            ( model, Cmd.none )


sendStops : Model -> Int -> ( Model, Cmd Msg )
sendStops model version =
    let
        body =
            E.object
                [ ( "version", E.int version )
                , ( "orderIds", E.list E.int (Sequence.orderIds (draft model)) )
                ]

        ( key, attempt ) =
            Ui.attemptKey (freshKey model) model.attempt (E.encode 0 body)
    in
    ( { model | status = Saving, attempt = attempt, counter = model.counter + 1 }
    , Api.send "PUT" ("/api/routes/" ++ String.fromInt model.id ++ "/stops") (Just key) (Just body) Routes.decoder Saved
    )


answered : Failure -> Model -> ( Model, Cmd Msg )
answered f model =
    let
        status =
            if f.status == 409 && f.code == "conflict" then
                Conflict

            else
                Failed f
    in
    ( { model | status = status, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )


push : Context -> Theme.Tone -> String -> Toast.State Msg -> ( Toast.State Msg, Cmd Toast.Msg )
push ctx tone text toasts =
    Toast.push [ Toast.tone tone, Toast.message text, Toast.settings ctx.settings ] toasts


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        nameOf id =
            List.filter (\item -> item.orderId == id) (draft model).items |> List.head |> Maybe.map (\item -> ( item.customer, item.city ))
    in
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , Proposal.view ctx { toMsg = ProposalMsg, onAccept = AcceptProposal, onCancel = CancelProposal, nameOf = nameOf } model.proposal
    ]
