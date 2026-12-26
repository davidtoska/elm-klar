module Page.BalanceSheet exposing (Model, Msg, init, update, view)

{-| The balance sheet (screen 20): assets, liabilities and equity at a date against a comparison
date. Equity has two computed lines (retained earnings of prior years, result this year) that
come from the revenue and expense accounts and so have no ledger to open; every account amount
links to its ledger up to the date. A badge shows "Balanced" when assets equal equity plus
liabilities. The date and the comparison live in the address.
-}

import Api
import Api.Statements exposing (BalanceSheet, Row)
import Copy.Statements as S
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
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
import Page.StatementKit as Kit exposing (Params)
import Route
import Ui exposing (Effect(..))


type alias Model =
    { params : Params
    , data : Remote BalanceSheet
    , table : Table.State Int
    , date : DatePicker.State
    }


type Msg
    = Got Params (Result Api.Failure BalanceSheet)
    | DateMsg DatePicker.Msg
    | CompareChosen String
    | TableMsg Table.Msg
    | Reload


compareOf : Params -> String
compareOf params =
    if params.compare == "" then
        "lastYear"

    else
        params.compare


init : String -> ( Model, Cmd Msg )
init queryText =
    let
        params =
            Kit.fromQuery queryText
    in
    ( { params = params, data = Remote.NotAsked |> Remote.refresh, table = Table.init "balance-sheet", date = DatePicker.setValue (Date.fromIso params.at) (DatePicker.init "bs-date") }
    , load params
    )


load : Params -> Cmd Msg
load params =
    Ui.get ("/api/reports/balance-sheet" ++ Kit.query [ ( "at", params.at ), ( "compare", compareOf params ) ]) Api.Statements.balanceSheetDecoder (Got params)


address : Params -> String
address params =
    Route.href Route.BalanceSheet ++ Kit.query [ ( "at", params.at ), ( "compare", compareOf params ) ]


shownAt : Model -> String
shownAt model =
    Remote.toMaybe model.data |> Maybe.map .at |> Maybe.withDefault model.params.at


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got asked result ->
            if asked /= model.params then
                -- the report of a day that is left behind
                ( model, Cmd.none, NoEffect )

            else
                answered result model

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
            ( model, Cmd.none, GoTo (address { params | compare = compare, at = shownAt model }) )

        DateMsg inner ->
            let
                ( date, cmd ) =
                    DatePicker.update inner model.date

                picked =
                    DatePicker.value date |> Maybe.map Date.toIso |> Maybe.withDefault ""

                params =
                    model.params
            in
            if picked /= "" && picked /= shownAt model then
                ( { model | date = date }, Cmd.map DateMsg cmd, GoTo (address { params | at = picked }) )

            else
                ( { model | date = date }, Cmd.map DateMsg cmd, NoEffect )


answered : Result Api.Failure BalanceSheet -> Model -> ( Model, Cmd Msg, Effect )
answered result model =
    let
        ( data, effect ) =
            Ui.settle model.data result
    in
    ( { model
        | data = data
        , date =
            case result of
                Ok b ->
                    Kit.showDay b.at model.date

                Err _ ->
                    model.date
      }
    , Cmd.none
    , effect
    )



-- VIEW


sectionRank : Row -> Int
sectionRank row =
    case row.section of
        "asset" ->
            1

        "liability" ->
            2

        _ ->
            3


{-| The accounts plus the two computed equity lines (ids below 1: no ledger behind them).
-}
rowsOf : Settings -> BalanceSheet -> List Row
rowsOf settings b =
    let
        locale =
            Settings.locale settings

        computed id name amount compare =
            { accountId = id, code = "", name = name, nameNb = name, section = "equity", amount = amount, compare = compare }
    in
    b.rows
        ++ [ computed -1 (S.retainedPrior locale) b.retainedPrior b.compareRetainedPrior
           , computed -2 (S.resultYear locale) b.resultYear b.compareResultYear
           ]


