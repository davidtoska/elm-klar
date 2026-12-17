module Page.Lines exposing (Config, Env, Model, Msg, Out(..), Row, init, rowDecoder, setRows, update, view)

{-| The line part of a sales document (signature A), written to be reused by order entry (H27):
"Add line", the `DataGrid` of lines, the error summary of the server's problems (each entry
focuses its cell), the totals computed by `Lines` from the rows with the typed changes applied,
and Save as ONE `set-lines` command (two fast presses send one).

DataGrid marks its own checks (`required`, `whole`, `range`); a 422 from the server comes back
as `lines.<n>.<field>` and is put on the cell with `Grid.rejected` and listed above the grid.

-}

import Api exposing (Failure)
import Api.Records
import Availability
import Context exposing (Context)
import Copy.Quotation as Q
import Copy.Sales as T
import Dict
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.Form.Layout as FormLayout
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Stat as Stat
import Klar.Theme as Theme
import Lines


type alias Row =
    { id : String
    , product : String
    , productTitle : String
    , site : Maybe String
    , quantity : Maybe Float
    , price : Maybe Int
    , discount : Maybe Float
    , due : Maybe Date.Date
    , priceList : String
    , priceFrom : String
    , cost : Int
    , vatBp : Int
    , availability : Maybe Availability.Line
    }


type alias Model =
    { grid : Grid.State String
    , rows : List Row
    , next : Int
    , saving : Bool
    , sequence : Int
    , problems : List { field : String, message : String }
    , cells : List { field : String, row : String, column : Grid.ColumnId }
    , notice : Maybe String
    }


type Msg
    = GridMsg Grid.Msg
    | AddLine
    | Save
    | SaveReply (Result Failure Api.Records.Outcome)
    | FocusCell String
    | NoOp


type Out
    = Idle
    | Saved
    | Unauthorized Failure


type alias Env =
    { scope : String -> String, keySeed : String, path : String, revision : Int }


init : String -> Model
init id =
    { grid = Grid.init id, rows = [], next = 1, saving = False, sequence = 0, problems = [], cells = [], notice = Nothing }


{-| The saved rows (after a load): forget the typed text and the server's problems.
-}
setRows : List Row -> Model -> Model
setRows rows model =
    { model | rows = rows, grid = Grid.revertAll model.grid, problems = [], saving = False }


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> field "id" D.string
        |> field "product" D.string
        |> field "productTitle" D.string
        |> field "site" (D.map Just D.string)
        |> field "quantity" (D.map (toFloat >> Just) D.int)
        |> field "price" (D.map Just D.int)
        |> field "discount" (D.map (\bp -> Just (Lines.basisPointsToPercent bp)) D.int)
        |> optional "due" (D.map Date.fromIso D.string) Nothing
        |> optional "priceList" D.string ""
        |> optional "priceFrom" D.string ""
        |> field "cost" D.int
        |> field "vatBp" D.int
        |> optional "availability" (D.map Just Availability.decoder) Nothing


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder fallback =
    D.map2 (|>) (D.oneOf [ D.field name decoder, D.succeed fallback ])


siteColumn : Grid.ColumnId
siteColumn =
    Grid.columnId "site"


quantityColumn : Grid.ColumnId
quantityColumn =
    Grid.columnId "quantity"


priceColumn : Grid.ColumnId
priceColumn =
    Grid.columnId "price"


discountColumn : Grid.ColumnId
discountColumn =
    Grid.columnId "discount"


dueColumn : Grid.ColumnId
dueColumn =
    Grid.columnId "due"


attributes : Context -> List { id : String, name : String } -> Money.Currency -> Model -> List (Grid.Attribute String Row msg)
attributes ctx sites currency model =
    let
        locale =
            ctx.locale

        money =
            Maybe.andThen (Money.fromMinor currency)
    in
    [ Grid.ariaLabel (T.lines locale)
    , Grid.settings ctx.settings
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product locale, get = .productTitle } |> Grid.pinned
        , Grid.choice Ids.string siteColumn { header = T.site locale, options = List.map (\s -> Select.option s.id s.name) sites, get = .site, set = \v r -> { r | site = v } } |> Grid.required
        , Grid.number quantityColumn { header = Q.quantity locale, get = .quantity, set = \v r -> { r | quantity = v } } |> Grid.required |> Grid.whole |> Grid.range 1 100000 |> Grid.footerSum
        , Grid.money currency priceColumn { header = Q.unitPrice locale, get = .price >> money, set = \v r -> { r | price = Maybe.map Money.toMinor v } } |> Grid.required
        , Grid.number discountColumn { header = Q.discount locale, get = .discount, set = \v r -> { r | discount = v } } |> Grid.range 0 100
        , Grid.date dueColumn { header = Q.wanted locale, get = .due, set = \v r -> { r | due = v } }
        , Grid.computed (Grid.columnId "net") { header = T.net locale, get = \r -> Maybe.map (Lines.net >> formatMoney ctx currency) (amounts r) |> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "availability") { header = T.availability locale, get = \r -> Maybe.map (Availability.label locale) r.availability |> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "source") { header = Q.priceSource locale, get = \r -> Q.source locale r.priceList r.priceFrom }
        ]
    ]


