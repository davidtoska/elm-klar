module Page.RouteBoard exposing (Model, Msg, failure, init, update, view)

{-| The route board: one day and one depot, a Kanban column per route status. A card
move is a request: the server changes the status, checks the version the card was
read with and answers 409 when the route changed or the move is not allowed.
-}

import Api exposing (Depot, Failure, RouteSummary)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Ui exposing (Ctx)


type alias Pending =
    { id : Int, target : String }


type alias Model =
    { depots : Remote (List Depot)
    , depot : Select.State Int
    , day : DatePicker.State
    , routes : Remote (List RouteSummary)
    , ticket : Int
    , board : Kanban.State
    , pending : Maybe Pending
    , save : Remote ()
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    }


type Msg
    = GotDepots (Result Failure (List Depot))
    | GotRoutes Int (Result Failure (List RouteSummary))
    | DepotMsg (Select.Msg Int)
    | DayMsg DatePicker.Msg
    | BoardMsg Kanban.Msg
    | Moved Int (Result Failure RouteSummary)
    | RetryMove Int
    | Reload
    | OpenRoute Int


statuses : List String
statuses =
    [ "draft", "planned", "dispatched", "in_progress", "completed" ]


init : Ctx -> ( Model, Cmd Msg )
init ctx =
    ( { depots = Remote.Loading
      , depot = Select.init "board-depot"
      , day = DatePicker.init "board-day" |> DatePicker.setValue (Settings.today ctx.settings)
      , routes = Remote.NotAsked
      , ticket = 0
      , board = Kanban.init "route-board"
      , pending = Nothing
      , save = Remote.NotAsked
      , problem = Nothing
      , attempt = Nothing
      }
    , Api.get "/api/depots" Api.depotsDecoder GotDepots
    )


{-| Ask for the routes of the chosen day and depot; nothing is asked until both are chosen.
-}
loadRoutes : Model -> ( Model, Cmd Msg )
loadRoutes model =
    case ( DatePicker.value model.day, Select.value model.depot ) of
        ( Just day, Just depot ) ->
            let
                ticket =
                    model.ticket + 1
            in
            ( { model | ticket = ticket, routes = Remote.refresh model.routes }
            , Api.get
                ("/api/routes?size=200&sort=code&day=" ++ Date.toIso day ++ "&depot=" ++ String.fromInt depot)
                (Api.itemsDecoder Api.routeSummaryDecoder)
                (GotRoutes ticket)
            )

        _ ->
            ( { model | ticket = model.ticket + 1, routes = Remote.NotAsked }, Cmd.none )


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotDepots result ->
            let
                settled =
                    { model | depots = Remote.settle model.depots (Result.mapError Api.failureProblem result) }
            in
            case ( result, Select.value model.depot ) of
                ( Ok (first :: _), Nothing ) ->
                    loadRoutes { settled | depot = Select.setValue (Just first.id) settled.depot }

                _ ->
                    ( settled, Cmd.none )

        GotRoutes ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | routes = Remote.settle model.routes (Result.mapError Api.failureProblem result) }, Cmd.none )

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner model.depot

                next =
                    { model | depot = depot, pending = Nothing, save = Remote.NotAsked, problem = Nothing }

                ( loaded, load ) =
                    if Select.value depot /= Select.value model.depot then
                        loadRoutes next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map DepotMsg cmd, load ] )

        DayMsg inner ->
            let
                ( day, cmd ) =
                    DatePicker.update inner model.day

                next =
                    { model | day = day, pending = Nothing, save = Remote.NotAsked, problem = Nothing }

                ( loaded, load ) =
                    if DatePicker.value day /= DatePicker.value model.day then
                        loadRoutes next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map DayMsg cmd, load ] )

        BoardMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.board

                next =
                    { model | board = board }

                boardCmd =
                    Cmd.map BoardMsg cmd
            in
            case Kanban.move Ids.int Ids.string model.board board of
                Just change ->
                    if Kanban.source change == Kanban.target change then
                        ( next, boardCmd )

                    else
                        let
                            ( sent, send ) =
                                sendMove ctx { id = Kanban.cardId change, target = Kanban.target change } next
                        in
                        ( sent, Cmd.batch [ boardCmd, send ] )

                Nothing ->
                    ( next, boardCmd )

        Moved id (Ok route) ->
            ( { model
                | routes =
                    Remote.map
                        (List.map
                            (\r ->
                                if r.id == id then
                                    route

                                else
                                    r
                            )
                        )
                        model.routes
                , save = Remote.Loaded ()
                , pending = Nothing
                , problem = Nothing
                , attempt = Nothing
              }
            , Cmd.map BoardMsg (Kanban.focusCard Ids.int id model.board)
            )

        Moved _ (Err f) ->
            let
                failed =
                    { model
                        | save = Remote.Failed (Api.failureProblem f)
                        , problem = Just f
                        , attempt = Ui.attemptAnswered (Just f) model.attempt
                    }
            in
            if f.status == 409 then
                -- the board is stale or the move is not allowed: show the truth again
                loadRoutes failed

            else
                ( failed, Cmd.none )

        RetryMove id ->
            case model.pending of
                Just pending ->
                    if pending.id == id then
                        sendMove ctx pending model

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        Reload ->
            let
                ( depots, depotCmd ) =
                    if Remote.isLoaded model.depots then
                        ( model.depots, Cmd.none )

                    else
                        ( Remote.refresh model.depots, Api.get "/api/depots" Api.depotsDecoder GotDepots )

                ( loaded, load ) =
                    loadRoutes { model | depots = depots, pending = Nothing, save = Remote.NotAsked, problem = Nothing }
            in
            ( loaded, Cmd.batch [ depotCmd, load ] )

        OpenRoute id ->
            ( model, Nav.pushUrl ctx.navKey ("/routes/" ++ String.fromInt id) )


