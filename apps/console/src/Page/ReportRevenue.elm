module Page.ReportRevenue exposing (Model, Msg, enter, init, update, view)

{-| The revenue report (screen 39): MRR movements per month as a stacked bar and a table with a
`footerSum` row, a `DateRangePicker` snapped to whole months (at most 24) and a `ToggleGroup`
for NOK or per currency. The range, the currency and the month list live in the address. The
chart's net change, the table's footer and the API's `total` are the same figure.
-}

import Api
import Api.Reports as Reports exposing (Currency(..), Group, Revenue, RevenueMonth)
import Context exposing (Context, Out(..))
import Copy.Reports as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.ToggleGroup as ToggleGroup
import Route
import Ui


type alias Model =
    { picker : DateRangePicker.State
    , currency : Currency
    , data : Remote Revenue
    , rangeError : Maybe String
    , table : Table.State String
    , groupTables : Dict String (Table.State String)
    , ratesTable : Table.State String
    , shown : Maybe String
    , ticket : Int
    , query : String
    }


type Msg
    = PickerMsg DateRangePicker.Msg
    | CurrencyChosen (Maybe Currency)
    | Got Int (Result Api.Failure Revenue)
    | Retry
    | LastTwelve
    | TableMsg Table.Msg
    | GroupTableMsg String Table.Msg
    | RatesMsg Table.Msg


init : Model
init =
    { picker = DateRangePicker.init "report-revenue-range"
    , currency = Nok
    , data = Remote.NotAsked
    , rangeError = Nothing
    , table = Table.init "report-revenue-table"
    , groupTables = Dict.empty
    , ratesTable = Table.init "report-revenue-rates"
    , shown = Nothing
    , ticket = 0
    , query = ""
    }


currencyKey : Currency -> String
currencyKey currency =
    case currency of
        Nok ->
            "nok"

        Each ->
            "each"


{-| The address of a range and a currency.
-}
address : String -> String -> Currency -> String
address from to currency =
    Route.href Route.ReportRevenue
        ++ (if String.isEmpty from || String.isEmpty to then
                "?currency=" ++ currencyKey currency

            else
                "?from=" ++ from ++ "&to=" ++ to ++ "&currency=" ++ currencyKey currency
           )


monthDate : String -> Maybe Date.Date
monthDate text =
    Date.fromIso (text ++ "-01")


monthEnd : String -> Maybe Date.Date
monthEnd text =
    monthDate text |> Maybe.map Date.endOfMonth


isoMonth : Date.Date -> String
isoMonth date =
    String.left 7 (Date.toIso date)


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        from =
            Reports.param "from" query

        to =
            Reports.param "to" query

        currency =
            if Reports.param "currency" query == "each" then
                Each

            else
                Nok

        key =
            from ++ "|" ++ to ++ "|" ++ currencyKey currency

        picker =
            case ( monthDate from, monthEnd to ) of
                ( Just a, Just b ) ->
                    DateRangePicker.setValue (Just ( a, b )) model.picker

                _ ->
                    model.picker
    in
    if model.shown == Just key && not (Remote.isNotAsked model.data) then
        ( { model | currency = currency }, Cmd.none, [] )

    else
        fetch context { model | picker = picker, currency = currency, shown = Just key, query = query }


fetch : Context -> Model -> ( Model, Cmd Msg, List Out )
fetch context model =
    let
        ticket =
            model.ticket + 1

        pairs =
            List.filter (\( _, v ) -> v /= "")
                [ ( "from", Reports.param "from" model.query )
                , ( "to", Reports.param "to" model.query )
                , ( "currency", currencyKey model.currency )
                ]
                |> List.map (\( k, v ) -> k ++ "=" ++ v)
                |> String.join "&"
    in
    ( { model | ticket = ticket, data = Remote.refresh (loadingOrKept model.data), rangeError = Nothing }
    , Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/reports/revenue?" ++ pairs
        , key = ""
        , body = Nothing
        , decoder = Reports.revenueDecoder
        , toMsg = Got ticket
        }
    , []
    )


