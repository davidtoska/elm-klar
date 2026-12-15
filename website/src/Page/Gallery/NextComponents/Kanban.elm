module Page.Gallery.NextComponents.Kanban exposing (Model, Msg, init, subscriptions, update, view)

{-| A transport-neutral dispatch board, with a full stage and an empty destination.
-}

import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))
import Process
import Showcase.Config as Config
import Showcase.Options as Options
import Task
import Time


type OrderId
    = OrderId Int


type Stage
    = Waiting
    | Picking
    | Dispatched


type alias Order =
    { id : OrderId, number : String, customer : String, summary : String }


type Mode
    = Data
    | Loading
    | Failure
    | Refreshing
    | Stale
    | Empty


orderIds : Ids OrderId
orderIds =
    Ids.make { toKey = \(OrderId value) -> String.fromInt value, fromKey = String.toInt >> Maybe.map OrderId }


stageIds : Ids Stage
stageIds =
    Ids.list
        (\stage ->
            case stage of
                Waiting ->
                    "waiting"

                Picking ->
                    "picking"

                Dispatched ->
                    "dispatched"
        )
        [ Waiting, Picking, Dispatched ]


type alias Model =
    { board : Kanban.State
    , columns : List (Kanban.Column Stage Order)
    , mode : Mode
    , issue : Maybe Kanban.Problem
    , lastMove : Maybe String
    , opened : Maybe OrderId
    , lazyBoard : Kanban.State
    , lazyWaiting : List Order
    , lazyPicking : List Order
    , lazyDispatched : List Order
    , lazyMode : ColumnMode
    , lazyIssue : Maybe Kanban.Problem
    , loads : Int
    , refuse : Bool

    -- the person is a lead: a move into a full stage is allowed (allowOverLimit)
    , lead : Bool
    , before : List (Kanban.Column Stage Order)
    , pending : Maybe (Kanban.Move OrderId Stage)
    , moveSave : Remote ()
    , saveRound : Int
    }


{-| The state of the Dispatched column on the board whose columns load on their own.
-}
type ColumnMode
    = ColumnLoaded
    | ColumnLoading
    | ColumnFailed
    | ColumnEmpty
    | ColumnRefreshing
    | ColumnOld


type Msg
    = BoardMsg Kanban.Msg
    | Mode Mode
    | Reset
    | ManyOrders
    | Retry
    | Open OrderId
    | LazyMsg Kanban.Msg
    | LazyMode ColumnMode
    | LoadColumn Stage
    | ColumnArrived Int
    | Refuse Bool
    | Lead Bool
    | SaveAnswered Int
    | RetryMove OrderId
    | NoOp


initialColumns : List (Kanban.Column Stage Order)
initialColumns =
    [ Kanban.column Waiting
        "Waiting"
        [ { id = OrderId 1042, number = "ORD-1042", customer = "Northline Tools", summary = "3 lines · Bergen" }
        , { id = OrderId 1043, number = "ORD-1043", customer = "Fjord Supply", summary = "12 lines · Oslo" }
        , { id = OrderId 1044, number = "ORD-1044", customer = "Harbour Workshop", summary = "2 lines · Trondheim" }
        ]
    , let
        col =
            Kanban.column Picking
                "Picking"
                [ { id = OrderId 1045, number = "ORD-1045", customer = "Coastal Goods", summary = "8 lines · Stavanger" } ]
      in
      Kanban.limit 1 |> Maybe.map (\maximum -> Kanban.withLimit maximum col) |> Maybe.withDefault col
    , Kanban.column Dispatched "Dispatched" []
    ]


{-| A dense board: 140 waiting orders (more than two pages of 50) and a finished stage
that starts collapsed.
-}
manyColumns : List (Kanban.Column Stage Order)
manyColumns =
    let
        order n =
            { id = OrderId n, number = "ORD-" ++ String.fromInt n, customer = "Customer " ++ String.fromInt (modBy 17 n + 1), summary = String.fromInt (modBy 9 n + 1) ++ " lines" }
    in
    [ Kanban.column Waiting "Waiting" (List.map order (List.range 2001 2140))
    , Kanban.column Picking "Picking" (List.map order (List.range 2141 2146))
    , Kanban.column Dispatched "Dispatched" (List.map order (List.range 2147 2210))
    ]


