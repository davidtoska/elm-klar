module Page.TrialBalance exposing (Model, Msg, init, update, view)

{-| The trial balance (screen 18): every account with its opening balance, the movement of
the range and its closing balance, grouped by account class, with a badge that says whether the
books balance. Every amount is a link to the account ledger of the same range. The range lives
in the address (`/reports/trial-balance?from=2026-01-01&to=2026-12-31`). `/print/report/trial-balance`
is the same figures as a plain table without the shell.
-}

import Api
import Api.Statements exposing (Trial, TrialRow)
import Copy.Statements as S
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Page.ListKit as ListKit
import Page.PrintKit as PrintKit
import Page.StatementKit as Kit exposing (Params)
import Route
import Ui exposing (Effect(..))


type alias Model =
    { params : Params
    , trial : Remote Trial
    , table : Table.State Int
    , range : DateRangePicker.State
    , print : Bool
    }


type Msg
    = Got Params (Result Api.Failure Trial)
    | RangeMsg DateRangePicker.Msg
    | TableMsg Table.Msg
    | Reload
    | PrintClicked


init : Bool -> String -> ( Model, Cmd Msg )
init print queryText =
    let
        params =
            Kit.fromQuery queryText
    in
    ( { params = params, trial = Remote.NotAsked |> Remote.refresh, table = Table.init "trial-balance", range = DateRangePicker.setValue (Kit.rangeValue params.from params.to) (DateRangePicker.init "trial-range"), print = print }
    , load params
    )


load : Params -> Cmd Msg
load params =
    Ui.get ("/api/reports/trial-balance" ++ Kit.query [ ( "from", params.from ), ( "to", params.to ) ]) Api.Statements.trialDecoder (Got params)