columns : Settings -> BalanceSheet -> List (Table.Column Row Msg)
columns settings b =
    let
        locale =
            Settings.locale settings

        linked at get =
            \r ->
                if r.accountId > 0 then
                    Kit.amountLink settings (Kit.ledgerHref r.accountId "" at) (get r)

                else
                    Html.text (Ui.amount settings (get r))
    in
    [ Table.text (Table.columnId "section") (S.colName locale) (\r -> S.section locale r.section) []
    , Table.text (Table.columnId "code") (S.colAccount locale) .code [ Table.width 100 ]
    , Table.text (Table.columnId "name") (S.colName locale) (Kit.nameOf locale) [ Table.minWidth 240 ]
    , Table.money (Table.columnId "amount") (Ui.date settings b.at) .amount [ Kit.sectionFooter settings "asset" .amount, Table.cell (linked b.at .amount) ]
    ]
        ++ (if b.compared then
                [ Table.money (Table.columnId "compare") (Ui.date settings b.compareAt) .compare [ Kit.sectionFooter settings "asset" .compare, Table.cell (linked b.compareAt .compare) ] ]

            else
                []
           )


compareOptions : Settings -> List (SegmentedControl.Option String)
compareOptions settings =
    let
        locale =
            Settings.locale settings
    in
    [ SegmentedControl.option "none" (S.compareNone locale)
    , SegmentedControl.option "lastMonth" (S.compareLastMonth locale)
    , SegmentedControl.option "lastYear" (S.compareLastYear locale)
    ]


tile : Settings -> Remote BalanceSheet -> String -> String -> (BalanceSheet -> Money) -> (BalanceSheet -> Money) -> Html msg
tile settings remote id label now before =
    Stat.view
        [ Stat.remote remote
            (\b ->
                [ Stat.label label, Stat.id id, Stat.settings settings ]
                    ++ (if b.compared then
                            [ Stat.moneyChange { current = now b, previous = before b } ]

                        else
                            [ Stat.money (now b) ]
                       )
            )
        , Stat.settings settings
        ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        loaded =
            Remote.toMaybe model.data

        badge =
            loaded
                |> Maybe.map
                    (\b ->
                        [ Kit.statusBadge b.balanced
                            (if b.balanced then
                                S.balanced locale ++ ": " ++ S.checkEquation locale

                             else
                                S.notBalanced locale (Ui.amount settings b.difference)
                            )
                        ]
                    )
                |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = S.balanceSheet locale, subtitle = S.balanceSheetIntro locale, back = Nothing, actions = [], badges = badge }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ DatePicker.view DateMsg [ DatePicker.label (S.atLabel locale), DatePicker.settings settings ] model.date
            , SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (S.compareLabel locale)
                , SegmentedControl.id "bs-compare"
                , SegmentedControl.options (compareOptions settings)
                , SegmentedControl.selected (compareOf model.params)
                , SegmentedControl.onChange CompareChosen
                ]
            , Button.view
                [ Button.settings settings
                , Button.id "bs-export"
                , Button.icon Icon.download
                , Button.href
                    (Link.serverFile
                        { url = "/api/reports/balance-sheet/export.csv" ++ Kit.query [ ( "at", shownAt model ), ( "compare", compareOf model.params ) ]
                        , fileName = "balance-sheet.csv"
                        }
                    )
                ]
                (S.exportCsv locale)
            ]
        , Stat.row
            [ tile settings model.data "bs-assets" (S.assetsWord locale) .assets .compareAssets
            , tile settings model.data "bs-liabilities" (S.liabilitiesWord locale) .liabilities .compareLiabilities
            , tile settings model.data "bs-equity" (S.equityWord locale) .equity .compareEquity
            ]
        , Table.view TableMsg
            [ Table.ariaLabel (S.balanceSheet locale)
            , Table.settings settings
            , Table.columns (columns settings (loaded |> Maybe.withDefault empty))
            , Table.rowId Ids.int .accountId
            , Table.remote (Remote.map (rowsOf settings) model.data)
            , Table.onRetry Reload
            , Table.groupBy (Table.columnId "section")
            , Table.groupOrder sectionRank
            , Table.unpaged
            , Table.emptyState [ EmptyState.title (S.noPostings locale) ]
            ]
            model.table
        ]


empty : BalanceSheet
empty =
    let
        z =
            Money.zero Money.nok
    in
    { at = "", rows = [], compared = False, compareAt = "", retainedPrior = z, resultYear = z, compareRetainedPrior = z, compareResultYear = z, assets = z, liabilities = z, equity = z, compareAssets = z, compareLiabilities = z, compareEquity = z, balanced = True, difference = z }
