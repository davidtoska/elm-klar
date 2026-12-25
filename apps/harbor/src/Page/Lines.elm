module Page.Lines exposing (Config, Env, Model, Msg, Out(..), Row, init, received, rowDecoder, save, update, view)

{-| The line part of a sales document (signature A), used by the quotation and by the order (H27):
"Add product" (a server search over `P/lookup/products`), the `DataGrid` of lines, the error summary of the server's problems (each entry
focuses its cell), the totals computed by `Lines` from the rows with the typed changes applied,
and Save as ONE `set-lines` or `amend-lines` command (two fast presses send one).

When somebody else saved the document first, nothing typed is lost: the grid stays, an alert says what
they changed, and "Reapply my changes" puts mine on their version (`Lines.replay`).

DataGrid marks its own checks (`required`, `whole`, `range`); a 422 from the server comes back
as `lines.<n>.<field>` and is put on the cell with `Grid.rejected` and listed above the grid.

-}

import Api exposing (Failure)
import Api.Records
import Availability
import Context exposing (Context)
import Copy.Quotation as Q
import Copy.Sales as T
import Date.Text
import Dict
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Form.Layout as FormLayout
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Money as Money
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Shortcut as Shortcut
import Klar.SplitButton as SplitButton
import Klar.Stat as Stat
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Lines
import Url.Builder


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
    { id : String
    , grid : Grid.State String
    , rows : List Row
    , base : List Row
    , theirs : Maybe (List Row)
    , answer : Answer
    , next : Int
    , saving : Bool
    , sequence : Int
    , problems : List { field : String, message : String }
    , cells : List { field : String, row : String, column : Grid.ColumnId }
    , notice : Maybe String
    , product : Select.State String
    , found : Remote.Remote (List (Select.Option String))
    , split : SplitButton.State
    , review : Bool
    }


{-| What the next load of the document means: nothing special, my own save, or a save that was refused
because the document had changed.
-}
type Answer
    = NoAnswer
    | MySave
    | Refused


type Msg
    = GridMsg Grid.Msg
    | RemoveLine String
    | Reapply
    | DiscardMine
    | ProductMsg (Select.Msg String)
    | Found String (Result Failure (List (Select.Option String)))
    | SplitMsg SplitButton.Msg
    | Save
    | SaveAndReview
    | SaveReply (Result Failure Api.Records.Outcome)
    | FocusCell String
    | NoOp


type Out
    = Idle
    | Saved
    | SavedForReview
    | Stale
    | Unauthorized Failure


type alias Env =
    { scope : String -> String, keySeed : String, path : String, action : String, revision : Int }


init : String -> Model
init id =
    { id = id, grid = Grid.init id, rows = [], base = [], theirs = Nothing, answer = NoAnswer, next = 1, saving = False, sequence = 0, problems = [], cells = [], notice = Nothing, product = Select.init (id ++ "-product"), found = Remote.NotAsked, split = SplitButton.init "lines-save", review = False }