{-| The orders Dispatched holds "on the server": what it shows once it has loaded.
-}
dispatchedOrders : List Order
dispatchedOrders =
    [ { id = OrderId 3101, number = "ORD-3101", customer = "Northline Tools", summary = "4 lines · Bergen" }
    , { id = OrderId 3102, number = "ORD-3102", customer = "Fjord Supply", summary = "1 line · Oslo" }
    ]


{-| The Remote of Dispatched in the chosen state, around the orders it holds.
-}
dispatchedRemote : Model -> Remote (List Order)
dispatchedRemote model =
    let
        problem =
            Remote.problem Remote.network
    in
    case model.lazyMode of
        ColumnLoading ->
            Remote.Loading

        ColumnFailed ->
            Remote.Failed problem

        ColumnRefreshing ->
            Remote.refresh (Remote.Loaded model.lazyDispatched)

        ColumnOld ->
            Remote.refreshWith (Remote.Loaded model.lazyDispatched) (Err problem) (Time.millisToPosix 0)

        _ ->
            Remote.Loaded model.lazyDispatched


{-| Waiting and Picking are loaded; Dispatched loads on its own. Built from the model in
every view, so moves are kept whatever state Dispatched is in.
-}
lazyColumns : Model -> List (Kanban.Column Stage Order)
lazyColumns model =
    [ Kanban.column Waiting "Waiting" model.lazyWaiting
    , Kanban.column Picking "Picking" model.lazyPicking
    , Kanban.remoteColumn Dispatched "Dispatched" (dispatchedRemote model)
    ]


