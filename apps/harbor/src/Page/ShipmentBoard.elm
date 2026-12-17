module Page.ShipmentBoard exposing (Model, Msg, Out(..), enter, init, overlays, update, view)

{-| Screens 18 and 20 (H19): the delivery board and the pick list of one day. The board is a
`Kanban` with one card per delivery group (order, site, day); "Move to" on a card runs the next
step (start picking, pack, dispatch, deliver) on every shipment of the group in one command, and
the server's refusal (a held batch, a short pick) stays on the card. Below it the pick lines of
the day in bin order.
-}

import Api exposing (Failure)
import Api.Delivery as Delivery exposing (Board, Group, PickRow)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Delivery as T
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar.Alert as Alert
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast


type alias Model =
    { board : Remote Board
    , picks : Remote (List PickRow)
    , day : String
    , picker : DatePicker.State
    , warehouse : Select.State String
    , warehouses : List (Select.Option String)
    , warehousesAsked : Bool
    , kanban : Kanban.State
    , refusals : Dict String String
    , busy : Bool
    , sequence : Int
    , toast : Toast.State Msg
    }


type Msg
    = BoardLoaded (Result Failure Board)
    | PicksLoaded (Result Failure (List PickRow))
    | Retry
    | DateMsg DatePicker.Msg
    | WarehouseMsg (Select.Msg String)
    | WarehousesLoaded (Result Failure (List (Select.Option String)))
    | KanbanMsg Kanban.Msg
    | MoveReply String String (Result Failure Outcome)
    | ToastMsg Toast.Msg
    | NoOp


type Out
    = Stay
    | SignedOut Failure


init : Model
init =
    { board = Remote.NotAsked
    , picks = Remote.NotAsked
    , day = ""
    , picker = DatePicker.init "delivery-day"
    , warehouse = Select.init "delivery-warehouse"
    , warehouses = []
    , warehousesAsked = False
    , kanban = Kanban.init "delivery-board"
    , refusals = Dict.empty
    , busy = False
    , sequence = 0
    , toast = Toast.init "delivery-toast"
    }


query : Model -> String
query model =
    String.join "&"
        (List.filterMap identity
            [ if model.day == "" then
                Nothing

              else
                Just ("date=" ++ model.day)
            , Select.value model.warehouse |> Maybe.map (\w -> "warehouse=" ++ w)
            ]
        )
        |> (\q ->
                if q == "" then
                    ""

                else
                    "?" ++ q
           )


load : (String -> String) -> Model -> Cmd Msg
load scope model =
    Cmd.batch
        [ Api.get (scope ("shipments/board" ++ query model)) Delivery.boardDecoder BoardLoaded
        , Api.get (scope ("shipments/pick" ++ query model)) Delivery.pickDecoder PicksLoaded
        ]


enter : (String -> String) -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | warehousesAsked = True, board = Remote.refresh model.board |> loading, picks = Remote.refresh model.picks |> loading }
    , Cmd.batch
        [ load scope model
        , if model.warehousesAsked then
            Cmd.none

          else
            Api.get (scope "lookup/warehouses")
                (D.field "items" (D.list (D.map2 Select.option (D.field "id" D.string) (D.field "label" D.string))))
                WarehousesLoaded
        ]
    )


loading : Remote a -> Remote a
loading remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


columnIds : Ids.Ids String
columnIds =
    Ids.string


cardIds : Ids.Ids String
cardIds =
    Ids.string


