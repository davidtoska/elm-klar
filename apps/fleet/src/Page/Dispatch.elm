module Page.Dispatch exposing (Env, failure, init, overlays, reload, relocalise, update, view)

{-| The dispatch board (screen 14). Board A moves a day's routes between statuses (a move is a status
change the server may refuse); board B places the day's unassigned orders on routes that can still
take work, one request per move, with an Undo in the toast. Both boards apply a move at once, keep
the columns from before and put them back with the server's message when the request is refused
(Klar's Kanban "saving a move on a server").
-}

import Api exposing (Failure)
import Api.Board as Board
import Api.Routes as Routes
import Context exposing (Context)
import Copy.Dispatch as Words
import Copy.Failure as Failure
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.ContextMenu as ContextMenu
import Klar.Drawer as Drawer
import Klar.Kanban as Kanban
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Dispatch.Columns as Columns
import Page.Dispatch.Lane as Lane
import Page.Dispatch.Types exposing (Action(..), Answer, Model, Msg(..), Section(..), dispatchPath)
import Page.Dispatch.View as View
import Time
import Ui
import Ui.DayControls as DayControls


{-| What Main knows: a seed for idempotency keys, the zone and clock and the depots the person
may change (none listed: all).
-}
type alias Env =
    { seed : String, zone : Time.Zone, now : Time.Posix, depotIds : List Int }


init : Env -> String -> Maybe Int -> ( Model, Cmd Msg )
init env date depot =
    let
        ( controls, controlsCmd ) =
            DayControls.init env date depot
    in
    ( { seed = env.seed
      , counter = 0
      , attempt = Nothing
      , date = date
      , wanted = depot
      , depotIds = env.depotIds
      , controls = controls
      , depots = Remote.Loading
      , depot = Select.init "dispatch-depot"
      , data = Remote.Loading
      , tabs = Tabs.init "dispatch-tabs" RoutesTab
      , routes = Lane.init "dispatch-routes"
      , orders = Lane.init "dispatch-orders"
      , menu = ContextMenu.init "dispatch-menu"
      , drawer = Drawer.init "dispatch-drawer"
      , opened = Nothing
      , toasts = Toast.init "dispatch-toasts"
      }
    , Cmd.batch [ Api.get "/api/depots" Api.depotsDecoder GotDepots, loadBoard date depot, Cmd.map ControlsMsg controlsCmd ]
    )


loadBoard : String -> Maybe Int -> Cmd Msg
loadBoard date depot =
    Api.get ("/api/board/" ++ date ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault ""))
        Board.decoder
        (GotBoard False)