amounts : Row -> Maybe Lines.Amounts
amounts row =
    Maybe.map2 (\q p -> { quantity = round q, price = p, discountBp = Lines.percentToBasisPoints (Maybe.withDefault 0 row.discount), vatBp = row.vatBp, cost = row.cost })
        row.quantity
        row.price


{-| The rows with the valid typed values written in.
-}
current : List (Grid.Attribute String Row msg) -> Model -> List Row
current attrs model =
    let
        changed =
            Grid.changes attrs model.grid |> List.map (\c -> ( c.id, c.after )) |> Dict.fromList
    in
    List.map (\r -> Dict.get r.id changed |> Maybe.withDefault r) model.rows


{-| Something to save: a typed change or an added row.
-}
isDirty : List (Grid.Attribute String Row msg) -> Model -> Bool
isDirty attrs model =
    List.any (\r -> String.startsWith "new-" r.id) model.rows || not (List.isEmpty (Grid.changes attrs model.grid)) || not (List.isEmpty (Grid.problems attrs model.grid))


encodeRow : Row -> E.Value
encodeRow row =
    E.object
        [ ( "id", E.string row.id )
        , ( "product", E.string row.product )
        , ( "site", E.string (Maybe.withDefault "" row.site) )
        , ( "quantity", E.int (Maybe.map round row.quantity |> Maybe.withDefault 0) )
        , ( "price", E.int (Maybe.withDefault 0 row.price) )
        , ( "discount", E.int (Lines.percentToBasisPoints (Maybe.withDefault 0 row.discount)) )
        , ( "due", E.string (Maybe.map Date.toIso row.due |> Maybe.withDefault "") )
        ]


update : Context -> List { id : String, name : String } -> Money.Currency -> Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx sites currency env msg model =
    let
        attrs =
            attributes ctx sites currency model
    in
    case msg of
        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

        AddLine ->
            case List.reverse model.rows of
                last :: _ ->
                    let
                        row =
                            { last | id = "new-" ++ String.fromInt model.next, quantity = Nothing, price = Nothing, discount = Nothing, due = Nothing, priceList = "", priceFrom = "", availability = Nothing }

                        next =
                            { model | rows = model.rows ++ [ row ], next = model.next + 1 }

                        ( grid, cmd ) =
                            Grid.focusCell (attributes ctx sites currency next) row.id quantityColumn next.grid
                    in
                    ( { next | grid = grid }, Cmd.map GridMsg cmd, Idle )

                [] ->
                    ( model, Cmd.none, Idle )

        Save ->
            if model.saving || not (Grid.canSave attrs model.grid) || not (isDirty attrs model) then
                ( model, Cmd.none, Idle )

            else
                let
                    sent =
                        current attrs model

                    id =
                        env.keySeed ++ "-lines-" ++ String.fromInt model.sequence

                    body =
                        E.object
                            [ ( "id", E.string id )
                            , ( "action", E.string "set-lines" )
                            , ( "revision", E.int env.revision )
                            , ( "fields", E.object [ ( "lines", E.string (E.encode 0 (E.list encodeRow sent)) ) ] )
                            ]
                in
                ( { model | saving = True, sequence = model.sequence + 1, notice = Nothing, rows = sent, grid = Grid.accept attrs model.grid }
                , Api.command id (env.scope env.path) body Api.Records.outcomeDecoder SaveReply
                , Idle
                )

        SaveReply (Ok _) ->
            ( { model | saving = False, problems = [] }, Cmd.none, Saved )

        SaveReply (Err failure) ->
            if failure.status == 401 then
                ( { model | saving = False }, Cmd.none, Unauthorized failure )

            else
                let
                    found =
                        Dict.toList failure.fields |> List.filterMap (lineProblem model.rows)

                    grid =
                        Grid.rejected attrs (List.map (\( row, column, problem ) -> { row = row, column = column, problem = problem }) found) model.grid

                    summary =
                        List.map (\( row, column, problem ) -> { field = Grid.cellId Ids.string grid row.id column, message = Q.problemLine ctx.locale (position model.rows row) (columnLabel ctx column) problem }) found
                in
                ( { model | saving = False, grid = grid, problems = summary, cells = List.map (\( row, column, _ ) -> { field = Grid.cellId Ids.string grid row.id column, row = row.id, column = column }) found, notice = Just failure.message }, Cmd.none, Idle )

        FocusCell id ->
            -- Grid.focusCell, not Klar.focus: the grid keeps its focus in the cell's text box, where a paste lands.
            case List.filter (\cell -> cell.field == id) model.cells of
                cell :: _ ->
                    Grid.focusCell attrs cell.row cell.column model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

                [] ->
                    ( model, Klar.focus id NoOp, Idle )

        NoOp ->
            ( model, Cmd.none, Idle )