loadingOrKept : Remote a -> Remote a
loadingOrKept remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        _ ->
            remote


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        PickerMsg inner ->
            let
                before =
                    DateRangePicker.value model.picker

                ( picker, cmd ) =
                    DateRangePicker.update inner model.picker

                after =
                    DateRangePicker.value picker
            in
            if after /= before then
                case after of
                    Just ( a, b ) ->
                        ( { model | picker = DateRangePicker.setValue (Just ( Date.startOfMonth a, Date.endOfMonth b )) picker }
                        , Cmd.map PickerMsg cmd
                        , [ Go (address (isoMonth a) (isoMonth b) model.currency) ]
                        )

                    Nothing ->
                        ( { model | picker = picker }, Cmd.map PickerMsg cmd, [] )

            else
                ( { model | picker = picker }, Cmd.map PickerMsg cmd, [] )

        CurrencyChosen (Just currency) ->
            ( model, Cmd.none, [ Go (address (Reports.param "from" model.query) (Reports.param "to" model.query) currency) ] )

        CurrencyChosen Nothing ->
            ( model, Cmd.none, [] )

        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok revenue ->
                        ( { model
                            | data = Remote.settle model.data (Ok revenue)
                            , picker =
                                case DateRangePicker.value model.picker of
                                    Just _ ->
                                        model.picker

                                    Nothing ->
                                        case ( monthDate revenue.from, monthEnd revenue.to ) of
                                            ( Just a, Just b ) ->
                                                DateRangePicker.setValue (Just ( a, b )) model.picker

                                            _ ->
                                                model.picker
                          }
                        , Cmd.none
                        , []
                        )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            case ( failure.status, Api.fieldMessage "range" failure ) of
                                ( 422, Just message ) ->
                                    ( { model
                                        | rangeError = Just message
                                        , data =
                                            case Remote.toMaybe model.data of
                                                Just old ->
                                                    Remote.Loaded old

                                                Nothing ->
                                                    Remote.settle model.data (Err (Api.toProblem failure))
                                      }
                                    , Cmd.none
                                    , []
                                    )

                                _ ->
                                    ( { model | data = Remote.settle model.data (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            fetch context model

        LastTwelve ->
            ( model, Cmd.none, [ Go (address "" "" model.currency) ] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        GroupTableMsg key inner ->
            let
                ( table, cmd ) =
                    Table.update inner (Dict.get key model.groupTables |> Maybe.withDefault (Table.init ("report-revenue-" ++ key)))
            in
            ( { model | groupTables = Dict.insert key table model.groupTables }, Cmd.map (GroupTableMsg key) cmd, [] )

        RatesMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.ratesTable
            in
            ( { model | ratesTable = table }, Cmd.map RatesMsg cmd, [] )


money : String -> Int -> Money
money code minor =
    let
        currency =
            Money.currency code |> Maybe.withDefault Money.nok
    in
    Money.fromMinor currency minor |> Maybe.withDefault (Money.zero currency)


columns : Context -> String -> List (Table.Column RevenueMonth Msg)
columns context code =
    let
        locale =
            Settings.locale context.settings

        col id label field =
            Table.money (Table.columnId id) label (\m -> money code (field m)) [ Table.unsortable ]
    in
    [ Table.text (Table.columnId "month") (Texts.colMonth locale) .month [ Table.width 110, Table.unsortable ]
    , col "opening" (Texts.colOpening locale) .opening
    , col "new" (Texts.colNew locale) .new
    , col "expansion" (Texts.colExpansion locale) .expansion
    , col "contraction" (Texts.colContraction locale) .contraction
    , col "churn" (Texts.colChurn locale) .churn
    , col "reactivation" (Texts.colReactivation locale) .reactivation
    , Table.money (Table.columnId "net") (Texts.colNet locale) (\m -> money code m.net) [ Table.unsortable, Table.footerSum ]
    , col "closing" (Texts.colClosing locale) .closing
    ]


monthTable : Context -> String -> String -> (Table.Msg -> Msg) -> Table.State String -> List RevenueMonth -> Html Msg
monthTable context id code toMsg state months =
    Table.view toMsg
        [ Table.ariaLabel (Texts.tableLabel (Settings.locale context.settings))
        , Table.settings context.settings
        , Table.unpaged
        , Table.columns (columns context code)
        , Table.remote (Remote.Loaded months)
        , Table.rowId Ids.string .month
        ]
        state
        |> (\table -> Html.div [ Attr.id id ] [ table ])


chart : Context -> Revenue -> Html Msg
chart context revenue =
    let
        locale =
            Settings.locale context.settings

        series label tone field =
            Chart.series label (List.map (\m -> toFloat (field m) / 100) revenue.months) |> Chart.withTone tone

        netTotal =
            List.sum (List.map .net revenue.months)
    in
    Layout.stack [ Layout.gap 2 ]
        [ Chart.bar
            [ Chart.title (Texts.chartTitle locale)
            , Chart.id "report-revenue-chart"
            , Chart.settings context.settings
            , Chart.categories (List.map .month revenue.months)
            , Chart.stacked
            , Chart.legend
            , Chart.showTable
            , Chart.valueFormat (\v -> Format.int locale (round v))
            ]
            [ series (Texts.colNew locale) Theme.Success .new
            , series (Texts.colExpansion locale) Theme.Info .expansion
            , series (Texts.colReactivation locale) Theme.Neutral .reactivation
            , series (Texts.colContraction locale) Theme.Warning .contraction
            , series (Texts.colChurn locale) Theme.Danger .churn
            ]
        , Html.p [ Attr.id "report-revenue-total" ]
            [ Html.text (Texts.chartTotal locale (Money.toString locale (money "NOK" netTotal))) ]
        ]


empty : Revenue -> Bool
empty revenue =
    revenue.total.opening == 0 && revenue.total.closing == 0 && revenue.total.net == 0


body : Context -> Model -> Revenue -> List (Html Msg)
body context model revenue =
    let
        locale =
            Settings.locale context.settings
    in
    if empty revenue then
        [ EmptyState.view
            [ EmptyState.settings context.settings
            , EmptyState.title (Texts.emptyTitle locale)
            , EmptyState.description (Texts.emptyText locale)
            , EmptyState.actions [ Button.view [ Button.secondary, Button.id "report-revenue-last12", Button.onClick LastTwelve, Button.settings context.settings ] (Texts.last12 locale) ]
            ]
        ]

    else
        [ Layout.stack [ Layout.gap 4 ]
            ([ Card.view [ Card.title (Texts.chartTitle locale) ] [ chart context revenue ]
             , Card.view [ Card.title (Texts.tableLabel locale) ] [ monthTable context "report-revenue-table-box" "NOK" TableMsg model.table revenue.months ]
             ]
                ++ (case revenue.currency of
                        Each ->
                            List.map (groupCard context model) revenue.groups

                        Nok ->
                            []
                   )
                ++ [ ratesCard context model revenue ]
            )
        ]


groupCard : Context -> Model -> Group -> Html Msg
groupCard context model group =
    let
        locale =
            Settings.locale context.settings

        state =
            Dict.get group.currency model.groupTables |> Maybe.withDefault (Table.init ("report-revenue-" ++ group.currency))
    in
    Card.view [ Card.title (Texts.perCurrencyTitle locale group.currency) ]
        [ monthTable context ("report-revenue-" ++ group.currency) group.currency (GroupTableMsg group.currency) state group.months ]


ratesCard : Context -> Model -> Revenue -> Html Msg
ratesCard context model revenue =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.ratesTitle locale) ]
        [ Html.div [ Attr.id "report-revenue-rates-box" ]
            [ Table.view RatesMsg
                [ Table.ariaLabel (Texts.ratesTitle locale)
                , Table.settings context.settings
                , Table.columns
                    [ Table.text (Table.columnId "month") (Texts.colMonth locale) .month [ Table.unsortable ]
                    , Table.text (Table.columnId "currency") (Texts.colCurrency locale) .currency [ Table.unsortable ]
                    , Table.float (Table.columnId "rate") (Texts.colRate locale) 4 .rate [ Table.unsortable ]
                    ]
                , Table.remote (Remote.Loaded revenue.rates)
                , Table.rowId Ids.string (\r -> r.month ++ r.currency)
                , Table.pageSizes [ 12, 24, 48 ]
                ]
                model.ratesTable
            ]
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        exportAction =
            case model.shown of
                Just _ ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "report-revenue-export"
                        , Button.icon Icon.download
                        , Button.href
                            (Link.serverFile
                                { url = "/api/reports/revenue.csv?" ++ csvQuery model
                                , fileName = "revenue.csv"
                                }
                            )
                        , Button.settings context.settings
                        ]
                        (Texts.exportCsv locale)
                    ]

                Nothing ->
                    []
    in
    { header = Ui.pageHeader { title = Texts.revenueTitle locale, subtitle = Texts.revenueIntro locale, actions = exportAction }
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ DateRangePicker.view PickerMsg
                    ([ DateRangePicker.label (Texts.rangeLabel locale)
                     , DateRangePicker.settings context.settings
                     ]
                        ++ (case model.rangeError of
                                Just message ->
                                    [ DateRangePicker.error message ]

                                Nothing ->
                                    []
                           )
                    )
                    model.picker
                , ToggleGroup.single
                    [ ToggleGroup.label (Texts.currencyLabel locale)
                    , ToggleGroup.id "report-revenue-currency"
                    , ToggleGroup.settings context.settings
                    ]
                    { selected = Just model.currency, onChange = CurrencyChosen }
                    [ ToggleGroup.option Nok (Texts.currencyNok locale)
                    , ToggleGroup.option Each (Texts.currencyEach locale)
                    ]
                ]
            , Html.div [ Attr.id "report-revenue-body" ]
                (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.data (body context model))
            ]
    }


csvQuery : Model -> String
csvQuery model =
    List.filter (\( _, v ) -> v /= "")
        [ ( "from", Reports.param "from" model.query )
        , ( "to", Reports.param "to" model.query )
        , ( "currency", currencyKey model.currency )
        ]
        |> List.map (\( k, v ) -> k ++ "=" ++ v)
        |> String.join "&"