{-| Kanban titles are fixed strings: on a language switch the columns are built again from the
board in the new language. A lane with a move in flight keeps its columns (the answer lands on them).
-}
relocalise : Context -> Model -> Model
relocalise ctx model =
    case Remote.toMaybe model.data of
        Nothing ->
            model

        Just board ->
            let
                rebuilt lane columns =
                    if lane.save == Remote.Loading || lane.pending /= Nothing then
                        lane

                    else
                        { lane | columns = columns, before = columns }
            in
            { model
                | routes = rebuilt model.routes (Columns.routeColumns ctx.locale board)
                , orders = rebuilt model.orders (Columns.orderColumns ctx.locale board)
            }


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotBoard _ (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        SavedRoute _ (Err f) ->
            Just f

        SavedOrder _ (Err f) ->
            Just f

        _ ->
            Nothing


currentDepot : Model -> Maybe Int
currentDepot model =
    case Select.value model.depot of
        Just d ->
            Just d

        Nothing ->
            model.wanted


{-| The answer carries the address to go to when a choice of the person changes the day or the depot.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update ctx msg model =
    case msg of
        ControlsMsg inner ->
            let
                ( controls, cmd, chosen ) =
                    DayControls.update inner model.controls
            in
            ( { model | controls = controls }, Cmd.map ControlsMsg cmd, Maybe.map (\day -> dispatchPath day (currentDepot model)) chosen )

        GoTo path ->
            ( model, Cmd.none, Just path )

        OpenOrder id ->
            ( model, Cmd.none, Just ("/orders/" ++ String.fromInt id) )

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner model.depot

                changed =
                    Select.value depot /= Select.value model.depot
            in
            ( { model | depot = depot }
            , Cmd.map DepotMsg cmd
            , if changed then
                Maybe.map (\d -> dispatchPath model.date (Just d)) (Select.value depot)

              else
                Nothing
            )

        _ ->
            let
                ( next, cmd ) =
                    step ctx msg model
            in
            ( next, cmd, Nothing )


step : Context -> Msg -> Model -> ( Model, Cmd Msg )
step ctx msg model =
    case msg of
        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotBoard silent result ->
            gotBoard ctx silent result model

        Reload ->
            ( { model | data = Remote.refresh model.data }, loadBoard model.date (currentDepot model) )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd )

        RoutesBoard inner ->
            let
                ( lane, cmd, started ) =
                    Lane.begin Columns.columnIds .id inner model.routes

                next =
                    { model | routes = lane }
            in
            case started of
                Just ( change, round ) ->
                    let
                        ( sent, request ) =
                            sendStatus next round change
                    in
                    ( sent, Cmd.batch [ Cmd.map RoutesBoard cmd, request ] )

                Nothing ->
                    ( next, Cmd.map RoutesBoard cmd )

        OrdersBoard inner ->
            let
                ( lane, cmd, started ) =
                    Lane.begin Columns.columnIds .id inner model.orders

                next =
                    { model | orders = lane }
            in
            case started of
                Just ( change, round ) ->
                    let
                        ( sent, request ) =
                            sendMove next round change
                    in
                    ( sent, Cmd.batch [ Cmd.map OrdersBoard cmd, request ] )

                Nothing ->
                    ( next, Cmd.map OrdersBoard cmd )

        RetryRoute _ ->
            let
                ( lane, started ) =
                    Lane.retry Columns.columnIds .id model.routes
            in
            case started of
                Just ( change, round ) ->
                    sendStatus { model | routes = lane } round change

                Nothing ->
                    ( { model | routes = lane }, Cmd.none )

        RetryOrder _ ->
            let
                ( lane, started ) =
                    Lane.retry Columns.columnIds .id model.orders
            in
            case started of
                Just ( change, round ) ->
                    sendMove { model | orders = lane } round change

                Nothing ->
                    ( { model | orders = lane }, Cmd.none )

        SavedRoute round result ->
            savedRoute ctx round (Result.mapError explain result) model

        SavedOrder round result ->
            savedOrder ctx round (Result.mapError explain result) model

        Undo action version ->
            sendUndo ctx action version model

        GotUndo action result ->
            gotUndo ctx action (Result.mapError explain result) model

        OpenCard id ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("dispatch-card-" ++ String.fromInt id) model.drawer
            in
            ( { model | drawer = drawer, opened = Just id }, Cmd.map DrawerMsg cmd )

        MenuMsg inner ->
            let
                ( menu, cmd ) =
                    ContextMenu.update inner model.menu
            in
            ( { model | menu = menu }, Cmd.map MenuMsg cmd )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        _ ->
            ( model, Cmd.none )



-- THE SERVER'S ANSWER


gotBoard : Context -> Bool -> Result Failure Board.Data -> Model -> ( Model, Cmd Msg )
gotBoard ctx silent result model =
    let
        data =
            Remote.settle model.data (Result.mapError Api.failureProblem result)
    in
    case result of
        Ok board ->
            let
                depot =
                    case Select.value model.depot of
                        Nothing ->
                            Select.setValue (Just board.depotId) model.depot

                        _ ->
                            model.depot

                routeColumns =
                    Columns.routeColumns ctx.locale board

                orderColumns =
                    Columns.orderColumns ctx.locale board

                -- a lane with a save in flight keeps its columns: the answer still has to land on them
                fresh lane columns =
                    if lane.save == Remote.Loading && silent then
                        lane

                    else
                        { lane | columns = columns, before = columns, pending = Nothing, save = Remote.NotAsked, problem = Nothing }
            in
            ( { model | data = data, depot = depot, routes = fresh model.routes routeColumns, orders = fresh model.orders orderColumns }
            , Cmd.batch
                [ Cmd.map RoutesBoard (Lane.refocus model.routes)
                , Cmd.map OrdersBoard (Lane.refocus model.orders)
                ]
            )

        Err _ ->
            ( { model | data = data }, Cmd.none )


savedRoute : Context -> Int -> Result Failure Int -> Model -> ( Model, Cmd Msg )
savedRoute ctx round result model =
    if round /= model.routes.round then
        ( model, Cmd.none )

    else
        let
            moved =
                model.routes.pending
                    |> Maybe.andThen
                        (\change ->
                            List.concatMap Kanban.cards model.routes.columns
                                |> List.filter (\r -> r.id == Kanban.cardId change)
                                |> List.head
                                |> Maybe.map (\r -> ( r, Kanban.target change ))
                        )

            copy =
                case ( result, moved ) of
                    ( Ok version, Just ( route, status ) ) ->
                        Just { route | status = status, version = version }

                    _ ->
                        Nothing

            ( lane, cmd ) =
                Lane.answer Columns.columnIds .id round (Result.map (always copy) result) model.routes

            next =
                { model | routes = lane }
        in
        case result of
            Ok _ ->
                ( next, Cmd.map RoutesBoard cmd )

            Err f ->
                refused ctx f next (Cmd.map RoutesBoard cmd)


savedOrder : Context -> Int -> Result Failure Answer -> Model -> ( Model, Cmd Msg )
savedOrder ctx round result model =
    if round /= model.orders.round then
        ( model, Cmd.none )

    else
        let
            action =
                Maybe.andThen (actionOf model) model.orders.pending

            ( lane, cmd ) =
                Lane.answer Columns.columnIds .id round (Result.map (always Nothing) result) model.orders

            next =
                { model | orders = lane }
        in
        case ( result, action ) of
            ( Ok answer, Just done ) ->
                let
                    ( toasts, toastCmd ) =
                        Toast.push
                            [ Toast.tone Theme.Success
                            , Toast.title (Words.word ctx.locale "savedTitle")
                            , Toast.message (doneText ctx model done answer)
                            , Toast.action (Words.word ctx.locale "undo") (Undo (inverse done) answer.version)
                            , Toast.settings ctx.settings
                            ]
                            next.toasts
                in
                ( { next | toasts = toasts, data = Remote.refresh next.data }
                , Cmd.batch [ Cmd.map OrdersBoard cmd, Cmd.map ToastMsg toastCmd, loadSilent next ]
                )

            ( Err f, _ ) ->
                refused ctx f next (Cmd.map OrdersBoard cmd)

            _ ->
                ( next, Cmd.map OrdersBoard cmd )


{-| A 422 names its reason in a field ("Order NF-1 is a delivery and route ... has left the depot"): that text, not
the general line, is what the person needs.
-}
explain : Failure -> Failure
explain f =
    case Dict.values f.fields of
        [] ->
            f

        texts ->
            { f | message = String.join " " texts }


{-| A refusal: the card is back where it was, the server's words in a toast, and a stale version
(a conflict) asks for the board again.
-}
refused : Context -> Failure -> Model -> Cmd Msg -> ( Model, Cmd Msg )
refused ctx f model cmd =
    let
        ( toasts, toastCmd ) =
            Toast.push
                [ Toast.tone Theme.Danger
                , Toast.title (Words.word ctx.locale "refusedTitle")
                , Toast.message (Failure.text ctx.locale f)
                , Toast.settings ctx.settings
                ]
                model.toasts
    in
    if f.code == "conflict" then
        ( { model | toasts = toasts, data = Remote.refresh model.data }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd, loadSilent model ] )

    else
        ( { model | toasts = toasts }, Cmd.batch [ cmd, Cmd.map ToastMsg toastCmd ] )