position : List Row -> Row -> Int
position rows row =
    List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> r.id == row.id) |> List.head |> Maybe.map (Tuple.first >> (+) 1) |> Maybe.withDefault 0


lineProblem : List Row -> ( String, String ) -> Maybe ( Row, Grid.ColumnId, String )
lineProblem rows ( key, message ) =
    case String.split "." key of
        [ "lines", n, name ] ->
            String.toInt n
                |> Maybe.andThen (\i -> List.drop (i - 1) rows |> List.head)
                |> Maybe.map (\row -> ( row, Grid.columnId (columnOf name), message ))

        _ ->
            Nothing


columnOf : String -> String
columnOf name =
    if name == "product" then
        "site"

    else
        name


columnLabel : Context -> Grid.ColumnId -> String
columnLabel ctx column =
    case Grid.columnName column of
        "site" ->
            T.site ctx.locale

        "quantity" ->
            Q.quantity ctx.locale

        "price" ->
            Q.unitPrice ctx.locale

        "discount" ->
            Q.discount ctx.locale

        _ ->
            Q.wanted ctx.locale


type alias Config msg =
    { toMsg : Msg -> msg
    , sites : List { id : String, name : String }
    , currency : Money.Currency
    , editable : Bool
    , saveLabel : String
    }


view : Context -> Config msg -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        attrs =
            attributes ctx config.sites config.currency model

        rows =
            current attrs model

        totals =
            Lines.totals (List.filterMap amounts rows)

        money minor =
            Money.fromMinor config.currency minor |> Maybe.withDefault (Money.zero config.currency)
    in
    Layout.stack [ Layout.gap 4 ]
        [ FormLayout.errorSummary [ FormLayout.id "lines-problems", FormLayout.onFocusField (FocusCell >> config.toMsg), FormLayout.settings ctx.settings ] model.problems
        , case ( model.notice, model.problems ) of
            ( Just notice, [] ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "lines-notice", Alert.settings ctx.settings ] notice

            _ ->
                Html.text ""
        , if config.editable then
            Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view [ Button.secondary, Button.id "lines-add", Button.onClick (config.toMsg AddLine), Button.settings ctx.settings ] (Q.addLine locale)
                , Button.view
                    [ Button.primary
                    , Button.id "lines-save"
                    , Button.loading model.saving
                    , Button.disabled (not (Grid.canSave attrs model.grid) || not (isDirty attrs model))
                    , Button.onClick (config.toMsg Save)
                    , Button.settings ctx.settings
                    ]
                    config.saveLabel
                ]

          else
            Html.text ""
        , Grid.view (GridMsg >> config.toMsg)
            (if config.editable then
                attrs

             else
                readOnlyGrid ctx config.currency model
            )
            model.grid
        , Stat.row
            ([ Stat.view [ Stat.id "lines-net", Stat.label (T.net locale), Stat.money (money totals.net), Stat.settings ctx.settings ] ]
                ++ List.map (\g -> Stat.view [ Stat.id ("lines-vat-" ++ String.fromInt g.rate), Stat.label (Q.vatAt locale g.rate), Stat.money (money g.vat), Stat.settings ctx.settings ]) totals.vat
                ++ [ Stat.view [ Stat.id "lines-gross", Stat.label (T.gross locale), Stat.money (money totals.gross), Stat.settings ctx.settings ]
                   , Stat.view [ Stat.id "lines-margin", Stat.label (Q.margin locale), Stat.decimal 1 (Lines.basisPointsToPercent totals.marginBp), Stat.unit "%", Stat.settings ctx.settings ]
                   ]
            )
        ]


{-| A sent or accepted revision: the same grid without `rowId`, so no cell is editable.
-}
formatMoney : Context -> Money.Currency -> Int -> String
formatMoney ctx currency minor =
    Money.fromMinor currency minor |> Maybe.map (Money.toAmountString ctx.locale) |> Maybe.withDefault ""


readOnlyGrid : Context -> Money.Currency -> Model -> List (Grid.Attribute String Row msg)
readOnlyGrid ctx currency model =
    [ Grid.ariaLabel (T.lines ctx.locale)
    , Grid.settings ctx.settings
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product ctx.locale, get = .productTitle }
        , Grid.computed quantityColumn { header = Q.quantity ctx.locale, get = .quantity >> Maybe.map (round >> String.fromInt) >> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "net") { header = T.net ctx.locale, get = \r -> Maybe.map (Lines.net >> formatMoney ctx currency) (amounts r) |> Maybe.withDefault "" }
        ]
    ]