init : ( Model, Cmd Msg )
init =
    ( { board = Kanban.init "dispatch-board"
      , columns = initialColumns
      , mode = Data
      , issue = Nothing
      , lastMove = Nothing
      , opened = Nothing
      , lazyBoard = Kanban.init "lazy-dispatch-board"
      , lazyWaiting =
            [ { id = OrderId 3001, number = "ORD-3001", customer = "Coastal Goods", summary = "6 lines · Stavanger" }
            , { id = OrderId 3002, number = "ORD-3002", customer = "Harbour Workshop", summary = "2 lines · Trondheim" }
            ]
      , lazyPicking = [ { id = OrderId 3050, number = "ORD-3050", customer = "Fjord Supply", summary = "9 lines · Oslo" } ]
      , lazyDispatched = dispatchedOrders
      , lazyMode = ColumnLoading
      , lazyIssue = Nothing
      , loads = 0
      , refuse = False
      , lead = False
      , before = initialColumns
      , pending = Nothing
      , moveSave = Remote.NotAsked
      , saveRound = 0
      }
    , Process.sleep 2500 |> Task.perform (\_ -> ColumnArrived 0)
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        BoardMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.board
            in
            case ( model.mode, Kanban.move orderIds stageIds model.board board ) of
                ( Data, Just change ) ->
                    case Kanban.applyMove orderIds stageIds .id change model.columns of
                        Ok columns ->
                            -- Optimistic: the card moves at once and the "server" answers later;
                            -- the board marks the card saving, then saved or not saved.
                            ( { model
                                | board = board
                                , columns = columns
                                , issue = Nothing
                                , lastMove = Just ("Moved order " ++ Ids.toKey orderIds (Kanban.cardId change) ++ " to " ++ Ids.toKey stageIds (Kanban.target change) ++ ", position " ++ String.fromInt (Kanban.position change + 1))
                                , before = model.columns
                                , pending = Just change
                                , moveSave = Remote.Loading
                                , saveRound = model.saveRound + 1
                              }
                            , Cmd.batch [ Cmd.map BoardMsg cmd, answerLater (model.saveRound + 1) ]
                            )

                        Err issue ->
                            ( { model | board = board, issue = Just issue }, Cmd.map BoardMsg cmd )

                _ ->
                    ( { model | board = board }, Cmd.map BoardMsg cmd )

        Mode mode ->
            ( { model | mode = mode }, Cmd.none )

        Reset ->
            init

        ManyOrders ->
            ( { model
                | board = Kanban.init "dispatch-board" |> Kanban.setCollapsedIds stageIds [ Dispatched ]
                , columns = manyColumns
                , mode = Data
                , issue = Nothing
                , lastMove = Nothing
                , pending = Nothing
                , moveSave = Remote.NotAsked
                , saveRound = model.saveRound + 1
              }
            , Cmd.none
            )

        Retry ->
            ( { model | mode = Data }, Klar.focus "dispatch-board" NoOp )

        Open orderId ->
            ( { model | opened = Just orderId }, Cmd.none )

        LazyMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.lazyBoard
            in
            case Kanban.move orderIds stageIds model.lazyBoard board of
                Just change ->
                    case Kanban.applyMove orderIds stageIds .id change (lazyColumns model) of
                        Ok columns ->
                            let
                                cardsOf index =
                                    columns |> List.drop index |> List.head |> Maybe.map Kanban.cards |> Maybe.withDefault []
                            in
                            -- A move only touches columns that have their cards, so reading
                            -- them back is safe; Dispatched keeps its own list while not loaded.
                            ( { model
                                | lazyBoard = board
                                , lazyWaiting = cardsOf 0
                                , lazyPicking = cardsOf 1
                                , lazyDispatched =
                                    if Remote.toMaybe (dispatchedRemote model) == Nothing then
                                        model.lazyDispatched

                                    else
                                        cardsOf 2
                                , lazyIssue = Nothing
                              }
                            , Cmd.map LazyMsg cmd
                            )

                        Err issue ->
                            ( { model | lazyBoard = board, lazyIssue = Just issue }, Cmd.map LazyMsg cmd )

                Nothing ->
                    ( { model | lazyBoard = board }, Cmd.map LazyMsg cmd )

        LazyMode mode ->
            ( { model
                | lazyMode = mode
                , lazyDispatched =
                    if mode == ColumnEmpty then
                        []

                    else if List.isEmpty model.lazyDispatched then
                        dispatchedOrders

                    else
                        model.lazyDispatched
                , lazyIssue = Nothing
                , loads = model.loads + 1
              }
            , Cmd.none
            )

        LoadColumn _ ->
            -- A stand-in for the request: the column loads again and arrives after a pause,
            -- long enough to start a move while it loads. Moves made meanwhile are kept.
            ( { model | lazyMode = ColumnLoading, loads = model.loads + 1 }
            , Process.sleep 2500 |> Task.perform (\_ -> ColumnArrived (model.loads + 1))
            )

        ColumnArrived load ->
            if load == model.loads && model.lazyMode == ColumnLoading then
                ( { model | lazyMode = ColumnLoaded }, Cmd.none )

            else
                ( model, Cmd.none )

        Refuse value ->
            ( { model | refuse = value }, Cmd.none )

        Lead value ->
            ( { model | lead = value }, Cmd.none )

        SaveAnswered round ->
            if round /= model.saveRound then
                ( model, Cmd.none )

            else if model.refuse then
                -- Refused: the card goes back to where it was, marked "not saved". (A demo:
                -- `before` holds an earlier move whose answer was overtaken by this one; a
                -- real application keeps one save per card and undoes only the refused one.)
                ( { model
                    | columns = model.before
                    , lastMove = Nothing
                    , moveSave = Remote.settle model.moveSave (Err (Remote.problem Remote.server |> Remote.withDetail "The warehouse system did not answer."))
                  }
                , case model.pending of
                    Just change ->
                        Cmd.map BoardMsg (Kanban.focusCard orderIds (Kanban.cardId change) model.board)

                    Nothing ->
                        Cmd.none
                )

            else
                -- Confirmed: the "server's" copy of the order (marked confirmed) takes
                -- the place of ours, where the card already is.
                let
                    confirmed =
                        model.columns
                            |> List.concatMap Kanban.cards
                            |> List.filter (\order -> Just order.id == Maybe.map Kanban.cardId model.pending)
                            |> List.head
                            |> Maybe.map (\order -> { order | summary = String.replace " · confirmed" "" order.summary ++ " · confirmed" })
                in
                ( { model
                    | moveSave = Remote.settle model.moveSave (Ok ())
                    , columns =
                        case confirmed of
                            Just order ->
                                Kanban.replaceCard orderIds .id order model.columns

                            Nothing ->
                                model.columns
                  }
                , Cmd.none
                )

        RetryMove _ ->
            -- The columns are back to what the move was made against, so it applies again.
            case model.pending of
                Just change ->
                    case Kanban.applyMove orderIds stageIds .id change model.columns of
                        Ok columns ->
                            ( { model | before = model.columns, columns = columns, moveSave = Remote.refresh model.moveSave, saveRound = model.saveRound + 1 }
                            , answerLater (model.saveRound + 1)
                            )

                        Err issue ->
                            ( { model | issue = Just issue, pending = Nothing, moveSave = Remote.NotAsked }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| The dispatch rule: a picked order does not go back to Waiting, and Waiting keeps its
arrival order. A refused place is shown and said with this reason and cannot be confirmed.
-}
dispatchRule : Locale -> Kanban.Move OrderId Stage -> Maybe String
dispatchRule locale change =
    if Kanban.source change == Picking && Kanban.target change == Waiting then
        Just (Locale.pick locale { en = "A picked order does not go back to Waiting.", nb = "En plukket ordre går ikke tilbake til Venter." })

    else if Kanban.source change == Waiting && Kanban.target change == Waiting then
        Just (Locale.pick locale { en = "Waiting orders keep their arrival order.", nb = "Ventende ordrer beholder rekkefølgen de kom i." })

    else
        Nothing


{-| A stand-in for the server's answer to a saved move, after a pause.
-}
answerLater : Int -> Cmd Msg
answerLater round =
    Process.sleep 1200 |> Task.perform (\_ -> SaveAnswered round)


{-| The save of a card: only the card of the last move has one.
-}
saveOf : Model -> OrderId -> Remote ()
saveOf model orderId =
    if Maybe.map Kanban.cardId model.pending == Just orderId then
        model.moveSave

    else
        Remote.NotAsked


remote : Model -> Remote (List (Kanban.Column Stage Order))
remote model =
    case model.mode of
        Data ->
            Remote.Loaded model.columns

        Loading ->
            Remote.Loading

        Failure ->
            Remote.Failed (Remote.problem Remote.network)

        Refreshing ->
            Remote.refresh (Remote.Loaded model.columns)

        Stale ->
            Remote.refreshWith (Remote.Loaded model.columns) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0)

        Empty ->
            Remote.Loaded []


