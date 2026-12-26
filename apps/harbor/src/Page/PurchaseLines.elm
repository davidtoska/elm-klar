module Page.PurchaseLines exposing (Config, Env, Model, Msg(..), Out(..), Row, discard, init, isDirty, received, rowsOf, update, view)

{-| The lines of a draft purchase, edited in the page (H17): "Add product" (a server search over
`P/lookup/products`), a `DataGrid` with the quantity, the unit cost and the wanted date, a button
to remove a line, and Save as ONE `set-lines` command. The server checks every line at once and
answers `lines.<n>.<field>`; each problem is put on its cell and listed above the grid.
-}

import Api exposing (Failure)
import Api.Records
import Api.Supply exposing (Line)
import Context exposing (Context)
import Copy.Quotation as Q
import Copy.Supply as T
import Dict
import Html exposing (Html)
import Json.Decode as D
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
import Klar.Text as Text
import Klar.Theme as Theme
import Url.Builder


type alias Row =
    { id : String
    , product : String
    , title : String
    , quantity : Maybe Float
    , cost : Maybe Int
    , due : Maybe Date.Date
    }


type alias Model =
    { grid : Grid.State String
    , rows : List Row
    , base : List Row
    , next : Int
    , saving : Bool
    , sequence : Int
    , problems : List { field : String, message : String }
    , cells : List { field : String, row : String, column : Grid.ColumnId }
    , notice : Maybe String
    , product : Select.State String
    , found : Remote.Remote (List (Select.Option String))
    }


type Msg
    = GridMsg Grid.Msg
    | ProductMsg (Select.Msg String)
    | Found String (Result Failure (List (Select.Option String)))
    | Save
    | SaveReply (Result Failure Api.Records.Outcome)
    | Remove String
    | Discard
    | FocusCell String
    | NoOp


type Out
    = Idle
    | Saved
    | Unauthorized Failure


type alias Problem =
    { row : Row, column : Grid.ColumnId, name : String, message : String }


type alias Env =
    { scope : String -> String, keySeed : String, path : String, revision : Int }


type alias Config msg =
    { toMsg : Msg -> msg
    , currency : Money.Currency
    }


init : String -> Model
init id =
    { grid = Grid.init id, rows = [], base = [], next = 1, saving = False, sequence = 0, problems = [], cells = [], notice = Nothing, product = Select.init (id ++ "-product"), found = Remote.NotAsked }


rowsOf : List Line -> List Row
rowsOf =
    List.map (\l -> { id = l.id, product = l.product, title = l.sku ++ " · " ++ l.title, quantity = Just (toFloat l.quantity), cost = Just l.cost, due = Date.fromIso l.due })


{-| The saved lines (after a load): forget the typed text and the server's problems.
-}
setRows : List Row -> Model -> Model
setRows rows model =
    { model | rows = rows, base = rows, grid = Grid.revertAll model.grid, problems = [], cells = [], notice = Nothing, saving = False }


{-| What is typed and not saved is given up.
-}
discard : Model -> Model
discard model =
    setRows model.base model


{-| The purchase came: another one, or a new revision of the one on screen (`same`). What is typed stays
when the lines are the ones it was typed on; when somebody changed them, theirs are shown and it is said.
-}
received : Context -> Money.Currency -> Bool -> List Line -> Model -> Model
received ctx currency same lines model =
    let
        rows =
            rowsOf lines
    in
    if not (same && isDirty ctx currency model) then
        setRows rows model

    else if rows == model.base then
        model

    else
        setRows rows model |> (\next -> { next | notice = Just (Q.replaced ctx.locale) })


quantityColumn : Grid.ColumnId
quantityColumn =
    Grid.columnId "quantity"


costColumn : Grid.ColumnId
costColumn =
    Grid.columnId "cost"


dueColumn : Grid.ColumnId
dueColumn =
    Grid.columnId "due"


attributes : Context -> Money.Currency -> (String -> msg) -> Model -> List (Grid.Attribute String Row msg)
attributes ctx currency remove model =
    let
        locale =
            ctx.locale
    in
    [ Grid.ariaLabel (T.linesTitle locale)
    , Grid.settings ctx.settings
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.onRemove remove
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product locale, get = .title } |> Grid.pinned
        , Grid.number quantityColumn { header = T.orderedQty locale, get = .quantity, set = \v r -> { r | quantity = v } } |> Grid.required |> Grid.whole |> Grid.range 1 1000000 |> Grid.footerSum
        , Grid.money currency costColumn { header = T.cost locale, get = .cost >> Maybe.andThen (Money.fromMinor currency), set = \v r -> { r | cost = Maybe.map Money.toMinor v } } |> Grid.required
        , Grid.date dueColumn { header = T.due locale, get = .due, set = \v r -> { r | due = v } }
        ]
    ]