{-| The action that moves a delivery from one column to the next, and nothing else.
-}
actionFor : String -> String -> Maybe String
actionFor from to =
    case ( from, to ) of
        ( "planned", "picking" ) ->
            Just "start-pick"

        ( "picking", "packed" ) ->
            Just "pack"

        ( "packed", "dispatched" ) ->
            Just "dispatch"

        ( "dispatched", "delivered" ) ->
            Just "deliver"

        _ ->
            Nothing


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        BoardLoaded (Ok board) ->
            ( { model | board = Remote.Loaded board, day = board.date, picker = DatePicker.setValue (Date.fromIso board.date) model.picker }, Cmd.none, Stay )

        BoardLoaded (Err failure) ->
            failed model failure

        PicksLoaded (Ok rows) ->
            ( { model | picks = Remote.Loaded rows }, Cmd.none, Stay )

        PicksLoaded (Err failure) ->
            failed model failure

        Retry ->
            ( { model | board = Remote.Loading, picks = Remote.Loading }, load scope model, Stay )

        DateMsg inner ->
            let
                ( picker, cmd ) =
                    DatePicker.update inner model.picker

                changed =
                    case DatePicker.value picker of
                        Just date ->
                            Date.toIso date /= model.day

                        Nothing ->
                            False

                next =
                    { model | picker = picker }
            in
            if changed then
                reload { next | day = DatePicker.value picker |> Maybe.map Date.toIso |> Maybe.withDefault model.day } (Cmd.map DateMsg cmd) scope

            else
                ( next, Cmd.map DateMsg cmd, Stay )

        WarehouseMsg inner ->
            let
                ( warehouse, cmd ) =
                    Select.update inner model.warehouse

                next =
                    { model | warehouse = warehouse }
            in
            if Select.value warehouse /= Select.value model.warehouse then
                reload next (Cmd.map WarehouseMsg cmd) scope

            else
                ( next, Cmd.map WarehouseMsg cmd, Stay )

        WarehousesLoaded (Ok options) ->
            ( { model | warehouses = options }, Cmd.none, Stay )

        WarehousesLoaded (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( model, Cmd.none, Stay )

        KanbanMsg inner ->
            let
                ( kanban, cmd ) =
                    Kanban.update inner model.kanban

                next =
                    { model | kanban = kanban }

                mapped =
                    Cmd.map KanbanMsg cmd
            in
            case Kanban.move cardIds columnIds model.kanban kanban of
                Just change ->
                    case actionFor (Kanban.source change) (Kanban.target change) of
                        Just action ->
                            if model.busy then
                                ( next, mapped, Stay )

                            else
                                let
                                    number =
                                        Kanban.cardId change
                                in
                                ( { next | busy = True, sequence = model.sequence + 1, refusals = Dict.remove number model.refusals }
                                , Cmd.batch
                                    [ mapped
                                    , Delivery.groupCommand scope (ctx.keySeed ++ "-delivery-" ++ String.fromInt model.sequence) number action "Moved on the delivery board" (MoveReply number (Kanban.target change))
                                    ]
                                , Stay
                                )

                        Nothing ->
                            ( next, mapped, Stay )

                Nothing ->
                    ( next, mapped, Stay )

        MoveReply number target (Ok _) ->
            let
                ( toast, toastCmd ) =
                    Toast.push [ Toast.message (T.moved ctx.locale number target), Toast.tone Theme.Success, Toast.settings ctx.settings ] model.toast
            in
            ( { model | busy = False, toast = toast }, Cmd.batch [ Cmd.map ToastMsg toastCmd, load scope model ], Stay )

        MoveReply number _ (Err failure) ->
            if failure.status == 401 then
                ( { model | busy = False }, Cmd.none, SignedOut failure )

            else
                ( { model | busy = False, refusals = Dict.insert number failure.message model.refusals }, load scope model, Stay )

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))

        NoOp ->
            ( model, Cmd.none, Stay )


reload : Model -> Cmd Msg -> (String -> String) -> ( Model, Cmd Msg, Out )
reload model cmd scope =
    ( { model | board = Remote.refresh model.board, picks = Remote.refresh model.picks, refusals = Dict.empty }
    , Cmd.batch [ cmd, load scope model ]
    , Stay
    )


failed : Model -> Failure -> ( Model, Cmd Msg, Out )
failed model failure =
    if failure.status == 401 then
        ( model, Cmd.none, SignedOut failure )

    else
        ( { model | board = Remote.Failed (Api.failureProblem failure), picks = Remote.Failed (Api.failureProblem failure) }, Cmd.none, Stay )


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toast |> Overlay.map toMsg ]


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.title locale), PageHeader.subtitle (T.intro locale) ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ DatePicker.view (DateMsg >> config.toMsg)
                [ DatePicker.label (T.date locale)
                , DatePicker.hint (T.dateHint locale)
                , DatePicker.settings ctx.settings
                ]
                model.picker
            , Select.view (WarehouseMsg >> config.toMsg)
                [ Select.label (T.warehouse locale)
                , Select.options model.warehouses
                , Select.clearable
                , Select.settings ctx.settings
                ]
                model.warehouse
            ]
        , Layout.stack [ Layout.gap 2 ] <|
            RemoteView.view
                [ RemoteView.id "delivery-board-data"
                , RemoteView.onRetry (config.toMsg Retry)
                , RemoteView.settings ctx.settings
                ]
                model.board
                (\board -> [ boardView ctx config model board ])
        , Html.h2 [ Attr.id "pick-list-heading" ] [ Html.text (T.pickList locale) ]
        , Html.a [ Attr.id "pick-list-print", Attr.href ("#/" ++ ctx.user.actor.org ++ "/print/pick-list/" ++ model.day), Attr.target "_blank", Attr.rel "noopener" ] [ Html.text (T.printPickList locale) ]
        , Layout.stack [ Layout.gap 2 ] <|
            RemoteView.view
                [ RemoteView.id "pick-list-data"
                , RemoteView.onRetry (config.toMsg Retry)
                , RemoteView.emptyState [ EmptyState.title (T.nothingToPick locale) ]
                , RemoteView.settings ctx.settings
                ]
                model.picks
                (\rows -> [ pickTable ctx config rows ])
        ]


