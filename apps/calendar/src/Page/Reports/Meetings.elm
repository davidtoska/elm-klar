module Page.Reports.Meetings exposing (Model, Msg, addressChanged, enter, init, update, view)

{-| The meeting load (screen 18, N18b), for those who may read reports: meeting hours per week and by
department over a period. The table's sums, the chart and the API say the same (J20).
-}

import Api.Reports as Reports exposing (Department, Meetings)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Dashboard
import Copy.Reports as Copy
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Table as Table
import Page.Reports.Shell as Shell


type alias Model =
    Shell.Model Meetings


type alias Msg =
    Shell.Msg Meetings


report : Shell.Report Meetings
report =
    { name = "meetings", parameter = "department", decoder = Reports.meetings }


init : Model
init =
    Shell.init report (Table.columnId "hours")


enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key =
    Shell.enter ctx key report


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key =
    Shell.addressChanged ctx key report


update : Nav.Key -> Msg -> Model -> ( Model, Cmd Msg )
update key =
    Shell.update key report


hoursOf : Int -> Float
hoursOf minutes =
    toFloat minutes / 60


nameOf : Locale -> String -> String
nameOf l name =
    if name == "" then
        Copy.noDepartment l

    else
        name


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Shell.view ctx
        report
        { title = Copy.meetingsTitle l
        , subtitle = Copy.meetingsSubtitle l
        , choice = Copy.department l
        , all = Copy.allDepartments l
        , choices = .departments >> List.map (\name -> ( name, name ))
        , csvLink = Copy.meetingsCsv l
        , body =
            \found ->
                [ Card.view []
                    [ Chart.bar
                        [ Chart.id "meetings-report-weeks"
                        , Chart.title (Copy.meetingsChart l)
                        , Chart.description (Copy.meetingsChartHelp l)
                        , Chart.unit (Copy.Dashboard.hourUnit l)
                        , Chart.dates found.weeks
                        , Chart.stacked
                        , Chart.height 300
                        , Chart.emptyText (Copy.noMeetings l)
                        , Chart.settings ctx.settings
                        ]
                        (seriesOf l found.items)
                    ]
                , Table.view Shell.tableMsg (tableAttributes ctx found.items) model.table
                ]
        }
        model


{-| A chart tells eight colours apart: with more departments the seven with the most hours keep their
own and the others are added up. The table has them all.
-}
seriesOf : Locale -> List Department -> List Chart.Series
seriesOf l items =
    let
        meeting =
            List.filter (\item -> item.meetings > 0) items

        named =
            if List.length meeting <= 8 then
                List.map .name meeting

            else
                List.sortBy (.minutes >> negate) meeting |> List.take 7 |> List.map .name

        ( own, rest ) =
            List.partition (\item -> List.member item.name named) meeting

        sums =
            List.map .weekMinutes rest |> List.foldl (\weeks total -> List.map2 (+) weeks total) (List.map .weekMinutes rest |> List.head |> Maybe.withDefault [] |> List.map (always 0))
    in
    List.map (\item -> Chart.series (nameOf l item.name) (List.map hoursOf item.weekMinutes)) own
        ++ (if List.isEmpty rest then
                []

            else
                [ Chart.series (Copy.others l) (List.map hoursOf sums) ]
           )


tableAttributes : Context -> List Department -> List (Table.Attribute String Department Msg)
tableAttributes ctx items =
    let
        l =
            Context.locale ctx

        id =
            Table.columnId
    in
    [ Table.columns
        [ Table.text (id "department") (Copy.department l) (.name >> nameOf l) []
        , Table.int (id "people") (Copy.people l) .people [ Table.footerSum ]
        , Table.int (id "meetings") (Copy.meetings l) .meetings [ Table.footerSum ]
        , Table.float (id "hours") (Copy.hours l) 1 (.minutes >> hoursOf) [ Table.footerSum ]
        , Table.float (id "perPerson") (Copy.perPerson l) 2 .perPersonWeek []
        , Table.progress (id "repeating") (Copy.repeating l) (.repeating >> (*) 100) []
        , Table.float (id "attendees") (Copy.attendees l) 1 .attendees []
        ]
    , Table.remote (Remote.Loaded items)
    , Table.rowId Ids.string .name
    , Table.ariaLabel (Copy.meetingsTitle l)
    , Table.unpaged
    , Table.settings ctx.settings
    ]
