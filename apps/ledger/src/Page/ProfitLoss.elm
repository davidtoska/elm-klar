module Page.ProfitLoss exposing (Model, Msg, comparable, init, update, view)

{-| Profit and loss (screen 19): revenue and costs by section for a range, against the previous
period or the same period last year. The subtotals (gross profit, operating result, result) are a
`Stat` row above the table; every amount, in both columns, links to the account ledger of the
range it was computed over. Range and comparison live in the address; a range that is not whole months has
no budget, so there the comparison is None.
-}

import Api
import Api.Statements exposing (ProfitLoss, Row, Totals)
import Copy.Budget as BC
import Copy.Statements as S
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Ledger.Budget as Sheet
import Page.StatementKit as Kit exposing (Params)
import Route
import Ui exposing (Effect(..))


type alias Model =
    { params : Params
    , data : Remote ProfitLoss
    , table : Table.State Int
    , range : DateRangePicker.State
    }


type Msg
    = Got (Result Api.Failure ProfitLoss)
    | RangeMsg DateRangePicker.Msg
    | CompareChosen String
    | TableMsg Table.Msg
    | Reload


{-| The comparison in force: the address says it, the page defaults to the previous period.
-}
compareOf : Params -> String
compareOf params =
    if params.compare == "" then
        "previous"

    else
        params.compare


{-| The budget is per month, so a range that is not whole months is shown with no comparison, whether
it was picked here or stands in an address.
-}
comparable : Params -> Params
comparable params =
    if params.compare == "budget" && not (Sheet.wholeMonths params.from params.to) then
        { params | compare = "none" }

    else
        params


init : String -> ( Model, Cmd Msg )
init queryText =
    let
        params =
            comparable (Kit.fromQuery queryText)
    in
    ( { params = params, data = Remote.NotAsked |> Remote.refresh, table = Table.init "profit-loss", range = DateRangePicker.setValue (Kit.rangeValue params.from params.to) (DateRangePicker.init "pl-range") }
    , load params
    )


load : Params -> Cmd Msg
load params =
    Ui.get
        ("/api/reports/profit-loss" ++ Kit.query [ ( "from", params.from ), ( "to", params.to ), ( "compare", compareOf params ) ])
        Api.Statements.profitLossDecoder
        Got


address : Params -> String
address params =
    Route.href Route.ProfitLoss ++ Kit.query [ ( "from", params.from ), ( "to", params.to ), ( "compare", compareOf params ) ]


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model
                | data = data
                , range =
                    case result of
                        Ok p ->
                            Kit.showRange p.from p.to model.range

                        Err _ ->
                            model.range
              }
            , Cmd.none
            , effect
            )

        Reload ->
            ( { model | data = Remote.refresh model.data }, load model.params, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        CompareChosen compare ->
            let
                params =
                    model.params
            in
            ( model, Cmd.none, GoTo (address { params | compare = compare, from = shown model .from params.from, to = shown model .to params.to }) )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                params =
                    model.params
            in
            case DateRangePicker.value range |> Maybe.map (Tuple.mapBoth Date.toIso Date.toIso) of
                Just ( from, to ) ->
                    if ( from, to ) == ( shown model .from params.from, shown model .to params.to ) then
                        ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

                    else
                        ( { model | range = range }, Cmd.map RangeMsg cmd, GoTo (address (comparable { params | from = from, to = to })) )

                Nothing ->
                    -- one day of the two, or a period the field refuses: the other day is still to come
                    ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )


{-| The range the server answered for, else the address's.
-}
shown : Model -> (ProfitLoss -> String) -> String -> String
shown model pick fallback =
    Remote.toMaybe model.data |> Maybe.map pick |> Maybe.withDefault fallback



-- VIEW


sectionRank : Row -> Int
sectionRank row =
    case row.section of
        "revenue" ->
            1

        "goods" ->
            2

        "payroll" ->
            3

        "other" ->
            4

        _ ->
            5


