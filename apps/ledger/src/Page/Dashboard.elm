module Page.Dashboard exposing (Model, Msg, init, update, view)

{-| The dashboard: key figures, revenue against expenses by month (a chart on a time axis),
receivables by age (a bar chart) and the periods that are still open. Each part loads on its
own, so one failure does not hide the rest, and each has its own retry.
-}

import Api
import Api.Json
import Api.Reports
import Copy
import Copy.Reports as Reports
import Html exposing (Html)
import Klar
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { figures : Remote Api.Reports.Dashboard
    , periods : Remote ( List Api.Reports.Period, Int )
    }


type Msg
    = GotFigures (Result Api.Failure Api.Reports.Dashboard)
    | GotPeriods (Result Api.Failure ( List Api.Reports.Period, Int ))
    | ReloadFigures
    | ReloadPeriods
    | NoOp


init : ( Model, Cmd Msg )
init =
    ( { figures = Remote.NotAsked |> Remote.refresh
      , periods = Remote.NotAsked |> Remote.refresh
      }
    , Cmd.batch [ loadFigures, loadPeriods ]
    )


loadFigures : Cmd Msg
loadFigures =
    Ui.get "/api/reports/dashboard" Api.Reports.dashboardDecoder GotFigures


loadPeriods : Cmd Msg
loadPeriods =
    Ui.get "/api/periods?status=open&sort=label&dir=asc&pageSize=4" (Api.Json.itemsDecoder Api.Reports.periodDecoder) GotPeriods


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotFigures result ->
            let
                ( loaded, effect ) =
                    Ui.settle model.figures result
            in
            ( { model | figures = loaded }, Cmd.none, effect )

        GotPeriods result ->
            let
                ( periods, effect ) =
                    Ui.settle model.periods result
            in
            ( { model | periods = periods }, Cmd.none, effect )

        ReloadFigures ->
            ( { model | figures = Remote.refresh model.figures }
            , Cmd.batch [ loadFigures, Klar.focus "dashboard-figures" NoOp ]
            , NoEffect
            )

        ReloadPeriods ->
            ( { model | periods = Remote.refresh model.periods }
            , Cmd.batch [ loadPeriods, Klar.focus "dashboard-periods" NoOp ]
            , NoEffect
            )



-- VIEW


{-| Whole kroner for a chart axis and its tooltip.
-}
kroner : Settings -> Float -> String
kroner settings value =
    Money.fromMinor Money.nok (round (value * 100))
        |> Maybe.map (Money.toAmountString (Settings.locale settings))
        |> Maybe.withDefault (String.fromFloat value)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = Copy.dashboard (Settings.locale settings)
            , subtitle =
                model.figures
                    |> Remote.toMaybe
                    |> Maybe.map (\d -> Reports.dashAsOf (Settings.locale settings) ++ " " ++ Ui.date settings d.asOf)
                    |> Maybe.withDefault ""
            , back = Nothing
            , actions = []
            , badges = []
            }
        , Card.view [ Card.title (Reports.dashFigures (Settings.locale settings)), Card.headingLevel 2, Card.id "dashboard-figures" ]
            (RemoteView.view
                [ RemoteView.onRetry ReloadFigures, RemoteView.loadingLabel (Copy.loading (Settings.locale settings)), RemoteView.settings settings ]
                model.figures
                (\d -> [ figures settings d ])
            )
        , Layout.grid [ Layout.columns 2, Layout.gap 4 ]
            [ Card.view [ Card.title (Reports.dashRevenueExpenses (Settings.locale settings)), Card.headingLevel 2 ]
                [ revenueChart settings model.figures ]
            , Card.view [ Card.title (Reports.dashAged (Settings.locale settings)), Card.headingLevel 2 ]
                [ agedChart settings model.figures ]
            ]
        , Card.view [ Card.title (Reports.dashOpenPeriods (Settings.locale settings)), Card.headingLevel 2, Card.id "dashboard-periods" ]
            (RemoteView.view
                [ RemoteView.onRetry ReloadPeriods
                , RemoteView.loadingLabel (Copy.loading (Settings.locale settings))
                , RemoteView.emptyState [ EmptyState.title (Reports.dashNoPeriods (Settings.locale settings)) ]
                , RemoteView.settings settings
                ]
                model.periods
                (\( rows, _ ) ->
                    if List.isEmpty rows then
                        []

                    else
                        [ ListItem.list [ ListItem.ariaLabel (Reports.dashOpenPeriods (Settings.locale settings)) ]
                            (List.map (periodItem settings) rows)
                        , Link.view [ Link.settings settings ] (Link.internal (Route.href Route.Periods)) (Reports.dashAllPeriods (Settings.locale settings))
                        ]
                )
            )
        ]


