module KanbanRecordsTest exposing (suite)

{-| The Quick path of `Klar.Kanban`: records in the model, columns built from them where
they are needed, and the stages written back after a move with `Kanban.columnId`.
`boardColumns`, `boardOrders` and `update` are those of the module docs.
-}

import Expect
import Html exposing (Html)
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Stage
    = Received
    | Packing
    | Shipped


type alias Order =
    { id : String, number : String, stage : Stage }


type alias Model =
    { board : Kanban.State, orders : List Order, moveProblem : Maybe Kanban.Problem, settings : Settings }


type Msg
    = BoardMsg Kanban.Msg


orderIds : Ids String
orderIds =
    Ids.string


stageIds : Ids Stage
stageIds =
    Ids.list
        (\stage ->
            case stage of
                Received ->
                    "received"

                Packing ->
                    "packing"

                Shipped ->
                    "shipped"
        )
        [ Received, Packing, Shipped ]


boardColumns : Locale -> List Order -> List (Kanban.Column Stage Order)
boardColumns locale orders =
    [ ( Received, Locale.pick locale { en = "Received", nb = "Mottatt" } )
    , ( Packing, Locale.pick locale { en = "Packing", nb = "Pakkes" } )
    , ( Shipped, Locale.pick locale { en = "Shipped", nb = "Sendt" } )
    ]
        |> List.map (\( stage, title ) -> Kanban.column stage title (List.filter (\order -> order.stage == stage) orders))


boardOrders : List (Kanban.Column Stage Order) -> List Order
boardOrders columns =
    List.concatMap
        (\column -> List.map (\order -> { order | stage = Kanban.columnId column }) (Kanban.cards column))
        columns


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        BoardMsg inner ->
            let
                ( board, cmd ) =
                    Kanban.update inner model.board

                next =
                    { model | board = board }
            in
            case Kanban.move orderIds stageIds model.board board of
                Just change ->
                    case Kanban.applyMove orderIds stageIds .id change (boardColumns (Settings.locale model.settings) model.orders) of
                        Ok columns ->
                            ( { next | orders = boardOrders columns, moveProblem = Nothing }, Cmd.map BoardMsg cmd )

                        Err problem ->
                            ( { next | moveProblem = Just problem }, Cmd.map BoardMsg cmd )

                Nothing ->
                    ( next, Cmd.map BoardMsg cmd )


view : Model -> Html Msg
view model =
    Kanban.view BoardMsg
        [ Kanban.settings model.settings ]
        { label = "Order fulfilment"
        , columns = Remote.Loaded (boardColumns (Settings.locale model.settings) model.orders)
        , columnIds = stageIds
        , cardIds = orderIds
        , cardId = .id
        , title = .number
        , content = always (Html.text "")
        }
        model.board


start : Model
start =
    { board = Kanban.init "orders-board"
    , orders =
        [ { id = "1", number = "A-1", stage = Received }
        , { id = "2", number = "A-2", stage = Packing }
        , { id = "3", number = "A-3", stage = Received }
        , { id = "4", number = "A-4", stage = Packing }
        ]
    , moveProblem = Nothing
    , settings = Settings.default
    }


{-| Move a card with the panel "Move to…".
-}
moved : String -> String -> Int -> Model -> Result String Model
moved card stage at model =
    let
        send find event from =
            view from |> Query.fromHtml |> find |> Event.simulate event |> Event.toResult |> Result.map (\msg -> update msg from |> Tuple.first)

        select index =
            Query.findAll [ S.tag "select" ] >> Query.index index
    in
    send (Query.find [ S.id ("orders-board-move-" ++ card) ]) Event.click model
        |> Result.andThen (send (select 0) (Event.input stage))
        |> Result.andThen (send (select 1) (Event.input (String.fromInt at)))
        |> Result.andThen (send (Query.find [ S.tag "button", S.containing [ S.text "Move here" ] ]) Event.click)


stages : Model -> List ( String, Stage )
stages =
    .orders >> List.map (\order -> ( order.id, order.stage ))


suite : Test
suite =
    describe "Klar.Kanban with records in the model"
        [ test "columnId is the id the column was made with" <|
            \_ -> boardColumns Locale.en start.orders |> List.map Kanban.columnId |> Expect.equal [ Received, Packing, Shipped ]
        , test "also when its cards load on their own" <|
            \_ -> Kanban.remoteColumn Shipped "Shipped" Remote.Loading |> Kanban.columnId |> Expect.equal Shipped
        , test "a move writes the stage of the record, and the place in it" <|
            \_ ->
                moved "1" "packing" 1 start
                    |> Result.map stages
                    |> Expect.equal (Ok [ ( "3", Received ), ( "2", Packing ), ( "1", Packing ), ( "4", Packing ) ])
        , test "the next move starts from there" <|
            \_ ->
                moved "1" "packing" 1 start
                    |> Result.andThen (moved "1" "shipped" 0)
                    |> Result.map stages
                    |> Expect.equal (Ok [ ( "3", Received ), ( "2", Packing ), ( "4", Packing ), ( "1", Shipped ) ])
        ]