sendMove : Ctx -> Pending -> Model -> ( Model, Cmd Msg )
sendMove ctx pending model =
    case Remote.toMaybe model.routes |> Maybe.andThen (List.filter (\r -> r.id == pending.id) >> List.head) of
        Nothing ->
            ( model, Cmd.none )

        Just route ->
            let
                body =
                    E.object [ ( "status", E.string pending.target ), ( "version", E.int route.version ) ]

                ( key, remembered ) =
                    Ui.attemptKey ctx model.attempt (E.encode 0 body ++ String.fromInt pending.id)
            in
            ( { model | pending = Just pending, save = Remote.Loading, problem = Nothing, attempt = remembered }
            , Api.send "PUT" ("/api/routes/" ++ String.fromInt pending.id ++ "/status") (Just key) (Just body) Api.routeSummaryDecoder (Moved pending.id)
            )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDepots (Err f) ->
            Just f

        GotRoutes _ (Err f) ->
            Just f

        Moved _ (Err f) ->
            Just f

        _ ->
            Nothing


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        columns =
            Remote.map
                (\routes ->
                    List.map
                        (\status -> Kanban.column status (Copy.status locale status) (List.filter (\r -> r.status == status) routes))
                        statuses
                )
                model.routes

        depotOptions =
            Remote.map (List.map (\d -> Select.option d.id (d.name ++ " (" ++ d.code ++ ")"))) model.depots
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t RouteBoardTitle)
            , PageHeader.subtitle (t BoardHint)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh) ]
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ DatePicker.view DayMsg [ DatePicker.label (t DayLabel), DatePicker.settings s, DatePicker.required ] model.day
            , Select.view DepotMsg
                [ Select.label (t Copy.Depot)
                , Select.remote depotOptions
                , Select.onRetry Reload
                , Select.settings s
                ]
                model.depot
            ]
        , case model.problem of
            Just f ->
                Alert.view
                    [ Alert.tone Theme.Danger, Alert.polite, Alert.title (t MoveFailed), Alert.settings s ]
                    (f.message
                        ++ (if f.status == 409 then
                                " " ++ t MoveConflictHint

                            else
                                ""
                           )
                    )

            Nothing ->
                Html.text ""
        , case ( model.routes, DatePicker.value model.day ) of
            ( Remote.NotAsked, _ ) ->
                EmptyState.view [ EmptyState.title (t ChooseDay), EmptyState.settings s ]

            ( Remote.Loaded [], _ ) ->
                EmptyState.view [ EmptyState.title (t NoRoutesForDay), EmptyState.settings s ]

            _ ->
                Kanban.view BoardMsg
                    [ Kanban.onOpen OpenRoute
                    , Kanban.onRetry Reload
                    , Kanban.headingLevel 2
                    , Kanban.saves
                        (\id ->
                            if Maybe.map .id model.pending == Just id then
                                model.save

                            else
                                Remote.NotAsked
                        )
                    , Kanban.onRetrySave RetryMove
                    , Kanban.settings s
                    ]
                    { label = t RouteBoardTitle
                    , columns = columns
                    , columnIds = Ids.string
                    , cardIds = Ids.int
                    , cardId = .id
                    , title = .code
                    , content = card ctx
                    }
                    model.board
        ]


card : Ctx -> RouteSummary -> Html Msg
card ctx route =
    let
        s =
            ctx.settings

        t =
            Ui.t s
    in
    Layout.stack [ Layout.gap 1 ]
        [ Text.caption (route.driverName ++ " · " ++ route.plate)
        , Text.caption (t Stops ++ ": " ++ String.fromInt route.doneStops ++ " / " ++ String.fromInt route.stops)
        , Text.caption (Ui.kg s route.loadKg ++ " / " ++ Ui.kg s route.capacityKg)
        ]
