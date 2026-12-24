module Page.Reports exposing (Model, Msg, Out(..), enter, init, update, view)

{-| The three reports (H23, screens 29 to 31): one state for the screen the address names. The
period and the grouping are the address' query (`#/harbor/reports/sales?from=&to=&group=`), so a
report can be sent to a colleague; the picker follows what the server used.
-}

import Api exposing (Failure)
import Api.Report as Report exposing (Data(..))
import Context exposing (Context)
import Copy
import Copy.Finance
import Copy.Report as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Table as Table
import Narrowed
import Page.ReportDelivery
import Page.ReportReceivables
import Page.ReportSales


type alias Model =
    { report : String
    , query : String
    , data : Remote Data
    , period : DateRangePicker.State
    , table : Table.State String
    , second : Table.State String
    }


type Msg
    = Got String String (Result Failure Data)
    | PeriodMsg DateRangePicker.Msg
    | SetGroup String
    | TableMsg Table.Msg
    | SecondMsg Table.Msg
    | Opened String String
    | Retry


{-| `Query` is the new query of this report's address; `Open` a list to go to.
-}
type Out
    = Stay
    | Query String
    | Open String String
    | SignedOut Failure


init : Model
init =
    { report = "", query = "", data = Remote.NotAsked, period = DateRangePicker.init "report-period", table = Table.init "report-rows", second = Table.init "report-suppliers" }


enter : (String -> String) -> String -> String -> Model -> ( Model, Cmd Msg )
enter scope report query model =
    let
        next =
            if report == model.report then
                { model | query = query, data = Remote.refresh model.data }

            else
                { init | report = report, query = query, data = Remote.Loading }
    in
    ( next, load scope next )


load : (String -> String) -> Model -> Cmd Msg
load scope model =
    Api.get
        (scope
            ("reports/"
                ++ model.report
                ++ (if model.query == "" then
                        ""

                    else
                        "?" ++ model.query
                   )
            )
        )
        (Report.decoder model.report)
        (Got model.report model.query)


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        Got report query result ->
            if report /= model.report || query /= model.query then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Err failure ->
                        ( { model | data = Remote.settle model.data (Err (Api.failureProblem failure)) }
                        , Cmd.none
                        , if failure.status == 401 then
                            SignedOut failure

                          else
                            Stay
                        )

                    Ok data ->
                        ( { model
                            | data = Remote.Loaded data
                            , period =
                                if DateRangePicker.isOpen model.period then
                                    model.period

                                else
                                    DateRangePicker.setValue (periodOf data) model.period
                          }
                        , Cmd.none
                        , Stay
                        )

        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period
            in
            ( { model | period = period }
            , Cmd.map PeriodMsg cmd
            , case DateRangePicker.value period of
                Just ( from, to ) ->
                    if Just ( from, to ) /= (Remote.toMaybe model.data |> Maybe.andThen periodOf) then
                        Query (queryOf [ ( "from", Date.toIso from ), ( "to", Date.toIso to ) ] model)

                    else
                        Stay

                Nothing ->
                    Stay
            )

        SetGroup group ->
            ( model, Cmd.none, Query (queryOf [ ( "group", group ) ] model) )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, Stay ))

        SecondMsg inner ->
            Table.update inner model.second |> (\( table, cmd ) -> ( { model | second = table }, Cmd.map SecondMsg cmd, Stay ))

        Opened kind query ->
            ( model, Cmd.none, Open kind query )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load scope model, Stay )


periodOf : Data -> Maybe ( Date.Date, Date.Date )
periodOf data =
    let
        both from to =
            Maybe.map2 Tuple.pair (Date.fromIso from) (Date.fromIso to)
    in
    case data of
        SalesData sales ->
            both sales.from sales.to

        DeliveryData delivery ->
            both delivery.from delivery.to

        ReceivablesData _ ->
            Nothing


{-| The query with some parameters set, the others kept.
-}
queryOf : List ( String, String ) -> Model -> String
queryOf set model =
    (List.filter (\( name, _ ) -> not (List.any (\( n, _ ) -> n == name) set)) (Narrowed.hidden model.query) ++ set)
        |> List.map (\( name, value ) -> name ++ "=" ++ value)
        |> String.join "&"


view : Context -> (String -> String) -> Model -> Html Msg
view ctx scope model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        periodPicker =
            DateRangePicker.view PeriodMsg [ DateRangePicker.label (T.period locale), DateRangePicker.maxRangeDays 1096, DateRangePicker.settings settings ] model.period

        controls =
            case model.report of
                "sales" ->
                    [ periodPicker
                    , SegmentedControl.view
                        [ SegmentedControl.id "report-group"
                        , SegmentedControl.label (T.groupedBy locale)
                        , SegmentedControl.options (List.map (\g -> SegmentedControl.option g (T.group locale g)) [ "week", "category", "customer" ])
                        , SegmentedControl.selected (groupOf model)
                        , SegmentedControl.onChange SetGroup
                        , SegmentedControl.settings settings
                        ]
                    ]

                "delivery" ->
                    [ periodPicker ]

                _ ->
                    []

        export =
            if model.report == "receivables" && ctx.can "export.csv" then
                [ Button.view [ Button.secondary, Button.icon Icon.download, Button.id "report-export", Button.newTab, Button.href (Link.internal ("/api/v1/" ++ scope "reports/receivables.csv")), Button.settings settings ] (Copy.Finance.exportCsv locale) ]

            else
                []
    in
    Layout.stack [ Layout.gap 5 ]
        (List.concat
            [ [ PageHeader.view
                    [ PageHeader.title (Copy.kind locale ("report-" ++ model.report))
                    , PageHeader.subtitle (T.intro locale model.report)
                    , PageHeader.actions export
                    ]
              ]
            , if List.isEmpty controls then
                []

              else
                [ Layout.row [ Layout.gap 4, Layout.wrap ] controls ]
            , RemoteView.view [ RemoteView.id "report", RemoteView.onRetry Retry, RemoteView.settings settings ]
                model.data
                (\data ->
                    [ case data of
                        SalesData sales ->
                            Page.ReportSales.view ctx { table = TableMsg, open = Opened } model.table sales

                        DeliveryData delivery ->
                            Page.ReportDelivery.view ctx { table = TableMsg, second = SecondMsg, open = Opened } model.table model.second delivery

                        ReceivablesData receivables ->
                            Page.ReportReceivables.view ctx { table = TableMsg, open = Opened } model.table receivables
                    ]
                )
            ]
        )


groupOf : Model -> String
groupOf model =
    Narrowed.hidden model.query |> List.filter (\( name, _ ) -> name == "group") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault "week"
