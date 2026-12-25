module Page.ReportUsage exposing (Model, Msg, enter, init, update, view)

{-| The usage report (screen 40): the total of one metric per month as bars, and below it the
organisations of one month as a `ServerList` (quantity, plan, included, share, over quota). A
bar (or the month `Select`) chooses the month. The metric, the months, the month of the list and
the list's own query live in the address.
-}

import Api
import Api.Reports as Reports exposing (UsageReport, UsageTenant, UsageTenants)
import Context exposing (Context, Out(..))
import Copy.Billing as Billing
import Copy.Reports as Texts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { list : ServerList.State Int UsageTenant
    , shown : Maybe String
    , asked : Maybe ServerList.Request
    , report : Remote UsageReport
    , reportKey : String
    , reportTicket : Int
    , rangeError : Maybe String
    , monthTotal : Int
    , month : String
    , picker : DateRangePicker.State
    , metric : Select.State String
    , monthSelect : Select.State String
    }


type Msg
    = ListMsg (ServerList.Msg UsageTenant)
    | Answered ServerList.Request (Result Api.Failure UsageTenants)
    | GotReport Int (Result Api.Failure UsageReport)
    | Retry
    | PickerMsg DateRangePicker.Msg
    | MetricMsg (Select.Msg String)
    | MonthMsg (Select.Msg String)
    | BarChosen Int
    | Open UsageTenant


init : Model
init =
    { list =
        (ServerList.init "report-usage" []).state
            |> ServerList.setParamNames [ "metric", "month", "from", "to" ]
    , shown = Nothing
    , asked = Nothing
    , report = Remote.NotAsked
    , reportKey = ""
    , reportTicket = 0
    , rangeError = Nothing
    , monthTotal = 0
    , month = ""
    , picker = DateRangePicker.init "report-usage-range"
    , metric = Select.init "report-usage-metric"
    , monthSelect = Select.init "report-usage-month"
    }


metrics : List String
metrics =
    [ "api_calls", "events_delivered", "storage_gb" ]


paramOf : String -> ServerList.State Int UsageTenant -> String
paramOf name list =
    ServerList.params list
        |> List.filter (\( k, _ ) -> k == name)
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault ""


metricOf : Model -> String
metricOf model =
    case paramOf "metric" model.list of
        "" ->
            "api_calls"

        value ->
            value


