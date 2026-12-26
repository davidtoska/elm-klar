module Page.GradesReport exposing (Model, Msg, init, update, view)

{-| Screen 26, the grades report: a term and a department, the mark distribution per course as bars, the
pass rate and the share of IV as tiles, and a table per section with the same numbers. One answer of
`GET /api/reports/grades` feeds the chart, the tiles and the table.
-}

import Api
import Api.ReportCards as Data exposing (GradeFigures, GradesReport, SectionFigures, Term)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Decode as Decode
import Klar.Chart as Chart
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Route
import RouteTitle
import Scoring
import Ui exposing (Effect(..))


type alias Model =
    { terms : Remote (List Term)
    , departments : Remote (List ( Int, String ))
    , termSelect : Select.State Int
    , deptSelect : Select.State Int
    , term : Maybe Int
    , department : Maybe Int
    , report : Remote GradesReport
    , table : Table.State Int
    }


type Msg
    = GotTerms (Result Api.Failure (List Term))
    | GotDepartments (Result Api.Failure (List ( Int, String )))
    | Got (Result Api.Failure GradesReport)
    | TermMsg (Select.Msg Int)
    | DeptMsg (Select.Msg Int)
    | TableMsg Table.Msg
    | Retry


init : Context -> ( Model, Cmd Msg )
init context =
    ( { terms = Remote.Loading
      , departments = Remote.Loading
      , termSelect = Select.init "grades-term"
      , deptSelect = Select.init "grades-department"
      , term = Nothing
      , department = Nothing
      , report = Remote.Loading
      , table = Table.init "grades-sections"
      }
    , Cmd.batch
        [ loadChoices context
        , load context Nothing Nothing
        ]
    )


loadChoices : Context -> Cmd Msg
loadChoices context =
    Cmd.batch
        [ Ui.get context.settings "/api/terms" Data.termsDecoder GotTerms
        , Ui.get context.settings
            "/api/departments"
            (Decode.list (Decode.map2 Tuple.pair (Decode.field "id" Decode.int) (Decode.field "name" Decode.string)))
            GotDepartments
        ]


path : Maybe Int -> Maybe Int -> String
path term department =
    "?"
        ++ String.join "&"
            (List.filterMap identity
                [ Maybe.map (\t -> "term=" ++ String.fromInt t) term
                , Maybe.map (\d -> "department=" ++ String.fromInt d) department
                ]
            )


