module Page.ShipmentBoard exposing (Model, Msg, Out(..), enter, follow, init, overlays, update, view)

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
import Json.Decode as D
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Route


type alias Model =
    { board : Remote Board
    , picks : Remote (List PickRow)
    , day : String
    , picker : DatePicker.State
    , warehouse : Select.State String
    , warehouses : List (Select.Option String)
    , warehousesAsked : Bool
    , kanban : Kanban.State
    , context : ContextMenu.State Group
    , refusals : Dict String String
    , busy : Bool
    , moving : Maybe String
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
    | ContextMsg (ContextMenu.Msg Group)
    | Advance String String
    | MoveReply String String (Result Failure Outcome)
    | ToastMsg Toast.Msg
    | NoOp


type Out
    = Stay
    | Address String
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
    , context = ContextMenu.init "delivery-context"
    , refusals = Dict.empty
    , busy = False
    , moving = Nothing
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


{-| The address may name the day ("date=2027-01-08"), and does when a day is chosen.
-}
dayOf : String -> Maybe String
dayOf address =
    String.split "&" address |> List.filter (String.startsWith "date=") |> List.head |> Maybe.map (String.dropLeft 5)


{-| The address of the open board has changed: another day is loaded, the one that is shown is not.
-}
follow : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
follow scope address model =
    if dayOf address == Nothing || dayOf address == Just model.day then
        ( model, Cmd.none )

    else
        enter scope address { model | refusals = Dict.empty }


enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
enter scope address last =
    let
        model =
            { last | day = dayOf address |> Maybe.withDefault last.day }
    in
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
            -- After a move the card stands where the server has it; the focus that moved it goes there too.
            ( { model
                | board = Remote.Loaded board
                , day = board.date
                , picker = DatePicker.setValue (Date.fromIso board.date) model.picker
                , moving =
                    if model.busy then
                        model.moving

                    else
                        Nothing
              }
            , case ( model.busy, model.moving ) of
                ( False, Just number ) ->
                    Cmd.map KanbanMsg (Kanban.focusCard cardIds number model.kanban)

                _ ->
                    Cmd.none
            , Stay
            )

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
                let
                    day =
                        DatePicker.value picker |> Maybe.map Date.toIso |> Maybe.withDefault model.day

                    ( asked, loadCmd, _ ) =
                        reload { next | day = day } (Cmd.map DateMsg cmd) scope
                in
                ( asked, loadCmd, Address ("date=" ++ day) )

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
                        Just _ ->
                            advance ctx scope (Kanban.cardId change) (Kanban.source change) (Kanban.target change) next
                                |> (\( moved, moveCmd ) -> ( moved, Cmd.batch [ mapped, moveCmd ], Stay ))

                        Nothing ->
                            ( next, mapped, Stay )

                Nothing ->
                    ( next, mapped, Stay )

        ContextMsg inner ->
            ContextMenu.update inner model.context |> (\( context, cmd ) -> ( { model | context = context }, Cmd.map ContextMsg cmd, Stay ))

        Advance number from ->
            case nextOf from of
                Just to ->
                    advance ctx scope number from to model |> (\( moved, cmd ) -> ( moved, cmd, Stay ))

                Nothing ->
                    ( model, Cmd.none, Stay )

        MoveReply number target (Ok _) ->
            let
                ( toast, toastCmd ) =
                    Toast.push [ Toast.message (T.moved ctx.locale (numberOf number model) target), Toast.tone Theme.Success, Toast.settings ctx.settings ] model.toast
            in
            ( { model | busy = False, toast = toast }, Cmd.batch [ Cmd.map ToastMsg toastCmd, load scope model ], Stay )

        MoveReply number target (Err failure) ->
            if failure.status == 401 then
                ( { model | busy = False }, Cmd.none, SignedOut failure )

            else
                ( { model | busy = False, refusals = Dict.insert number (Api.message ctx.locale failure) model.refusals }
                    |> putIn number (before target)
                , Cmd.batch [ Cmd.map KanbanMsg (Kanban.focusCard cardIds number model.kanban), load scope model ]
                , Stay
                )

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))

        NoOp ->
            ( model, Cmd.none, Stay )


{-| Run the step that takes a delivery from one column to the next, on every shipment of it.
-}
advance : Context -> (String -> String) -> String -> String -> String -> Model -> ( Model, Cmd Msg )
advance ctx scope number from to model =
    case ( model.busy, actionFor from to ) of
        ( False, Just action ) ->
            ( { model | busy = True, moving = Just number, sequence = model.sequence + 1, refusals = Dict.remove number model.refusals } |> putIn number to
            , Delivery.groupCommand scope (ctx.keySeed ++ "-delivery-" ++ String.fromInt model.sequence) number action (T.movedOnBoard ctx.locale) (MoveReply number to)
            )

        _ ->
            ( model, Cmd.none )


{-| The delivery shown in another column, until the server's board comes.
-}
putIn : String -> String -> Model -> Model
putIn number column model =
    let
        put group =
            if group.delivery == number then
                { group | status = column }

            else
                group
    in
    { model | board = Remote.map (\board -> { board | groups = List.map put board.groups }) model.board }


{-| The column a step came from.
-}
before : String -> String
before target =
    columns |> List.filter (\from -> actionFor from target /= Nothing) |> List.head |> Maybe.withDefault target


columns : List String
columns =
    [ "planned", "picking", "packed", "dispatched", "delivered" ]


{-| The person's role may take a delivery out of this column.
-}
mayMove : Context -> String -> Bool
mayMove ctx from =
    nextOf from |> Maybe.andThen (actionFor from) |> Maybe.map (\action -> ctx.can ("shipments." ++ action)) |> Maybe.withDefault False