loadSilent : Model -> Cmd Msg
loadSilent model =
    Api.get ("/api/board/" ++ model.date ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) (currentDepot model) |> Maybe.withDefault ""))
        Board.decoder
        (GotBoard True)



-- REQUESTS


writeKey : Model -> String -> E.Value -> ( String, Model )
writeKey model name body =
    let
        fresh =
            model.seed ++ "-dispatch-" ++ name ++ "-" ++ String.fromInt model.counter

        ( key, attempt ) =
            Ui.attemptKey fresh model.attempt (E.encode 0 body)
    in
    ( key, { model | counter = model.counter + 1, attempt = attempt } )


routeVersion : Model -> Int -> Int
routeVersion model id =
    case Remote.toMaybe model.data of
        Just data ->
            case List.filter (\r -> r.id == id) data.open of
                r :: _ ->
                    r.version

                [] ->
                    Columns.routeOf data id |> Maybe.map .version |> Maybe.withDefault 0

        Nothing ->
            0


sendStatus : Model -> Int -> Kanban.Move Int String -> ( Model, Cmd Msg )
sendStatus model round change =
    let
        id =
            Kanban.cardId change

        body =
            Routes.statusBody (Kanban.target change) (versionOfCard model id)

        ( key, next ) =
            writeKey model "status" body
    in
    ( next
    , Api.send "POST" ("/api/routes/" ++ String.fromInt id ++ "/status") (Just key) (Just body) (D.field "version" D.int) (SavedRoute round)
    )


{-| The version the person saw: the card's own.
-}
versionOfCard : Model -> Int -> Int
versionOfCard model id =
    List.concatMap Kanban.cards model.routes.columns
        |> List.filter (\r -> r.id == id)
        |> List.head
        |> Maybe.map .version
        |> Maybe.withDefault 0