figures : Settings -> Api.Reports.Dashboard -> Html Msg
figures settings d =
    Stat.row
        [ Stat.view [ Stat.label (Reports.dashCash (Settings.locale settings)), Stat.money d.cash, Stat.settings settings ]
        , Stat.view [ Stat.label (Reports.dashReceivables (Settings.locale settings)), Stat.money d.receivables, Stat.settings settings ]
        , Stat.view
            [ Stat.label (Reports.dashOverdue (Settings.locale settings))
            , Stat.money d.overdueTotal
            , Stat.caption (String.fromInt d.overdueCount ++ " " ++ Reports.dashInvoicesWord (Settings.locale settings))
            , Stat.settings settings
            ]
        , Stat.view [ Stat.label (Reports.dashClosingPeriods (Settings.locale settings)), Stat.int d.closingPeriods, Stat.settings settings ]
        , Stat.view [ Stat.label (Reports.dashDrafts (Settings.locale settings)), Stat.int d.draftInvoices, Stat.settings settings ]
        , Stat.view [ Stat.label (Reports.dashUnmatched (Settings.locale settings)), Stat.int d.unmatchedBank, Stat.settings settings ]
        ]


revenueChart : Settings -> Remote Api.Reports.Dashboard -> Html Msg
revenueChart settings remote =
    Chart.lineRemote
        [ Chart.id "dashboard-revenue"
        , Chart.ariaLabel (Reports.dashRevenueExpenses (Settings.locale settings))
        , Chart.valueFormat (kroner settings)
        , Chart.legend
        , Chart.onRetry ReloadFigures
        , Chart.emptyText (Reports.chartEmpty (Settings.locale settings))
        , Chart.settings settings
        ]
        (Remote.map
            (\d ->
                let
                    months =
                        d.months |> List.filterMap (\m -> Date.fromIso (m.month ++ "-01") |> Maybe.map (\day -> ( day, m )))

                    major money =
                        toFloat (Money.toMinor money) / 100
                in
                Chart.byDate (List.map Tuple.first months)
                    [ Chart.series (Reports.dashRevenue (Settings.locale settings)) (List.map (\( _, m ) -> major m.revenue) months)
                        |> Chart.withTone Theme.Success
                    , Chart.series (Reports.dashExpenses (Settings.locale settings)) (List.map (\( _, m ) -> major m.expenses) months)
                        |> Chart.withTone Theme.Danger
                        |> Chart.dashed
                    ]
            )
            remote
        )


agedChart : Settings -> Remote Api.Reports.Dashboard -> Html Msg
agedChart settings remote =
    Chart.barRemote
        [ Chart.id "dashboard-aged"
        , Chart.ariaLabel (Reports.dashAged (Settings.locale settings))
        , Chart.valueFormat (kroner settings)
        , Chart.valueLabels
        , Chart.hideLegend
        , Chart.onRetry ReloadFigures
        , Chart.emptyText (Reports.chartEmpty (Settings.locale settings))
        , Chart.settings settings
        ]
        (Remote.map
            (\d ->
                Chart.byCategory (List.map (\b -> ageName settings b.label) d.aged)
                    [ Chart.series (Reports.dashReceivables (Settings.locale settings)) (List.map (\b -> toFloat (Money.toMinor b.amount) / 100) d.aged)
                        |> Chart.withTone Theme.Info
                    ]
            )
            remote
        )


ageName : Settings -> String -> String
ageName settings label =
    Reports.ageBucket (Settings.locale settings) label


periodItem : Settings -> Api.Reports.Period -> Html Msg
periodItem settings p =
    ListItem.view
        [ ListItem.href (Route.href Route.Periods)
        , ListItem.secondary (Ui.date settings p.start ++ " - " ++ Ui.date settings p.end)
        ]
        p.label