{-| The period on the screen: the one the server answered for, since the address may name none.
-}
shown : Model -> ( String, String )
shown model =
    Remote.toMaybe model.trial |> Maybe.map (\t -> ( t.from, t.to )) |> Maybe.withDefault ( model.params.from, model.params.to )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got asked result ->
            if asked /= model.params then
                -- the report of a period that is left behind
                ( model, Cmd.none, NoEffect )

            else
                answered result model

        Reload ->
            ( { model | trial = Remote.refresh model.trial }, load model.params, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        PrintClicked ->
            ( model, Cmd.none, PrintDocument )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            ( { model | range = range }
            , Cmd.map RangeMsg cmd
            , case ListKit.newPeriod (shown model) range of
                Just ( from, to ) ->
                    GoTo (Route.href Route.TrialBalance ++ Kit.query [ ( "from", from ), ( "to", to ) ])

                Nothing ->
                    NoEffect
            )


answered : Result Api.Failure Trial -> Model -> ( Model, Cmd Msg, Effect )
answered result model =
    let
        ( trial, effect ) =
            Ui.settle model.trial result
    in
    ( { model
        | trial = trial
        , range =
            case result of
                Ok t ->
                    Kit.showRange t.from t.to model.range

                Err _ ->
                    model.range
      }
    , Cmd.none
    , effect
    )



-- VIEW


classKey : TrialRow -> String
classKey row =
    String.left 1 row.code


classRank : TrialRow -> Int
classRank row =
    String.toInt (classKey row) |> Maybe.withDefault 9


classLabel : Settings -> String -> String
classLabel settings key =
    let
        locale =
            Settings.locale settings
    in
    key ++ "xxx " ++ S.section locale (sectionOf key)


sectionOf : String -> String
sectionOf key =
    case key of
        "1" ->
            "asset"

        "2" ->
            "liability"

        "3" ->
            "revenue"

        "4" ->
            "goods"

        "5" ->
            "payroll"

        "8" ->
            "financial"

        _ ->
            "other"


columns : Settings -> Trial -> List (Table.Column TrialRow Msg)
columns settings trial =
    let
        locale =
            Settings.locale settings

        amount name get id =
            Table.money (Table.columnId id) name get [ Table.footerSum, Table.cell (\r -> Kit.amountLink settings (Kit.ledgerHref r.accountId trial.from trial.to) (get r)) ]
    in
    [ Table.text (Table.columnId "class") (S.colAccount locale) (\r -> classLabel settings (classKey r)) []
    , Table.text (Table.columnId "code") (S.colAccount locale) .code [ Table.width 100 ]
    , Table.text (Table.columnId "name") (S.colName locale) (Kit.nameOf locale) [ Table.minWidth 220 ]
    , amount (S.colOpening locale) .opening "opening"
    , amount (S.colDebit locale) .debit "debit"
    , amount (S.colCredit locale) .credit "credit"
    , amount (S.colClosing locale) .closing "closing"
    ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    if model.print then
        printView settings model

    else
        Layout.stack [ Layout.gap 4 ]
            [ Ui.pageHeader settings
                { title = S.trialBalance locale
                , subtitle = S.trialBalanceIntro locale
                , back = Nothing
                , actions =
                    [ Button.view [ Button.settings settings, Button.id "trial-print", Button.icon Icon.receipt, Button.href (Link.internal (Route.href Route.PrintTrialBalance ++ Kit.query [ ( "from", model.params.from ), ( "to", model.params.to ) ])) ] (S.printWord locale) ]
                , badges = Remote.toMaybe model.trial |> Maybe.map (\t -> [ balancedBadge settings t ]) |> Maybe.withDefault []
                }
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ DateRangePicker.view RangeMsg
                    [ DateRangePicker.label (S.rangeLabel locale)
                    , DateRangePicker.settings settings
                    ]
                    model.range
                , Button.view
                    [ Button.settings settings
                    , Button.id "trial-export"
                    , Button.icon Icon.download
                    , Button.href (Link.serverFile { url = "/api/reports/trial-balance/export.csv" ++ Kit.query [ ( "from", model.params.from ), ( "to", model.params.to ) ], fileName = "trial-balance.csv" })
                    ]
                    (S.exportCsv locale)
                ]
            , Table.view TableMsg
                (tableAttributes settings model)
                model.table
            ]


tableAttributes : Settings -> Model -> List (Table.Attribute Int TrialRow Msg)
tableAttributes settings model =
    let
        locale =
            Settings.locale settings
    in
    [ Table.ariaLabel (S.trialBalance locale)
    , Table.settings settings
    , Table.columns (columns settings (Remote.toMaybe model.trial |> Maybe.withDefault emptyTrial))
    , Table.rowId Ids.int .accountId
    , Table.remote (Remote.map .rows model.trial)
    , Table.onRetry Reload
    , Table.groupBy (Table.columnId "class")
    , Table.groupOrder classRank
    , Table.unpaged
    , Table.emptyState [ EmptyState.title (S.noPostings locale) ]
    ]


emptyTrial : Trial
emptyTrial =
    { from = "", to = "", rows = [], debit = zero, credit = zero, balanced = True, difference = zero }


zero : Money.Money
zero =
    Money.zero Money.nok


balancedBadge : Settings -> Trial -> Html msg
balancedBadge settings t =
    let
        locale =
            Settings.locale settings
    in
    Kit.statusBadge t.balanced
        (if t.balanced then
            S.balanced locale

         else
            S.notBalanced locale (Ui.amount settings t.difference)
        )


printView : Settings -> Model -> Html Msg
printView settings model =
    let
        locale =
            Settings.locale settings

        header attrs cell =
            Html.th (Attributes.scope "col" :: attrs) [ Html.text cell ]

        money m =
            Html.td [ Attributes.class "num" ] [ Html.text (Ui.amount settings m) ]
    in
    PrintKit.page { settings = settings, label = S.printNow locale, onPrint = PrintClicked }
        [ Html.h1 [] [ Html.text (S.trialBalance locale) ]
        , case model.trial of
            Remote.Loaded t ->
                PrintKit.table (S.trialBalance locale)
                    [ Html.caption [ Attributes.class "print-caption" ]
                        [ Html.text (Ui.date settings t.from ++ " - " ++ Ui.date settings t.to) ]
                    , Html.thead [] [ Html.tr [] (List.map (header []) [ S.colAccount locale, S.colName locale ] ++ List.map (header [ Attributes.class "num" ]) [ S.colOpening locale, S.colDebit locale, S.colCredit locale, S.colClosing locale ]) ]
                    , Html.tbody []
                        (List.map
                            (\r ->
                                Html.tr [ Attributes.class "print-row" ]
                                    [ Html.td [] [ Html.text r.code ], Html.td [] [ Html.text (Kit.nameOf locale r) ], money r.opening, money r.debit, money r.credit, money r.closing ]
                            )
                            t.rows
                            ++ [ Html.tr [ Attributes.class "print-row" ]
                                    [ Html.td [] [], Html.td [] [ Html.text (S.balanced locale) ], Html.td [] [], money t.debit, money t.credit, Html.td [] [] ]
                               ]
                        )
                    ]

            _ ->
                Html.text ""
        ]