{-| What `Mod+S` sends (the workspace's shortcut list lives at the root, Klar.Shortcut).
-}
save : Msg
save =
    Save


{-| The saved rows (after a load): forget the typed text and the server's problems.
-}
setRows : List Row -> Model -> Model
setRows rows model =
    { model | rows = rows, base = rows, theirs = Nothing, answer = NoAnswer, grid = Grid.revertAll model.grid, problems = [], notice = Nothing, saving = False }


{-| The document was loaded again; `same` says that its revision is the one on screen. Rows with
unsaved changes stay when somebody else saved, and their version waits beside them.
-}
received : Context -> List { id : String, name : String } -> Money.Currency -> Bool -> List Row -> Model -> Model
received ctx sites currency same rows model =
    case model.answer of
        MySave ->
            setRows rows model

        Refused ->
            { model | theirs = Just rows, answer = NoAnswer }

        NoAnswer ->
            if model.saving || same then
                model

            else if isDirty (attributes ctx sites currency model) model then
                { model | theirs = Just rows }

            else
                setRows rows model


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
        -- A role without margin.read is told no cost.
        |> optional "cost" D.int 0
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
        , Grid.money currency priceColumn { header = Q.unitPrice locale, get = .price >> money, set = \v r -> { r | price = Maybe.map Money.toMinor v } }
        , Grid.number discountColumn { header = Q.discount locale, get = .discount, set = \v r -> { r | discount = v } } |> Grid.range 0 100
        , Grid.date dueColumn { header = Q.wanted locale, get = .due, set = \v r -> { r | due = v } }
        , Grid.computed (Grid.columnId "net") { header = T.net locale, get = \r -> Maybe.map (Lines.net >> formatMoney ctx currency) (amounts r) |> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "availability") { header = T.availability locale, get = \r -> Maybe.map (Availability.label locale) r.availability |> Maybe.withDefault "" }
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


{-| Something to save: a changed, added or removed row, or text that is not a value yet.
-}
isDirty : List (Grid.Attribute String Row msg) -> Model -> Bool
isDirty attrs model =
    current attrs model /= model.base || not (List.isEmpty (Grid.problems attrs model.grid))


{-| The values of a row that a person can change, for `Lines.replay` and the list of their changes.
-}
cells : List (Lines.Cell Row)
cells =
    [ { name = "site", text = .site >> Maybe.withDefault "", copy = \from to -> { to | site = from.site } }
    , { name = "quantity", text = .quantity >> Maybe.map String.fromFloat >> Maybe.withDefault "", copy = \from to -> { to | quantity = from.quantity } }
    , { name = "price", text = .price >> Maybe.map String.fromInt >> Maybe.withDefault "", copy = \from to -> { to | price = from.price } }
    , { name = "discount", text = .discount >> Maybe.map String.fromFloat >> Maybe.withDefault "", copy = \from to -> { to | discount = from.discount } }
    , { name = "due", text = .due >> Maybe.map Date.toIso >> Maybe.withDefault "", copy = \from to -> { to | due = from.due } }
    ]


{-| The text of a cell as the grid shows it.
-}
shown : Context -> List { id : String, name : String } -> Money.Currency -> String -> String -> String
shown ctx sites currency name text =
    case name of
        "site" ->
            List.filter (\s -> s.id == text) sites |> List.head |> Maybe.map .name |> Maybe.withDefault text

        "price" ->
            String.toInt text |> Maybe.map (formatMoney ctx currency) |> Maybe.withDefault ""

        "discount" ->
            String.toFloat text |> Maybe.map (Q.percent ctx.locale) |> Maybe.withDefault ""

        "due" ->
            Date.fromIso text |> Maybe.map Date.toIso |> Maybe.withDefault ""

        _ ->
            text


{-| What they changed since my version, one line each.
-}
theirChanges : Context -> List { id : String, name : String } -> Money.Currency -> List Row -> List Row -> List { label : String, before : Maybe String, after : Maybe String }
theirChanges ctx sites currency base rows =
    let
        find list row =
            List.filter (\r -> r.id == row.id) list |> List.head

        changed row =
            case find base row of
                Nothing ->
                    [ { label = Q.lineOf ctx.locale (position rows row), before = Nothing, after = Just row.productTitle } ]

                Just before ->
                    cells
                        |> List.filter (\cell -> cell.text before /= cell.text row)
                        |> List.map
                            (\cell ->
                                { label = Q.lineOf ctx.locale (position rows row) ++ ", " ++ columnLabel ctx (Grid.columnId cell.name)
                                , before = Just (shown ctx sites currency cell.name (cell.text before))
                                , after = Just (shown ctx sites currency cell.name (cell.text row))
                                }
                            )

        gone =
            base
                |> List.filter (\row -> find rows row == Nothing)
                |> List.map (\row -> { label = Q.lineOf ctx.locale (position base row), before = Just row.productTitle, after = Nothing })
    in
    List.concatMap changed rows ++ gone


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

        locale =
            ctx.locale
    in
    case msg of
        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

        RemoveLine id ->
            ( { model | rows = List.filter (\r -> r.id /= id) model.rows, grid = Grid.revertRow Ids.string id model.grid }
            , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.string model.grid (List.map .id model.rows) id)
            , Idle
            )

        DiscardMine ->
            ( setRows (Maybe.withDefault model.rows model.theirs) model, Klar.focus model.id NoOp, Idle )

        Reapply ->
            case model.theirs of
                Just theirs ->
                    let
                        done =
                            Lines.replay { id = .id, cells = cells } { base = model.base, mine = current attrs model, theirs = theirs }

                        fresh =
                            setRows theirs model

                        next =
                            { fresh | rows = done.rows }

                        asCell { row, cell } =
                            { field = Grid.cellId Ids.string next.grid row.id (Grid.columnId cell), row = row.id, column = Grid.columnId cell }
                    in
                    ( { next
                        | cells = List.map asCell done.both
                        , problems =
                            List.map
                                (\b ->
                                    { field = (asCell b).field
                                    , message =
                                        if b.mine == "" then
                                            Q.problemLine locale (position done.rows b.row) (columnLabel ctx (Grid.columnId b.cell)) (Q.theyChangedIt locale)

                                        else
                                            Q.problemLine locale (position done.rows b.row) (columnLabel ctx (Grid.columnId b.cell)) (Q.keptTheirs locale (shown ctx sites currency b.cell b.mine))
                                    }
                                )
                                done.both
                                ++ List.map (\r -> { field = model.id, message = Q.theyRemoved locale r.productTitle }) done.removed
                      }
                    , if List.isEmpty done.both && List.isEmpty done.removed then
                        Klar.focus (SplitButton.mainId model.split) NoOp

                      else
                        FormLayout.focusSummary "lines-problems" NoOp
                    , Idle
                    )

                Nothing ->
                    ( model, Cmd.none, Idle )

        ProductMsg inner ->
            let
                ( product, cmd ) =
                    Select.update inner model.product
            in
            case Select.chosenOption product of
                Just chosen ->
                    -- A chosen product becomes a new row (price empty: the server resolves it from
                    -- the customer's list on Save), and the select is emptied for the next one.
                    let
                        row =
                            { id = "new-" ++ String.fromInt model.next
                            , product = Select.optionValue chosen
                            , productTitle = Select.optionLabel chosen
                            , site = List.reverse model.rows |> List.head |> Maybe.andThen .site |> orElse (List.head sites |> Maybe.map .id)
                            , quantity = Nothing
                            , price = Nothing
                            , discount = Nothing
                            , due = Nothing
                            , priceList = ""
                            , priceFrom = ""
                            , cost = 0
                            , vatBp = 0
                            , availability = Nothing
                            }

                        next =
                            { model | rows = model.rows ++ [ row ], next = model.next + 1, product = Select.clear product }

                        ( grid, focus ) =
                            Grid.focusCell (attributes ctx sites currency next) row.id quantityColumn next.grid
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

        SplitMsg inner ->
            SplitButton.update inner model.split |> (\( split, cmd ) -> ( { model | split = split }, Cmd.map SplitMsg cmd, Idle ))

        SaveAndReview ->
            update ctx sites currency env Save { model | review = True } |> (\( m, c, o ) -> ( { m | review = m.saving }, c, o ))

        Save ->
            if model.saving || model.theirs /= Nothing || not (Grid.canSave attrs model.grid) || not (isDirty attrs model) then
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
                            , ( "action", E.string env.action )
                            , ( "revision", E.int env.revision )
                            , ( "fields", E.object [ ( "lines", E.string (E.encode 0 (E.list encodeRow sent)) ) ] )
                            ]
                in
                ( { model | saving = True, sequence = model.sequence + 1, notice = Nothing, rows = sent, grid = Grid.accept attrs model.grid }
                , Api.command id (env.scope env.path) body Api.Records.outcomeDecoder SaveReply
                , Idle
                )

        SaveReply (Ok _) ->
            ( { model | saving = False, answer = MySave, problems = [], review = False }
            , Cmd.none
            , if model.review then
                SavedForReview

              else
                Saved
            )

        SaveReply (Err failure) ->
            if failure.status == 401 then
                ( { model | saving = False, review = False }, Cmd.none, Unauthorized failure )

            else if failure.code == "conflict" then
                ( { model | saving = False, review = False, answer = Refused, problems = [] }, Cmd.none, Stale )

            else
                let
                    found =
                        Dict.toList failure.fields |> List.filterMap (lineProblem model.rows)

                    grid =
                        Grid.rejected attrs (List.map (\( row, column, problem ) -> { row = row, column = column, problem = problem }) found) model.grid

                    summary =
                        List.map (\( row, column, problem ) -> { field = Grid.cellId Ids.string grid row.id column, message = Q.problemLine ctx.locale (position model.rows row) (columnLabel ctx column) problem }) found
                in
                ( { model | saving = False, review = False, grid = grid, problems = summary, cells = List.map (\( row, column, _ ) -> { field = Grid.cellId Ids.string grid row.id column, row = row.id, column = column }) found, notice = Just (Api.message ctx.locale failure) }
                , if List.isEmpty summary then
                    Klar.focus "lines-notice" NoOp

                  else
                    FormLayout.focusSummary "lines-problems" NoOp
                , Idle
                )

        FocusCell id ->
            -- Grid.focusCell, not Klar.focus: the grid keeps its focus in the cell's text box, where a paste lands.
            case List.filter (\cell -> cell.field == id) model.cells of
                cell :: _ ->
                    Grid.focusCell attrs cell.row cell.column model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Idle ))

                [] ->
                    ( model, Klar.focus id NoOp, Idle )

        NoOp ->
            ( model, Cmd.none, Idle )