setParam : String -> String -> Model -> List ( String, String )
setParam name value model =
    List.map
        (\key ->
            if key == name then
                ( key, value )

            else
                ( key, paramOf key model.list )
        )
        [ "metric", "month", "from", "to" ]


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        step =
            Context.openList context query model.list
    in
    if not context.opened && model.shown == Just (ServerList.toQueryString step.state) && not (Remote.isNotAsked model.report) then
        ( model, Cmd.none, [] )

    else
        follow context model step


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow context model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok answer ->
                    let
                        ( next, cmd, out ) =
                            follow context model (ServerList.update (ServerList.got request (Ok answer.answer)) model.list)
                    in
                    ( { next | monthTotal = answer.monthTotal, month = answer.month, monthSelect = Select.setValue (Just answer.month) next.monthSelect }, cmd, out )

        GotReport ticket result ->
            if ticket /= model.reportTicket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok report ->
                        ( { model
                            | report = Remote.settle model.report (Ok report)
                            , rangeError = Nothing
                            , picker =
                                case ( Date.fromIso (report.from ++ "-01"), Date.fromIso (report.to ++ "-01") ) of
                                    ( Just a, Just b ) ->
                                        DateRangePicker.setValue (Just ( a, Date.endOfMonth b )) model.picker

                                    _ ->
                                        model.picker
                            , metric = Select.setValue (Just report.metric) model.metric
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
                                        , report =
                                            case Remote.toMaybe model.report of
                                                Just old ->
                                                    Remote.Loaded old

                                                Nothing ->
                                                    Remote.settle model.report (Err (Api.toProblem failure))
                                      }
                                    , Cmd.none
                                    , []
                                    )

                                _ ->
                                    ( { model | report = Remote.settle model.report (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            fetchReport context { model | reportKey = "" }

        PickerMsg inner ->
            let
                before =
                    DateRangePicker.value model.picker

                ( picker, cmd ) =
                    DateRangePicker.update inner model.picker
            in
            case ( DateRangePicker.value picker, DateRangePicker.value picker /= before ) of
                ( Just ( a, b ), True ) ->
                    let
                        ( next, listCmd, out ) =
                            follow context
                                { model | picker = DateRangePicker.setValue (Just ( Date.startOfMonth a, Date.endOfMonth b )) picker }
                                (ServerList.setParams (setParam "to" (String.left 7 (Date.toIso b)) model |> replaceParam "from" (String.left 7 (Date.toIso a))) model.list)
                    in
                    ( next, Cmd.batch [ Cmd.map PickerMsg cmd, listCmd ], out )

                _ ->
                    ( { model | picker = picker }, Cmd.map PickerMsg cmd, [] )

        MetricMsg inner ->
            let
                ( metric, cmd ) =
                    Select.update inner model.metric
            in
            case ( Select.value metric, Select.value metric /= Select.value model.metric ) of
                ( Just value, True ) ->
                    let
                        ( next, listCmd, out ) =
                            follow context { model | metric = metric } (ServerList.setParams (setParam "metric" value model) model.list)
                    in
                    ( next, Cmd.batch [ Cmd.map MetricMsg cmd, listCmd ], out )

                _ ->
                    ( { model | metric = metric }, Cmd.map MetricMsg cmd, [] )

        MonthMsg inner ->
            let
                ( monthSelect, cmd ) =
                    Select.update inner model.monthSelect
            in
            case ( Select.value monthSelect, Select.value monthSelect /= Select.value model.monthSelect ) of
                ( Just value, True ) ->
                    let
                        ( next, listCmd, out ) =
                            follow context { model | monthSelect = monthSelect } (ServerList.setParams (setParam "month" value model) model.list)
                    in
                    ( next, Cmd.batch [ Cmd.map MonthMsg cmd, listCmd ], out )

                _ ->
                    ( { model | monthSelect = monthSelect }, Cmd.map MonthMsg cmd, [] )

        BarChosen index ->
            case Remote.toMaybe model.report |> Maybe.andThen (\r -> List.drop index r.months |> List.head) of
                Just bar ->
                    follow context { model | monthSelect = Select.setValue (Just bar.month) model.monthSelect } (ServerList.setParams (setParam "month" bar.month model) model.list)

                Nothing ->
                    ( model, Cmd.none, [] )

        Open row ->
            ( model, Cmd.none, [ Go (Route.href (Route.TenantUsage row.tenantId)) ] )


replaceParam : String -> String -> List ( String, String ) -> List ( String, String )
replaceParam name value =
    List.map
        (\( k, v ) ->
            if k == name then
                ( k, value )

            else
                ( k, v )
        )


chartKeyOf : Model -> String
chartKeyOf model =
    metricOf model ++ "|" ++ paramOf "from" model.list ++ "|" ++ paramOf "to" model.list


fetchReport : Context -> Model -> ( Model, Cmd Msg, List Out )
fetchReport context model =
    let
        key =
            chartKeyOf model

        ticket =
            model.reportTicket + 1

        pairs =
            [ ( "metric", metricOf model ), ( "from", paramOf "from" model.list ), ( "to", paramOf "to" model.list ) ]
                |> List.filter (\( _, v ) -> v /= "")
                |> List.map (\( k, v ) -> k ++ "=" ++ v)
                |> String.join "&"
    in
    if key == model.reportKey then
        ( model, Cmd.none, [] )

    else
        ( { model
            | reportKey = key
            , reportTicket = ticket
            , report =
                case model.report of
                    Remote.NotAsked ->
                        Remote.Loading

                    other ->
                        Remote.refresh other
          }
        , Api.request
            { locale = Settings.locale context.settings
            , method = "GET"
            , path = "/api/reports/usage?" ++ pairs
            , key = ""
            , body = Nothing
            , decoder = Reports.usageDecoder
            , toMsg = GotReport ticket
            }
        , []
        )


follow : Context -> Model -> ServerList.Step Int UsageTenant -> ( Model, Cmd Msg, List Out )
follow context model0 step =
    let
        locale =
            Settings.locale context.settings

        model =
            { model0
                | list = step.state
                , asked = List.head (List.reverse step.requests) |> orElse model0.asked
                , shown =
                    if List.isEmpty step.requests then
                        model0.shown

                    else
                        Just (ServerList.toQueryString step.state)
            }

        ( withReport, reportCmd, _ ) =
            fetchReport context model
    in
    ( withReport
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: reportCmd
            :: List.map
                (\request ->
                    Api.request
                        { locale = locale
                        , method = "GET"
                        , path = Api.listUrl "reports/usage/tenants" (listParams fields request locale) request
                        , key = ""
                        , body = Nothing
                        , decoder = Reports.tenantsDecoder
                        , toMsg = Answered request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (withQuery (ServerList.toQueryString step.state)) ]
    )


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback value =
    case value of
        Just _ ->
            value

        Nothing ->
            fallback


withQuery : String -> String
withQuery query =
    if String.isEmpty query then
        Route.href Route.ReportUsage

    else
        Route.href Route.ReportUsage ++ "?" ++ query


{-| The page's parameters (month and metric; the range is the chart's) and the filter bar's
fields as the server's parameters.
-}
listParams : (Locale -> List (Rule.Field UsageTenant)) -> ServerList.Request -> Locale -> List ( String, String )
listParams toFields request locale =
    let
        fieldList =
            toFields locale

        one name =
            Rule.valuesOf fieldList name request.rule |> Maybe.andThen List.head

        many name =
            Rule.valuesOf fieldList name request.rule |> Maybe.map (String.join ",")
    in
    List.filter (\( k, _ ) -> k == "metric" || k == "month") request.params
        ++ List.filterMap identity
            [ many "plan" |> Maybe.map (\v -> ( "plan", v ))
            , one "over" |> Maybe.map (\_ -> ( "overQuota", "true" ))
            ]


fields : Locale -> List (Rule.Field UsageTenant)
fields locale =
    [ Rule.choiceField "plan"
        (Texts.colPlan locale)
        (List.map (\( key, name ) -> { value = key, label = name }) [ ( "free", "Free" ), ( "starter", "Starter" ), ( "growth", "Growth" ), ( "scale", "Scale" ), ( "enterprise", "Enterprise" ) ])
        .planKey
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "over"
        (Texts.filterOver locale)
        [ { value = "yes", label = Texts.overBadge locale } ]
        (\row ->
            if row.overQuota then
                "yes"

            else
                ""
        )
        |> Rule.withOperators [ Rule.Is ]
    ]


columns : Locale -> List (Table.Column UsageTenant Msg)
columns locale =
    [ Table.text (Table.columnId "name") (Texts.colName locale) .name [ Table.minWidth 220 ]
    , Table.text (Table.columnId "plan") (Texts.colPlan locale) .planName [ Table.width 130, Table.unsortable ]
    , Table.int (Table.columnId "quantity") (Texts.colQuantity locale) .quantity [ Table.width 150 ]
    , Table.int (Table.columnId "included") (Texts.colIncluded locale) .included [ Table.width 150, Table.unsortable ]
    , Table.text (Table.columnId "share") (Texts.colShare locale) (\r -> Format.decimal locale 1 r.share ++ " %") [ Table.width 100 ]
    , Table.badge (Table.columnId "over")
        (Texts.colOver locale)
        (\r ->
            if r.overQuota then
                ( Theme.Danger, Texts.overBadge locale )

            else
                ( Theme.Success, "OK" )
        )
        [ Table.width 130, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        metric =
            metricOf model

        exportAction =
            case model.asked of
                Just request ->
                    [ Button.view
                        [ Button.secondary
                        , Button.id "report-usage-export"
                        , Button.icon Icon.download
                        , Button.href (Link.serverFile { url = Api.listUrl "reports/usage/tenants.csv" (listParams fields request locale) request, fileName = "usage.csv" })
                        , Button.settings context.settings
                        ]
                        (Texts.exportCsv locale)
                    ]

                Nothing ->
                    []

        monthOptions =
            Remote.toMaybe model.report
                |> Maybe.map (\r -> List.map (\m -> Select.option m.month m.month) (List.reverse r.months))
                |> Maybe.withDefault []
    in
    { header = Ui.pageHeader { title = Texts.usageTitle locale, subtitle = Texts.usageIntro locale, actions = exportAction }
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
                [ DateRangePicker.view PickerMsg
                    ([ DateRangePicker.label (Texts.rangeLabel locale), DateRangePicker.settings context.settings ]
                        ++ (case model.rangeError of
                                Just message ->
                                    [ DateRangePicker.error message ]

                                Nothing ->
                                    []
                           )
                    )
                    model.picker
                , Select.view MetricMsg
                    [ Select.label (Texts.metricLabel locale)
                    , Select.options (List.map (\m -> Select.option m (Billing.metricName locale m)) metrics)
                    , Select.settings context.settings
                    ]
                    model.metric
                , Select.view MonthMsg
                    [ Select.label (Texts.monthLabel locale)
                    , Select.options monthOptions
                    , Select.settings context.settings
                    ]
                    model.monthSelect
                ]
            , Card.view [ Card.title (Texts.usageChartTitle locale (Billing.metricName locale metric)) ]
                [ Html.div [ Attr.id "report-usage-chart-box" ]
                    (RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ] model.report (chart context metric))
                ]
            , Card.view [ Card.title (Texts.listTitle locale model.month) ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ Html.p [ Attr.id "report-usage-month-total" ]
                        [ Html.text (Texts.monthTotal locale (Format.int locale model.monthTotal)) ]
                    , ServerList.viewFilterBar ListMsg
                        [ FilterBar.fields (fields locale)
                        , FilterBar.ariaLabel (Texts.listTitle locale model.month)
                        , FilterBar.settings context.settings
                        ]
                        model.list
                    , ServerList.viewTable ListMsg
                        [ Table.ariaLabel (Texts.listTitle locale model.month)
                        , Table.settings context.settings
                        , Table.columns (columns locale)
                        , Table.rowId Ids.int .tenantId
                        , Table.searchable
                        , Table.searchPlaceholder (Texts.searchPlaceholder locale)
                        , Table.onRowClick Open
                        , Table.pageSizes [ 25, 50, 100 ]
                        , Table.emptyState [ EmptyState.title (Texts.emptyTitle locale), EmptyState.description (Texts.emptyText locale) ]
                        ]
                        model.list
                    ]
                ]
            ]
    }


chart : Context -> String -> UsageReport -> List (Html Msg)
chart context metric report =
    let
        locale =
            Settings.locale context.settings
    in
    [ Chart.bar
        [ Chart.title (Texts.usageChartTitle locale (Billing.metricName locale metric))
        , Chart.id "report-usage-chart"
        , Chart.settings context.settings
        , Chart.categories (List.map .month report.months)
        , Chart.showTable
        , Chart.includeZero
        , Chart.onSelect BarChosen
        ]
        [ Chart.series (Billing.metricName locale metric) (List.map (\m -> toFloat m.total) report.months) ]
    ]