load : Context -> Maybe Int -> Maybe Int -> Cmd Msg
load context term department =
    Ui.get context.settings ("/api/reports/grades" ++ path term department) Data.gradesReportDecoder Got


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotTerms result ->
            let
                ( terms, effect ) =
                    Ui.settle model.terms result
            in
            ( { model | terms = terms }, Cmd.none, effect )

        GotDepartments result ->
            let
                ( departments, effect ) =
                    Ui.settle model.departments result
            in
            ( { model | departments = departments }, Cmd.none, effect )

        Got result ->
            let
                ( report, effect ) =
                    Ui.settle model.report result

                term =
                    report |> Remote.toMaybe |> Maybe.map .termId
            in
            ( { model | report = report, term = term, termSelect = Select.setValue term model.termSelect }, Cmd.none, effect )

        TermMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.termSelect

                term =
                    Select.value select
            in
            if term /= model.term && term /= Nothing then
                ( { model | termSelect = select, term = term, report = Remote.refresh model.report }
                , Cmd.batch [ Cmd.map TermMsg cmd, load context term model.department ]
                , NoEffect
                )

            else
                ( { model | termSelect = select }, Cmd.map TermMsg cmd, NoEffect )

        DeptMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.deptSelect

                department =
                    Select.value select
            in
            if department /= model.department then
                ( { model | deptSelect = select, department = department, report = Remote.refresh model.report }
                , Cmd.batch [ Cmd.map DeptMsg cmd, load context model.term department ]
                , NoEffect
                )

            else
                ( { model | deptSelect = select }, Cmd.map DeptMsg cmd, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Retry ->
            ( { model | report = Remote.refresh model.report, terms = Remote.refresh model.terms, departments = Remote.refresh model.departments }
            , Cmd.batch [ loadChoices context, load context model.term model.department ]
            , NoEffect
            )


markOrder : List String
markOrder =
    [ "1", "2", "3", "4", "5", "6", "IV" ]


countOf : String -> GradeFigures -> Int
countOf mark figures =
    figures.distribution |> List.filter (\( m, _ ) -> m == mark) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault 0


columns : Locale -> List (Table.Column SectionFigures Msg)
columns locale =
    let
        tx nb en =
            text locale nb en
    in
    [ Table.text (Table.columnId "name") (tx "Gruppe" "Section") .name [ Table.minWidth 160 ]
    , Table.text (Table.columnId "course") (tx "Fag" "Course") .course [ Table.minWidth 160 ]
    , Table.int (Table.columnId "marks") (tx "Karakterer" "Marks") (.figures >> .marks) [ Table.alignRight, Table.width 100 ]
    ]
        ++ List.map
            (\m ->
                Table.int (Table.columnId ("m" ++ m))
                    m
                    (.figures >> countOf m)
                    [ Table.alignRight
                    , Table.width
                        (if m == "IV" then
                            75

                         else
                            62
                        )
                    ]
            )
            markOrder
        ++ [ Table.text (Table.columnId "pass") (tx "Bestått" "Pass") (.figures >> .passRateBp >> Just >> Scoring.percentText locale) [ Table.alignRight, Table.width 95 ]
           , Table.text (Table.columnId "iv") (tx "Andel IV" "IV share") (.figures >> .ivShareBp >> Just >> Scoring.percentText locale) [ Table.alignRight, Table.width 105 ]
           ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        tile label id toStat =
            Stat.view [ Stat.label label, Stat.id id, Stat.onRetry Retry, Stat.remote model.report toStat, Stat.settings settings ]

        chart =
            Remote.map
                (\r ->
                    -- the same title is taught in several years: the code says which one
                    Chart.byCategory (List.map .code r.courses)
                        (List.map (\m -> Chart.series (tx "Karakter " "Mark " ++ m) (List.map (.figures >> countOf m >> toFloat) r.courses)) markOrder)
                )
                model.report

        csv =
            Html.a
                [ Attributes.href ("/api/reports/grades.csv" ++ path model.term model.department)
                , Attributes.download ""
                , Attributes.id "grades-export"
                ]
                [ Html.text (tx "Last ned CSV" "Download CSV") ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.GradesReport
            , subtitle = tx "Sluttkarakterer per fag og gruppe. Bestått er 2 til 6." "Final marks per course and section. A pass is 2 to 6."
            , back = Nothing
            , actions = [ csv ]
            , badges = []
            }
        , Layout.row [ Layout.gap 3 ]
            [ Select.view TermMsg
                [ Select.label (tx "Termin" "Term")
                , Select.remote (Remote.map (List.map (\t -> Select.option t.id t.name)) model.terms)
                , Select.onRetry Retry
                , Select.settings settings
                ]
                model.termSelect
            , Select.view DeptMsg
                [ Select.label (tx "Avdeling" "Department")
                , Select.remote (Remote.map (List.map (\( id, name ) -> Select.option id name)) model.departments)
                , Select.onRetry Retry
                , Select.clearable
                , Select.settings settings
                ]
                model.deptSelect
            ]
        , Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
            [ tile (tx "Bestått" "Pass rate") "grades-pass" (\r -> [ Stat.decimal 1 (toFloat r.total.passRateBp / 100), Stat.unit "%" ])
            , tile "IV" "grades-iv" (\r -> [ Stat.decimal 1 (toFloat r.total.ivShareBp / 100), Stat.unit "%" ])
            , tile (tx "Karakterer" "Marks") "grades-marks" (\r -> [ Stat.int r.total.marks ])
            ]
        , Chart.barRemote
            [ Chart.id "grades-chart"
            , Chart.title (tx "Karakterfordeling per fag" "Mark distribution per course")
            , Chart.settings settings
            , Chart.onRetry Retry
            , Chart.emptyText (tx "Ingen karakterer i terminen." "No marks in this term.")
            ]
            chart
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Karakterer per gruppe" "Marks per section")
            , Table.settings settings
            , Table.columns (columns locale)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.map .sections model.report)
            , Table.onRetry Retry
            ]
            model.table
        ]