actionOf : Model -> Kanban.Move Int String -> Maybe Action
actionOf _ change =
    let
        order =
            Kanban.cardId change

        source =
            Kanban.source change

        target =
            Kanban.target change
    in
    case ( Columns.parseRoute source, Columns.parseRoute target ) of
        ( Nothing, Just to ) ->
            Just (Insert to order)

        ( Just from, Just to ) ->
            Just (Split from order to)

        ( Just from, Nothing ) ->
            Just (Remove from order)

        _ ->
            Nothing


inverse : Action -> Action
inverse action =
    case action of
        Insert route order ->
            Remove route order

        Remove route order ->
            Insert route order

        Split from order to ->
            Split to order from


requestOf : Model -> Maybe Int -> Action -> ( String, E.Value )
requestOf model known action =
    case action of
        Insert route order ->
            ( "/api/routes/" ++ String.fromInt route ++ "/stops/insert"
            , E.object [ ( "version", E.int (known |> Maybe.withDefault (routeVersion model route)) ), ( "orderId", E.int order ) ]
            )

        Remove route order ->
            ( "/api/routes/" ++ String.fromInt route ++ "/stops/remove"
            , E.object [ ( "version", E.int (known |> Maybe.withDefault (routeVersion model route)) ), ( "orderId", E.int order ) ]
            )

        Split from order to ->
            ( "/api/routes/" ++ String.fromInt from ++ "/split"
            , E.object [ ( "version", E.int (known |> Maybe.withDefault (routeVersion model from)) ), ( "orderIds", E.list E.int [ order ] ), ( "toRouteId", E.int to ) ]
            )


answerDecoder : Action -> D.Decoder Answer
answerDecoder action =
    case action of
        Insert _ _ ->
            D.map4 Answer (D.at [ "route", "version" ] D.int) (D.field "position" D.int) (D.field "addedMin" D.int) (D.field "lateStops" D.int)

        Split _ _ _ ->
            D.map (\v -> Answer v 0 0 0) (D.at [ "to", "version" ] D.int)

        Remove _ _ ->
            D.map (\v -> Answer v 0 0 0) (D.field "version" D.int)


sendMove : Model -> Int -> Kanban.Move Int String -> ( Model, Cmd Msg )
sendMove model round change =
    case actionOf model change of
        Just action ->
            let
                ( path, body ) =
                    requestOf model Nothing action

                ( key, next ) =
                    writeKey model "move" body
            in
            ( next, Api.send "POST" path (Just key) (Just body) (answerDecoder action) (SavedOrder round) )

        Nothing ->
            ( model, Cmd.none )


sendUndo : Context -> Action -> Int -> Model -> ( Model, Cmd Msg )
sendUndo _ action version model =
    let
        ( path, body ) =
            requestOf model (Just version) action

        ( key, next ) =
            writeKey model "undo" body
    in
    ( next, Api.send "POST" path (Just key) (Just body) (answerDecoder action) (GotUndo action) )


gotUndo : Context -> Action -> Result Failure Answer -> Model -> ( Model, Cmd Msg )
gotUndo ctx action result model =
    case result of
        Ok _ ->
            let
                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone Theme.Info
                        , Toast.message (Words.undoneMessage ctx.locale (orderNumber model (actionOrder action)))
                        , Toast.settings ctx.settings
                        ]
                        model.toasts
            in
            ( { model | toasts = toasts, data = Remote.refresh model.data }, Cmd.batch [ Cmd.map ToastMsg toastCmd, loadSilent model ] )

        Err f ->
            refused ctx f model Cmd.none


actionOrder : Action -> Int
actionOrder action =
    case action of
        Insert _ order ->
            order

        Remove _ order ->
            order

        Split _ order _ ->
            order


orderNumber : Model -> Int -> String
orderNumber model id =
    case Remote.toMaybe model.data of
        Just data ->
            (data.unassigned ++ List.concatMap .orders data.open)
                |> List.filter (\o -> o.id == id)
                |> List.head
                |> Maybe.map .number
                |> Maybe.withDefault ""

        Nothing ->
            ""


routeCode : Model -> Int -> String
routeCode model id =
    Remote.toMaybe model.data
        |> Maybe.andThen (\data -> List.filter (\r -> r.id == id) data.open |> List.head)
        |> Maybe.map .code
        |> Maybe.withDefault ""


doneText : Context -> Model -> Action -> Answer -> String
doneText ctx model action answer =
    case action of
        Insert route order ->
            Words.addedMessage ctx.locale (orderNumber model order) (routeCode model route) answer.position answer.addedMin answer.late

        Split _ order to ->
            Words.movedMessage ctx.locale (orderNumber model order) (routeCode model to)

        Remove route order ->
            Words.removedMessage ctx.locale (orderNumber model order) (routeCode model route)


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays =
    View.overlays


view : Context -> List String -> Model -> Html Msg
view =
    View.view