{-| `P/lookup/products?q=`: 25 hits with the SKU in the label and the state as description.
The answer carries its query, so an answer to an older text is dropped.
-}
findProducts : Env -> String -> Cmd Msg
findProducts env query =
    Api.get (env.scope (Url.Builder.relative [ "lookup", "products" ] [ Url.Builder.string "q" query ]))
        (D.field "items" (D.list (D.map3 (\id label description -> Select.option id label |> Select.withDescription description) (D.field "id" D.string) (D.field "label" D.string) (D.field "description" D.string))))
        (Found query)


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback value =
    case value of
        Just _ ->
            value

        Nothing ->
            fallback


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
    , canReview : Bool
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
        , Maybe.map (conflictView ctx config model.base) model.theirs |> Maybe.withDefault (Html.text "")
        , if config.editable then
            Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Select.view (ProductMsg >> config.toMsg)
                    [ Select.label (Q.addProduct locale)
                    , Select.serverSearch
                    , Select.remote model.found
                    , Select.searchPlaceholder (Q.searchProducts locale)
                    , Select.placeholder (Q.searchProducts locale)
                    , Select.settings ctx.settings
                    ]
                    model.product
                , SplitButton.view (SplitMsg >> config.toMsg)
                    [ SplitButton.primary
                    , SplitButton.loading model.saving
                    , SplitButton.disabled (model.theirs /= Nothing || not (Grid.canSave attrs model.grid) || not (isDirty attrs model))
                    , SplitButton.htmlAttrs (Tooltip.attrs [ Tooltip.shortcut (Shortcut.mod (Shortcut.char 's')), Tooltip.settings ctx.settings ] config.saveLabel)
                    , SplitButton.settings ctx.settings
                    ]
                    { label = config.saveLabel
                    , onClick = config.toMsg Save
                    , items =
                        if config.canReview then
                            [ Menu.item (Q.saveAndRequestReview locale) (config.toMsg SaveAndReview) ]

                        else
                            []
                    }
                    model.split
                ]

          else
            Html.text ""
        , Grid.view (GridMsg >> config.toMsg)
            (if config.editable then
                Grid.onRemove (RemoveLine >> config.toMsg) :: attrs

             else
                readOnlyGrid ctx config.sites config.currency model
            )
            model.grid
        , priceSources ctx rows
        , Stat.row
            ([ Stat.view [ Stat.id "lines-net", Stat.label (T.net locale), Stat.money (money totals.net), Stat.settings ctx.settings ] ]
                ++ List.map (\g -> Stat.view [ Stat.id ("lines-vat-" ++ String.fromInt g.rate), Stat.label (Q.vatAt locale g.rate), Stat.money (money g.vat), Stat.settings ctx.settings ]) totals.vat
                ++ [ Stat.view [ Stat.id "lines-gross", Stat.label (T.gross locale), Stat.money (money totals.gross), Stat.settings ctx.settings ] ]
                ++ (if ctx.can "margin.read" then
                        [ Stat.view [ Stat.id "lines-margin", Stat.label (Q.margin locale), Stat.decimal 1 (Lines.basisPointsToPercent totals.marginBp), Stat.unit "%", Stat.settings ctx.settings ] ]

                    else
                        []
                   )
            )
        ]