{-| The rows with the valid typed values written in.
-}
current : List (Grid.Attribute String Row msg) -> Model -> List Row
current attrs model =
    let
        changed =
            Grid.changes attrs model.grid |> List.map (\c -> ( c.id, c.after )) |> Dict.fromList
    in
    List.map (\r -> Dict.get r.id changed |> Maybe.withDefault r) model.rows


{-| Something is typed and not saved, also text that is not a value yet.
-}
isDirty : Context -> Money.Currency -> Model -> Bool
isDirty ctx currency model =
    changedIn (attributes ctx currency Remove model) model


changedIn : List (Grid.Attribute String Row msg) -> Model -> Bool
changedIn attrs model =
    current attrs model /= model.base || not (List.isEmpty (Grid.problems attrs model.grid))


encodeRow : Row -> E.Value
encodeRow row =
    E.object
        [ ( "id"
          , E.string
                (if String.startsWith "new-" row.id then
                    ""

                 else
                    row.id
                )
          )
        , ( "product", E.string row.product )
        , ( "quantity", E.int (Maybe.map round row.quantity |> Maybe.withDefault 0) )
        , ( "cost", E.int (Maybe.withDefault 0 row.cost) )
        , ( "due", E.string (Maybe.map Date.toIso row.due |> Maybe.withDefault "") )
        ]


update : Context -> Money.Currency -> Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx currency env msg model =
    let
        attrs =
            attributes ctx currency Remove model
    in
    case msg of
        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

        ProductMsg inner ->
            let
                ( product, cmd ) =
                    Select.update inner model.product
            in
            case Select.chosenOption product of
                Just chosen ->
                    let
                        row =
                            { id = "new-" ++ String.fromInt model.next
                            , product = Select.optionValue chosen
                            , title = Select.optionLabel chosen
                            , quantity = Nothing
                            , cost = Nothing
                            , due = Nothing
                            }

                        next =
                            { model | rows = current attrs model ++ [ row ], next = model.next + 1, product = Select.clear product, grid = Grid.accept attrs model.grid }

                        ( grid, focus ) =
                            Grid.focusCell (attributes ctx currency Remove next) row.id quantityColumn next.grid
                    in
                    ( { next | grid = grid }, Cmd.batch [ Cmd.map ProductMsg cmd, Cmd.map GridMsg focus ], Idle )

                Nothing ->
                    if Select.query product /= Select.query model.product then
                        ( { model | product = product, found = Remote.refresh model.found }
                        , Cmd.batch [ Cmd.map ProductMsg cmd, findProducts env (Select.query product) ]
                        , Idle
                        )

                    else
                        ( { model | product = product }, Cmd.map ProductMsg cmd, Idle )

        Found query result ->
            if query /= Select.query model.product then
                ( model, Cmd.none, Idle )

            else
                case result of
                    Ok options ->
                        ( { model | found = Remote.settle model.found (Ok options) }, Cmd.none, Idle )

                    Err failure ->
                        ( { model | found = Remote.settle model.found (Err (Api.failureProblem failure)) }, Cmd.none, Idle )

        Remove id ->
            let
                before =
                    current attrs model
            in
            ( { model | rows = List.filter (\r -> r.id /= id) before, grid = Grid.accept attrs model.grid, problems = [], cells = [] }
            , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.string model.grid (List.map .id before) id)
            , Idle
            )

        Discard ->
            ( discard model, Klar.focus "purchase-lines-grid" NoOp, Idle )

        Save ->
            if model.saving || not (Grid.canSave attrs model.grid) || not (changedIn attrs model) then
                ( model, Cmd.none, Idle )

            else
                let
                    sent =
                        current attrs model

                    id =
                        String.join "-" [ env.keySeed, String.replace "/" "-" env.path, String.fromInt env.revision, String.fromInt model.sequence ]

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
            ( { model | saving = False, base = model.rows, problems = [], cells = [] }, Cmd.none, Saved )

        SaveReply (Err failure) ->
            if failure.status == 401 then
                ( { model | saving = False }, Cmd.none, Unauthorized failure )

            else
                let
                    found =
                        Dict.toList failure.fields |> List.filterMap (lineProblem model.rows)

                    grid =
                        Grid.rejected attrs (List.map (\f -> { row = f.row, column = f.column, problem = f.message }) found) model.grid

                    cellOf row column =
                        Grid.cellId Ids.string grid row.id column

                    summary =
                        List.map (\f -> { field = cellOf f.row f.column, message = T.lineProblem ctx.locale (position model.rows f.row) (columnLabel ctx f.name) f.message }) found
                in
                ( { model | saving = False, grid = grid, problems = summary, cells = List.map (\f -> { field = cellOf f.row f.column, row = f.row.id, column = f.column }) found, notice = Just (Api.message ctx.locale failure) }
                , if List.isEmpty summary then
                    Klar.focus "purchase-lines-notice" NoOp

                  else
                    FormLayout.focusSummary "purchase-lines-problems" NoOp
                , Idle
                )

        FocusCell id ->
            case List.filter (\cell -> cell.field == id) model.cells of
                cell :: _ ->
                    Grid.focusCell attrs cell.row cell.column model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

                [] ->
                    ( model, Klar.focus id NoOp, Idle )

        NoOp ->
            ( model, Cmd.none, Idle )


