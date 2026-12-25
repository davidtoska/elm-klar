module Page.StartCharts exposing (Model, Msg, init, refresh, update, view)

{-| The three charts of the office start page: attendance per day for eight weeks, absences by
year level (a click opens the absence log) and the grade status of the term's sections. Each has
its own request, so one failing leaves the others.
-}

import Api
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Page.TimetableLesson exposing (text)
import Route
import Ui exposing (Effect(..))


type alias Model =
    { days : Remote (List ( String, Int ))
    , years : Remote (List ( Int, Int ))
    , statuses : Remote (List ( String, Int ))
    }


type Msg
    = GotDays (Result Api.Failure (List ( String, Int )))
    | GotYears (Result Api.Failure (List ( Int, Int )))
    | GotStatuses (Result Api.Failure (List ( String, Int )))
    | Again
    | Selected Int


pairs : String -> String -> String -> Decoder a -> Decoder (List ( a, Int ))
pairs listName keyName valueName keyDecoder =
    Decode.field listName
        (Decode.list (Decode.map2 Tuple.pair (Decode.field keyName keyDecoder) (Decode.field valueName Decode.int)))


init : Context -> ( Model, Cmd Msg )
init context =
    if Context.can context "report.read" then
        ( { days = Remote.Loading, years = Remote.Loading, statuses = Remote.Loading }, load context )

    else
        ( { days = Remote.NotAsked, years = Remote.NotAsked, statuses = Remote.NotAsked }, Cmd.none )


load : Context -> Cmd Msg
load context =
    Cmd.batch
        [ Ui.get context.settings "/api/dashboard/charts/attendance" (pairs "days" "date" "rateBp" Decode.string) GotDays
        , Ui.get context.settings "/api/dashboard/charts/absences" (pairs "years" "year" "count" Decode.int) GotYears
        , Ui.get context.settings "/api/dashboard/charts/grades" (pairs "statuses" "status" "count" Decode.string) GotStatuses
        ]


{-| The server says something changed: ask again and keep what is drawn until the answers come.
-}
refresh : Msg
refresh =
    Again


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotDays result ->
            Ui.settle model.days result |> (\( r, e ) -> ( { model | days = r }, Cmd.none, e ))

        GotYears result ->
            Ui.settle model.years result |> (\( r, e ) -> ( { model | years = r }, Cmd.none, e ))

        GotStatuses result ->
            Ui.settle model.statuses result |> (\( r, e ) -> ( { model | statuses = r }, Cmd.none, e ))

        Again ->
            if model.days == Remote.NotAsked then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | days = Remote.refresh model.days, years = Remote.refresh model.years, statuses = Remote.refresh model.statuses }
                , load context
                , NoEffect
                )

        Selected _ ->
            ( model, Cmd.none, GoTo (Route.href Route.AbsenceLog) )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        common title =
            [ Chart.title title, Chart.settings settings, Chart.onRetry Again, Chart.emptyText (tx "Ingen data i perioden." "No data in this period.") ]

        percent bp =
            toFloat bp / 100

        statusName status =
            case status of
                "open" ->
                    tx "Åpen" "Open"

                "submitted" ->
                    tx "Levert" "Submitted"

                "returned" ->
                    tx "Returnert" "Returned"

                _ ->
                    tx "Godkjent" "Approved"
    in
    if model.days == Remote.NotAsked then
        Html.text ""

    else
        Layout.grid [ Layout.minColumn 320, Layout.gap 4 ]
            [ Chart.lineRemote (Chart.id "chart-attendance" :: Chart.yMax 100 :: Chart.unit "%" :: common (tx "Oppmøte per dag" "Attendance per day"))
                (Remote.map
                    (\days ->
                        Chart.byDate (List.filterMap (Tuple.first >> Date.fromIso) days)
                            [ Chart.series (tx "Oppmøte" "Attendance") (List.map (Tuple.second >> percent) days) ]
                    )
                    model.days
                )
            , Chart.barRemote (Chart.id "chart-absences" :: Chart.onSelect Selected :: Chart.valueLabels :: common (tx "Fravær per trinn, 30 dager" "Absences by year level, 30 days"))
                (Remote.map
                    (\years ->
                        Chart.byCategory (List.map (Tuple.first >> String.fromInt) years)
                            [ Chart.series (tx "Fravær" "Absences") (List.map (Tuple.second >> toFloat) years) ]
                    )
                    model.years
                )
            , Chart.donutRemote (Chart.id "chart-grades" :: common (tx "Karakterstatus for undervisningsgruppene" "Grade status of the sections"))
                (Remote.map (List.map (\( status, n ) -> Chart.segment (statusName status) (toFloat n))) model.statuses)
            ]