{-| Somebody else saved first: what they changed, and the two ways on.
-}
conflictView : Context -> Config msg -> List Row -> List Row -> Html msg
conflictView ctx config base theirs =
    Card.view [ Card.id "lines-conflict", Card.title (Q.conflictTitle ctx.locale) ]
        [ Alert.view
            [ Alert.tone Theme.Warning
            , Alert.settings ctx.settings
            , Alert.actions
                [ Button.view [ Button.primary, Button.small, Button.id "lines-reapply", Button.onClick (config.toMsg Reapply), Button.settings ctx.settings ] (Q.reapply ctx.locale)
                , Button.view [ Button.secondary, Button.small, Button.id "lines-discard", Button.onClick (config.toMsg DiscardMine), Button.settings ctx.settings ] (Q.discardMine ctx.locale)
                ]
            ]
            (Q.conflictText ctx.locale)
        , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
            (theirChanges ctx config.sites config.currency base theirs
                |> List.map (\c -> DescriptionList.text c.label (Q.changedTo ctx.locale c.before c.after))
            )
        ]


{-| Under the grid, per saved line, where its price came from ("Public sector list, valid from
2026-10-01") as the tooltip of the line's info button; `wrap` so screen readers hear it too.
-}
priceSources : Context -> List Row -> Html msg
priceSources ctx rows =
    let
        saved =
            List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> not (String.startsWith "new-" r.id))
    in
    if List.isEmpty saved then
        Html.text ""

    else
        Layout.row [ Layout.gap 2, Layout.wrap ]
            (Html.text (Q.priceSource ctx.locale)
                :: List.map
                    (\( i, r ) ->
                        Tooltip.wrap [ Tooltip.id ("price-source-tip-" ++ r.id), Tooltip.settings ctx.settings ]
                            (Q.source ctx.locale r.priceList (Date.Text.short ctx.locale r.priceFrom))
                            (\tip -> Button.view [ Button.ghost, Button.small, Button.icon Icon.info, Button.id ("price-source-" ++ r.id), Button.htmlAttrs tip, Button.settings ctx.settings ] (Q.priceSourceOf ctx.locale (i + 1)))
                    )
                    saved
            )


