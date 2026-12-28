module Page.Rates exposing (Model, Msg, init, update, view)

{-| The exchange rates (screen 44): the last 60 days of one currency as a line and as a table,
read-only. The currency stands in the address (`/admin/rates?currency=USD`). The rates are synthetic and
the page says so.
-}

import Api
import Api.Json exposing (req)
import Copy.Lists as Lists
import Copy.Setup as S
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect)


type alias Rate =
    { date : String
    , ppm : Int
    }


{-| A day of the table: the rate and what it moved since the day before it.
-}
type alias Row =
    { date : String
    , ppm : Int
    , change : Maybe Int
    }


type alias Model =
    { currency : String
    , rates : Remote (List Rate)
    , table : Table.State String
    }


type Msg
    = Chosen String
    | Got String (Result Remote.Problem (List Rate))
    | Reload
    | TableMsg Table.Msg


init : String -> ( Model, Cmd Msg )
init query =
    let
        currency =
            ListKit.choice "currency" "EUR" (List.filter ((/=) "NOK") Api.currencies) query
    in
    ( { currency = currency, rates = Remote.refresh Remote.NotAsked, table = Table.init "rates-table" }, load currency )


load : String -> Cmd Msg
load currency =
    Ui.get ("/api/rates?sort=date&dir=desc&pageSize=60&currency=" ++ currency) (Decode.field "items" (Decode.list decoder)) (Got currency)


decoder : Decoder Rate
decoder =
    Decode.succeed Rate
        |> req "date" Decode.string
        |> req "ratePpm" Decode.int


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Chosen currency ->
            ( model, Cmd.none, Ui.GoTo (Route.href Route.Rates ++ Kit.query [ ( "currency", currency ) ]) )

        Got currency result ->
            if currency /= model.currency then
                -- an answer for the currency left behind
                ( model, Cmd.none, Ui.NoEffect )

            else
                let
                    ( rates, effect ) =
                        Ui.settle model.rates result
                in
                ( { model | rates = rates }, Cmd.none, effect )

        Reload ->
            ( { model | rates = Remote.refresh model.rates }, load model.currency, Ui.NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Ui.NoEffect )


withChange : List Rate -> List Row
withChange rates =
    List.map2 (\r before -> { date = r.date, ppm = r.ppm, change = Maybe.map (\b -> r.ppm - b.ppm) before })
        rates
        (List.map Just (List.drop 1 rates) ++ [ Nothing ])


kroner : Int -> Float
kroner ppm =
    toFloat ppm / 1000000


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        decimals =
            Format.decimal locale 4

        title =
            S.rateTitle locale model.currency
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = S.rates locale, subtitle = S.ratesIntro locale, back = Nothing, actions = [], badges = [] }
        , Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (S.synthetic locale)
        , SegmentedControl.view
            [ SegmentedControl.id "rates-currency"
            , SegmentedControl.label (Lists.currency locale)
            , SegmentedControl.options (Api.currencies |> List.filter ((/=) "NOK") |> List.map (\c -> SegmentedControl.option c c))
            , SegmentedControl.selected model.currency
            , SegmentedControl.onChange Chosen
            , SegmentedControl.settings settings
            ]
        , Card.view [ Card.title title, Card.headingLevel 2, Card.id "rates-chart-card" ]
            [ Chart.lineRemote
                [ Chart.id "rates-chart"
                , Chart.ariaLabel title
                , Chart.hideLegend
                , Chart.pointsOnHover
                , Chart.valueFormat decimals
                , Chart.onRetry Reload
                , Chart.emptyText (S.ratesNone locale)
                , Chart.settings settings
                ]
                (Remote.map
                    (\rates ->
                        let
                            oldestFirst =
                                List.reverse rates |> List.filterMap (\r -> Date.fromIso r.date |> Maybe.map (\d -> ( d, kroner r.ppm )))
                        in
                        Chart.byDate (List.map Tuple.first oldestFirst) [ Chart.series title (List.map Tuple.second oldestFirst) ]
                    )
                    model.rates
                )
            ]
        , Table.view TableMsg
            [ Table.ariaLabel (S.rates locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "date") (S.rateDate locale) (\r -> Ui.date settings r.date) [ Table.unsortable, Table.minWidth 100 ]
                , Table.text (Table.columnId "rate") (S.rate locale) (\r -> decimals (kroner r.ppm)) [ Table.unsortable, Table.alignRight, Table.minWidth 80 ]
                , Table.text (Table.columnId "change")
                    (S.rateChange locale)
                    (\r -> r.change |> Maybe.map (kroner >> Format.signed decimals) |> Maybe.withDefault "")
                    [ Table.unsortable, Table.alignRight, Table.minWidth 130 ]
                ]
            , Table.rowId Ids.string .date
            , Table.remote (Remote.map withChange model.rates)
            , Table.onRetry Reload
            , Table.unpaged
            , Table.emptyState [ EmptyState.title (S.ratesNone locale) ]
            ]
            model.table
        ]