view : Config.Config -> Settings -> Locale -> Model -> Html Msg
view playground settings locale model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
        [ Text.paragraph "Move orders between stages without dragging. Picking is deliberately full; arrow navigation skips that stage, while the empty Dispatched stage is available. A move stays a proposal until you confirm it. Many orders loads 210 orders: Waiting shows 50 at a time, and Dispatched starts collapsed, yet stays a destination for moves. Each move is saved on a \"server\": the card moves at once and shows saving (dashed, aria-busy) until the answer, then saved. With Server refuses moves on, the card goes back to its stage marked not saved, with the server's message and Try again (saves, onRetrySave). A rule refuses some moves before they are sent (validateMove): a picked order does not go back to Waiting, and Waiting keeps its arrival order, so moving ORD-1042 down says why and Move here stays disabled. With Lead on (allowOverLimit), a move into the full Picking stage is allowed, and the stage shows it is over its limit."
        , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
            (List.map (\( title, mode ) -> Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "pressed" (Button.pressed (model.mode == mode)), Config.keep playground "Button" "onClick" (Button.onClick (Mode mode)) ])) title)
                [ ( "Data", Data ), ( "Loading", Loading ), ( "Failure", Failure ), ( "Refreshing", Refreshing ), ( "Old data", Stale ), ( "No stages", Empty ) ]
                ++ [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "pressed" (Button.pressed model.refuse), Config.keep playground "Button" "onClick" (Button.onClick (Refuse (not model.refuse))) ])) "Server refuses moves"
                   , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "pressed" (Button.pressed model.lead), Config.keep playground "Button" "onClick" (Button.onClick (Lead (not model.lead))) ])) "Lead"
                   , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick ManyOrders) ])) "Many orders"
                   , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Reset) ])) "Reset board"
                   ]
            )
        , Kanban.view BoardMsg
            (Options.klarKanban playground (List.concat [ Config.keep playground "Kanban" "settings" (Kanban.settings (Settings.withLocale locale settings)), Config.keep playground "Kanban" "onRetry" (Kanban.onRetry Retry), Config.keep playground "Kanban" "onOpen" (Kanban.onOpen Open), Config.keep playground "Kanban" "saves" (Kanban.saves (saveOf model)), Config.keep playground "Kanban" "onRetrySave" (Kanban.onRetrySave RetryMove), Config.keep playground "Kanban" "validateMove" (Kanban.validateMove stageIds (dispatchRule locale)), Config.keep playground "Kanban" "allowOverLimit" (Kanban.allowOverLimit model.lead) ]))
            { label = "Dispatch stages"
            , columns = remote model
            , columnIds = stageIds
            , cardIds = orderIds
            , cardId = .id
            , title = .number
            , content = \order -> Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ])) [ Text.text order.customer, Text.secondary order.summary, Options.badgeView playground (Options.klarBadge playground (List.concat [ Config.keep playground "Badge" "tone" (Badge.tone Info) ])) "Order" ]
            }
            model.board
        , case model.issue of
            Just issue ->
                Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Danger), Config.keep playground "Alert" "polite" Alert.polite ])) (Kanban.problemText locale issue)

            Nothing ->
                case model.lastMove of
                    Just message ->
                        Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Success), Config.keep playground "Alert" "polite" Alert.polite ])) message

                    Nothing ->
                        Html.text ""
        , case model.opened of
            Just orderId ->
                Text.secondary ("Opened order " ++ Ids.toKey orderIds orderId ++ ". The card-title action is separate from moving.")

            Nothing ->
                Html.text ""
        , Text.subheading "Columns that load on their own"
        , Text.paragraph "Dispatched is a remoteColumn with its own Remote. It starts loading and arrives after a pause: pick a Waiting order meanwhile, and the move goes on while the column loads; Right arrow passes over it and says why, then reaches it once it is there. Failed shows Try again (onRetryColumn), which loads the column again and keeps the focus on the column. Refreshing and Old data keep the cards, dimmed, and they cannot be moved."
        , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
            (List.map (\( title, mode ) -> Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "pressed" (Button.pressed (model.lazyMode == mode)), Config.keep playground "Button" "onClick" (Button.onClick (LazyMode mode)) ])) title)
                [ ( "Loaded", ColumnLoaded ), ( "Loading", ColumnLoading ), ( "Failed", ColumnFailed ), ( "No cards", ColumnEmpty ), ( "Refreshing", ColumnRefreshing ), ( "Old data", ColumnOld ) ]
                ++ [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick (LoadColumn Dispatched)) ])) "Load slowly" ]
            )
        , Kanban.view LazyMsg
            (Options.klarKanban playground (List.concat [ Config.keep playground "Kanban" "settings" (Kanban.settings (Settings.withLocale locale settings)), Config.keep playground "Kanban" "onRetryColumn" (Kanban.onRetryColumn stageIds LoadColumn), Config.keep playground "Kanban" "headingLevel" (Kanban.headingLevel 4) ]))
            { label = "Dispatch stages, loaded per column"
            , columns = Remote.Loaded (lazyColumns model)
            , columnIds = stageIds
            , cardIds = orderIds
            , cardId = .id
            , title = .number
            , content = \order -> Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ])) [ Text.text order.customer, Text.secondary order.summary ]
            }
            model.lazyBoard
        , case model.lazyIssue of
            Just issue ->
                Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Danger), Config.keep playground "Alert" "polite" Alert.polite ])) (Kanban.problemText locale issue)

            Nothing ->
                Html.text ""
        ]


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none