formatMoney : Context -> Money.Currency -> Int -> String
formatMoney ctx currency minor =
    Money.fromMinor currency minor |> Maybe.map (Money.toAmountString ctx.locale) |> Maybe.withDefault ""


readOnlyGrid : Context -> List { id : String, name : String } -> Money.Currency -> Model -> List (Grid.Attribute String Row msg)
readOnlyGrid ctx sites currency model =
    [ Grid.ariaLabel (T.lines ctx.locale)
    , Grid.settings ctx.settings
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product ctx.locale, get = .productTitle }
        , Grid.computed siteColumn { header = T.site ctx.locale, get = .site >> Maybe.withDefault "" >> shown ctx sites currency "site" }
        , Grid.computed quantityColumn { header = Q.quantity ctx.locale, get = .quantity >> Maybe.map (round >> String.fromInt) >> Maybe.withDefault "" }
        , Grid.computed priceColumn { header = Q.unitPrice ctx.locale, get = .price >> Maybe.map (formatMoney ctx currency) >> Maybe.withDefault "" }
        , Grid.computed discountColumn { header = Q.discount ctx.locale, get = .discount >> Maybe.map String.fromFloat >> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "net") { header = T.net ctx.locale, get = \r -> Maybe.map (Lines.net >> formatMoney ctx currency) (amounts r) |> Maybe.withDefault "" }
        ]
    ]