boardView : Context -> { toMsg : Msg -> msg } -> Model -> Board -> Html msg
boardView ctx config model board =
    let
        locale =
            ctx.locale

        columnOf name =
            let
                cards =
                    List.filter (\g -> g.status == name) board.groups

                base =
                    Kanban.column name (T.column locale name) cards
            in
            if name == "picking" then
                Kanban.limit board.pickingLimit |> Maybe.map (\l -> Kanban.withLimit l base) |> Maybe.withDefault base

            else
                base
    in
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (T.nextOnly locale)
        , Kanban.view (KanbanMsg >> config.toMsg)
            [ Kanban.settings ctx.settings
            , Kanban.validateMove columnIds
                (\change ->
                    case actionFor (Kanban.source change) (Kanban.target change) of
                        Just _ ->
                            Nothing

                        Nothing ->
                            Just (T.nextOnly locale)
                )
            , Kanban.disabled model.busy
            ]
            { label = T.boardLabel locale
            , columns = Remote.Loaded (List.map columnOf board.columns)
            , columnIds = columnIds
            , cardIds = cardIds
            , cardId = .delivery
            , title = \g -> g.delivery ++ " · " ++ g.orderTitle
            , content = card ctx model
            }
            model.kanban
        ]


card : Context -> Model -> Group -> Html msg
card ctx model g =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 1 ]
        (List.concat
            [ [ Html.div [] [ Html.text (g.customer ++ " · " ++ g.site) ]
              , Html.div [] [ Html.text (T.lines locale g.lines g.quantity) ]
              , Html.a [ Attr.href ("#/" ++ ctx.user.actor.org ++ "/print/delivery-note/" ++ g.delivery), Attr.target "_blank", Attr.rel "noopener" ] [ Html.text (T.printNote locale) ]
              ]
            , if g.held /= "" then
                [ Html.div [ Attr.class "delivery-held" ] [ Html.text (T.heldBadge locale ++ ": " ++ g.held) ] ]

              else
                []
            , case Dict.get g.delivery model.refusals of
                Just reason ->
                    [ Html.div [ Attr.attribute "role" "alert", Attr.class "delivery-refusal" ] [ Html.text reason ] ]

                Nothing ->
                    []
            ]
        )


pickTable : Context -> { toMsg : Msg -> msg } -> List PickRow -> Html msg
pickTable ctx config rows =
    let
        locale =
            ctx.locale
    in
    Table.view (\_ -> config.toMsg NoOp)
        [ Table.ariaLabel (T.pickListLabel locale)
        , Table.settings ctx.settings
        , Table.columns
            [ Table.text (Table.columnId "bin") (T.bin locale) .bin [ Table.width 100, Table.unsortable ]
            , Table.text (Table.columnId "product") (T.product locale) (\r -> r.sku ++ " · " ++ r.productTitle) [ Table.minWidth 200, Table.unsortable ]
            , Table.text (Table.columnId "delivery") (T.delivery locale) (\r -> r.delivery ++ " · " ++ r.orderTitle) [ Table.minWidth 160, Table.unsortable ]
            , Table.text (Table.columnId "site") (T.site locale) .site [ Table.width 110, Table.unsortable ]
            , Table.text (Table.columnId "batch") (T.quantity locale) .batch [ Table.width 160, Table.unsortable ]
            , Table.text (Table.columnId "toPick") (T.toPick locale) (.toPick >> String.fromInt) [ Table.alignRight, Table.width 90, Table.unsortable ]
            ]
        , Table.rowId Ids.string .id
        , Table.rowLabel .shipmentTitle
        , Table.remote (Remote.Loaded rows)
        , Table.maxHeight 480
        ]
        (Table.init "pick-list")