findProducts : Env -> String -> Cmd Msg
findProducts env query =
    Api.get (env.scope (Url.Builder.relative [ "lookup", "products" ] [ Url.Builder.string "q" query ]))
        (D.field "items" (D.list (D.map3 (\id label description -> Select.option id label |> Select.withDescription description) (D.field "id" D.string) (D.field "label" D.string) (D.field "description" D.string))))
        (Found query)


position : List Row -> Row -> Int
position rows row =
    List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> r.id == row.id) |> List.head |> Maybe.map (Tuple.first >> (+) 1) |> Maybe.withDefault 0


{-| A problem of `lines.<n>.<field>`: the row, the grid column the cell is in (a product problem is
shown on the quantity cell: the product itself is not editable), the field's name and the message.
-}
lineProblem : List Row -> ( String, String ) -> Maybe Problem
lineProblem rows ( key, message ) =
    case String.split "." key of
        [ "lines", n, name ] ->
            String.toInt n
                |> Maybe.andThen (\i -> List.drop (i - 1) rows |> List.head)
                |> Maybe.map (\row -> { row = row, column = Grid.columnId (columnOf name), name = name, message = message })

        _ ->
            Nothing


columnOf : String -> String
columnOf name =
    if name == "product" then
        "quantity"

    else
        name


columnLabel : Context -> String -> String
columnLabel ctx name =
    case name of
        "product" ->
            T.product ctx.locale

        "quantity" ->
            T.orderedQty ctx.locale

        "cost" ->
            T.cost ctx.locale

        _ ->
            T.due ctx.locale


view : Context -> Config msg -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale

        attrs =
            attributes ctx config.currency (Remove >> config.toMsg) model

        dirty =
            changedIn attrs model
    in
    Layout.stack [ Layout.gap 4, Layout.id "purchase-lines-editor" ]
        [ FormLayout.errorSummary [ FormLayout.id "purchase-lines-problems", FormLayout.onFocusField (FocusCell >> config.toMsg), FormLayout.settings ctx.settings ] model.problems
        , case ( model.notice, model.problems ) of
            ( Just notice, [] ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "purchase-lines-notice", Alert.settings ctx.settings ] notice

            _ ->
                Html.text ""
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Select.view (ProductMsg >> config.toMsg)
                [ Select.label (T.addProduct locale)
                , Select.serverSearch
                , Select.remote model.found
                , Select.searchPlaceholder (T.searchProducts locale)
                , Select.placeholder (T.searchProducts locale)
                , Select.settings ctx.settings
                ]
                model.product
            , Button.view
                [ Button.id "purchase-lines-save"
                , Button.primary
                , Button.loading model.saving
                , -- Not `disabled`: a save that went well switches the button off, and it keeps the focus.
                  Button.ariaDisabled (not (Grid.canSave attrs model.grid) || not dirty)
                , Button.onClick (config.toMsg Save)
                , Button.settings ctx.settings
                ]
                (T.saveLines locale)
            , if dirty then
                Layout.row [ Layout.gap 3, Layout.wrap ]
                    [ Button.view [ Button.secondary, Button.id "purchase-lines-undo", Button.disabled model.saving, Button.onClick (config.toMsg Discard), Button.settings ctx.settings ] (Q.discardChanges locale)
                    , Text.caption (Q.unsaved locale)
                    ]

              else
                Html.text ""
            ]
        , Grid.view (GridMsg >> config.toMsg) attrs model.grid
        ]