columns : Settings -> Bool -> ProfitLoss -> List (Table.Column Row Msg)
columns settings budget p =
    let
        locale =
            Settings.locale settings

        linked from to get =
            \r -> Kit.amountLink settings (Kit.ledgerHref r.accountId from to) (get r)

        change r =
            Money.subtract r.amount r.compare |> Result.withDefault r.amount

        variance r =
            case Money.compare r.amount r.compare of
                GT ->
                    1

                LT ->
                    -1

                EQ ->
                    0
    in
    [ Table.text (Table.columnId "section") (S.colName locale) (\r -> S.section locale r.section) []
    , Table.text (Table.columnId "code") (S.colAccount locale) .code [ Table.width 100 ]
    , Table.text (Table.columnId "name") (S.colName locale) (Kit.nameOf locale) [ Table.minWidth 220 ]
    , Table.money (Table.columnId "amount") (S.colAmount locale) .amount [ Kit.sectionFooter settings "revenue" .amount, Table.cell (linked p.from p.to .amount) ]
    ]
        ++ (if p.compared && budget then
                [ Table.money (Table.columnId "compare")
                    (BC.colBudget locale)
                    .compare
                    [ Kit.sectionFooter settings "revenue" .compare
                    , Table.cell (\r -> Kit.amountLink settings (Route.href (Route.Budget (String.toInt (String.left 4 p.from)))) r.compare)
                    ]
                , Table.money (Table.columnId "change") (S.colChange locale) change [ Kit.sectionFooter settings "revenue" change, Table.cell (change >> Ui.amount settings >> Html.text) ]
                , Table.text (Table.columnId "percent")
                    (S.colChangePercent locale)
                    (\r -> BC.varianceText locale (variance r) (Kit.compareText locale r.amount r.compare))
                    [ Table.unsortable, Table.alignRight ]
                ]

            else if p.compared then
                [ Table.money (Table.columnId "compare") (S.colComparison locale) .compare [ Kit.sectionFooter settings "revenue" .compare, Table.cell (linked p.compareFrom p.compareTo .compare) ]
                , Table.money (Table.columnId "change") (S.colChange locale) change [ Kit.sectionFooter settings "revenue" change, Table.cell (change >> Ui.amount settings >> Html.text) ]
                , Table.text (Table.columnId "percent") (S.colChangePercent locale) (\r -> Kit.compareText locale r.amount r.compare) [ Table.unsortable, Table.alignRight ]
                ]

            else
                []
           )


compareOptions : Settings -> Bool -> List (SegmentedControl.Option String)
compareOptions settings wholeMonths =
    let
        locale =
            Settings.locale settings

        budget =
            SegmentedControl.option "budget" (BC.compareBudget locale)
    in
    [ SegmentedControl.option "none" (S.compareNone locale)
    , SegmentedControl.option "previous" (S.comparePrevious locale)
    , SegmentedControl.option "lastYear" (S.compareLastYear locale)
    , if wholeMonths then
        budget

      else
        SegmentedControl.disabledOption budget
    ]


statRow : Settings -> Remote ProfitLoss -> Html msg
statRow settings remote =
    let
        locale =
            Settings.locale settings

        tile id label pick =
            Stat.view
                [ Stat.remote remote
                    (\p ->
                        [ Stat.label label
                        , Stat.id id
                        , Stat.settings settings
                        ]
                            ++ (if p.compared then
                                    [ Stat.moneyChange { current = pick p.totals, previous = pick p.compareTotals } ]

                                else
                                    [ Stat.money (pick p.totals) ]
                               )
                    )
                , Stat.settings settings
                ]
    in
    Stat.row
        [ tile "pl-revenue" (S.section locale "revenue") .revenue
        , tile "pl-gross" (S.subtotalGross locale) .grossProfit
        , tile "pl-operating" (S.subtotalOperating locale) .operatingResult
        , tile "pl-result" (S.subtotalResult locale) .result
        ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.data

        monthsOnly =
            Sheet.wholeMonths (shown model .from model.params.from) (shown model .to model.params.to)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = S.profitLoss locale, subtitle = S.profitLossIntro locale, back = Nothing, actions = [], badges = [] }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ DateRangePicker.view RangeMsg
                [ DateRangePicker.label (S.rangeLabel locale), DateRangePicker.settings settings ]
                model.range
            , SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (S.compareLabel locale)
                , SegmentedControl.id "pl-compare"
                , SegmentedControl.options (compareOptions settings monthsOnly)
                , SegmentedControl.selected (compareOf model.params)
                , SegmentedControl.onChange CompareChosen
                ]
            , Button.view
                [ Button.settings settings
                , Button.id "pl-export"
                , Button.icon Icon.download
                , Button.href
                    (Link.serverFile
                        { url = "/api/reports/profit-loss/export.csv" ++ Kit.query [ ( "from", shown model .from model.params.from ), ( "to", shown model .to model.params.to ), ( "compare", compareOf model.params ) ]
                        , fileName = "profit-loss.csv"
                        }
                    )
                ]
                (S.exportCsv locale)
            ]
        , if monthsOnly then
            Html.text ""

          else
            Text.caption (BC.compareBudgetNeedsMonths locale)
        , statRow settings model.data
        , Table.view TableMsg
            [ Table.ariaLabel (S.profitLoss locale)
            , Table.settings settings
            , Table.columns (columns settings (compareOf model.params == "budget") (loaded |> Maybe.withDefault empty))
            , Table.rowId Ids.int .accountId
            , Table.remote (Remote.map .rows model.data)
            , Table.onRetry Reload
            , Table.groupBy (Table.columnId "section")
            , Table.groupOrder sectionRank
            , Table.unpaged
            , Table.emptyState [ EmptyState.title (S.noPostings locale) ]
            ]
            model.table
        ]


empty : ProfitLoss
empty =
    { from = "", to = "", rows = [], compared = False, compareFrom = "", compareTo = "", totals = zeroTotals, compareTotals = zeroTotals }


zeroTotals : Totals
zeroTotals =
    let
        z =
            Money.zero Money.nok
    in
    { revenue = z, goods = z, grossProfit = z, payroll = z, other = z, operatingResult = z, financial = z, result = z }