nextOf : String -> Maybe String
nextOf from =
    columns |> List.filter (\to -> actionFor from to /= Nothing) |> List.head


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


{-| The menu of a card (a right click, or the menu key on it): the next step, and where to go.
-}
groupItems : Context -> { toMsg : Msg -> msg } -> Group -> List (Menu.Item msg)
groupItems ctx config g =
    let
        open kind id =
            Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))
    in
    List.concat
        [ case ( mayMove ctx g.status, nextOf g.status ) of
            ( True, Just to ) ->
                [ Menu.item (T.moveNext ctx.locale to) (config.toMsg (Advance g.delivery g.status)) ]

            _ ->
                []
        , [ Menu.link (T.openOrder ctx.locale) (open "orders" g.order) ]
        , case g.members of
            [ one ] ->
                [ Menu.link (T.openShipment ctx.locale) (open "shipments" one.id) ]

            many ->
                List.map (\one -> Menu.link (one.title |> String.split " · " |> List.reverse |> List.head |> Maybe.withDefault one.title) (open "shipments" one.id)) many
        ]


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.title locale)
            , PageHeader.subtitle
                (if List.any (mayMove ctx) columns then
                    T.intro locale

                 else
                    T.introReading locale
                )
            ]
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
        , Text.heading (T.pickList locale)
        , Link.view [ Link.settings ctx.settings, Link.newTab ] (Link.internal ("#/" ++ ctx.user.actor.org ++ "/print/pick-list/" ++ model.day)) (T.printPickList locale)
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
        [ ContextMenu.view (ContextMsg >> config.toMsg) [ ContextMenu.ariaLabel (T.groupMenu locale), ContextMenu.settings ctx.settings ] (groupItems ctx config) model.context
        , if List.any (mayMove ctx) columns then
            Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (T.nextOnly locale)

          else
            Html.text ""
        , if List.any (mayMove ctx) columns then
            movable ctx config model board (List.map columnOf board.columns)

          else
            -- Nobody of this role moves a delivery, so the cards have no way to do it.
            Layout.grid [ Layout.minColumn 180, Layout.gap 3 ]
                (List.map
                    (\name ->
                        let
                            cards =
                                List.filter (\g -> g.status == name) board.groups
                        in
                        Card.view [ Card.title (T.column locale name ++ " (" ++ String.fromInt (List.length cards) ++ ")"), Card.id ("delivery-column-" ++ name) ]
                            [ Layout.stack [ Layout.gap 4 ]
                                (List.map (\g -> Layout.stack [ Layout.gap 1 ] [ Text.strong (g.number ++ " · " ++ g.orderTitle), card ctx config model g ]) cards)
                            ]
                    )
                    board.columns
                )
        ]


movable : Context -> { toMsg : Msg -> msg } -> Model -> Board -> List (Kanban.Column String Group) -> Html msg
movable ctx config model board shown =
    let
        locale =
            ctx.locale
    in
    Kanban.view (KanbanMsg >> config.toMsg)
        [ Kanban.settings ctx.settings
        , Kanban.validateMove columnIds
            (\change ->
                case actionFor (Kanban.source change) (Kanban.target change) of
                    Just _ ->
                        if model.busy then
                            Just (T.stillMoving locale)

                        else if mayMove ctx (Kanban.source change) then
                            Nothing

                        else
                            Just (T.mayNotMove locale)

                    Nothing ->
                        Just (T.nextOnly locale)
            )
        , Kanban.saves
            (\number ->
                if model.busy && model.moving == Just number then
                    Remote.Loading

                else
                    Remote.NotAsked
            )
        ]
        { label = T.boardLabel locale
        , columns = Remote.Loaded shown
        , columnIds = columnIds
        , cardIds = cardIds
        , cardId = .delivery
        , title = \g -> g.number ++ " · " ++ g.orderTitle
        , content = card ctx config model
        }
        model.kanban


card : Context -> { toMsg : Msg -> msg } -> Model -> Group -> Html msg
card ctx config model g =
    let
        locale =
            ctx.locale
    in
    ContextMenu.area (ContextMsg >> config.toMsg)
        model.context
        { id = "delivery-" ++ g.delivery, target = g }
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.paragraph (g.customer ++ " · " ++ g.site)
            , Text.paragraph (T.lines locale g.lines g.quantity)
            , Link.view [ Link.settings ctx.settings, Link.newTab ] (Link.internal ("#/" ++ ctx.user.actor.org ++ "/print/delivery-note/" ++ g.delivery)) (T.printNote locale)
            , if g.held /= "" then
                Badge.status Theme.Warning (T.heldBadge locale ++ ": " ++ g.held)

              else
                Html.text ""
            , case Dict.get g.delivery model.refusals of
                Just reason ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] reason

                Nothing ->
                    Html.text ""
            ]
        ]


{-| What people call a delivery; its key can be the id of its only shipment.
-}
numberOf : String -> Model -> String
numberOf key model =
    Remote.toMaybe model.board |> Maybe.map .groups |> Maybe.withDefault [] |> List.filter (\g -> g.delivery == key) |> List.head |> Maybe.map .number |> Maybe.withDefault key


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
            , Table.text (Table.columnId "batch") (T.batch locale) .batchNumber [ Table.width 160, Table.unsortable ]
            , Table.text (Table.columnId "toPick") (T.toPick locale) (.toPick >> String.fromInt) [ Table.alignRight, Table.width 90, Table.unsortable ]
            ]
        , Table.rowId Ids.string .id
        , Table.rowLabel .shipmentTitle
        , Table.remote (Remote.Loaded rows)
        , Table.maxHeight 480
        ]
        (Table.init "pick-list")
