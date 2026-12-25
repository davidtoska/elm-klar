module Page.StudentAttendance exposing (Model, Msg, activate, init, initAt, update, view)

{-| The Attendance tab of a student (S13): a `Calendar` of three months with a dot per day that
has an absence, the week table (one row per school day, one column per period, so a missed first
period does not look like a day away), the counts per status and undocumented absence per
course against the school's limit. Nothing is asked until the tab is opened.
-}

import Api
import Api.Attendance as Attendance exposing (Status(..))
import Api.StudentAttendance as Data exposing (Attendance, CourseAbsence, WeekMark)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , base : String
    , data : Remote Attendance
    , week : String
    , calendar : Calendar.State
    , weekTable : Table.State String
    , courseTable : Table.State Int
    }


type Msg
    = Got (Result Api.Failure Attendance)
    | Retry
    | CalendarMsg Calendar.Msg
    | WeekTableMsg Table.Msg
    | CourseTableMsg Table.Msg
    | StepWeek Int


init : Context -> Int -> Model
init context id =
    initAt context "/api/students/" id


{-| The same tab for a guardian's child: the portal route answers it.
-}
initAt : Context -> String -> Int -> Model
initAt context base id =
    { id = id
    , base = base
    , data = Remote.NotAsked
    , week = ""
    , calendar =
        Calendar.init "student-attendance-calendar"
            |> Calendar.setMonths 3
            |> (\c ->
                    case Settings.today context.settings of
                        Just today ->
                            -- the last three months: this one is the third, not the first
                            c |> Calendar.setToday today |> Calendar.showDate (Date.addMonths -2 today)

                        Nothing ->
                            c
               )
    , weekTable = Table.init "student-attendance-week"
    , courseTable = Table.init "student-attendance-courses"
    }


{-| The tab was opened: ask once.
-}
activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    case model.data of
        Remote.NotAsked ->
            ( { model | data = Remote.Loading }, load context model.base model.id model.week )

        _ ->
            ( model, Cmd.none )


load : Context -> String -> Int -> String -> Cmd Msg
load context base id week =
    Ui.get context.settings
        (base ++ String.fromInt id ++ "/attendance" ++ weekQuery week)
        Data.decoder
        Got


weekQuery : String -> String
weekQuery week =
    if String.isEmpty week then
        ""

    else
        "?week=" ++ week


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model | data = data, week = Remote.toMaybe data |> Maybe.map .weekFrom |> Maybe.withDefault model.week }, Cmd.none, effect )

        Retry ->
            ( { model | data = Remote.refresh model.data }, load context model.base model.id model.week, NoEffect )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                chosen =
                    Calendar.value calendar |> Maybe.map Date.toIso
            in
            case chosen of
                Just day ->
                    if Calendar.value model.calendar |> Maybe.map Date.toIso |> (/=) chosen then
                        ( { model | calendar = calendar, week = day, data = Remote.refresh model.data }
                        , Cmd.batch [ Cmd.map CalendarMsg cmd, load context model.base model.id day ]
                        , NoEffect
                        )

                    else
                        ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, NoEffect )

                Nothing ->
                    ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, NoEffect )

        StepWeek step ->
            let
                week =
                    if step == 0 then
                        Settings.today context.settings |> Maybe.map Date.toIso |> Maybe.withDefault model.week

                    else
                        Date.fromIso model.week |> Maybe.map (Date.addDays (7 * step) >> Date.toIso) |> Maybe.withDefault model.week
            in
            ( { model | week = week, data = Remote.refresh model.data }, load context model.base model.id week, NoEffect )

        WeekTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.weekTable
            in
            ( { model | weekTable = table }, Cmd.map WeekTableMsg cmd, NoEffect )

        CourseTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.courseTable
            in
            ( { model | courseTable = table }, Cmd.map CourseTableMsg cmd, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (text locale "Fravær siste tre måneder" "Absence, the last three months"), Card.headingLevel 2 ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "student-attendance-summary", RemoteView.settings settings ]
                model.data
                (summary settings model)
            )
        , Card.view [ Card.title (text locale "Uken" "The week"), Card.headingLevel 2 ]
            (weekCard settings model)
        , Card.view [ Card.title (text locale "Udokumentert fravær per fag" "Undocumented absence per course"), Card.headingLevel 2 ]
            [ Table.view CourseTableMsg
                [ Table.ariaLabel (text locale "Udokumentert fravær per fag" "Undocumented absence per course")
                , Table.settings settings
                , Table.columns (courseColumns settings)
                , Table.rowId Ids.int .sectionId
                , Table.remote (Remote.map .courses model.data)
                , Table.onRetry Retry
                , Table.emptyState [ EmptyState.title (text locale "Ingen førte lister ennå" "No registers taken yet") ]
                ]
                model.courseTable
            ]
        ]


summary : Settings.Settings -> Model -> Attendance -> List (Html Msg)
summary settings model data =
    let
        locale =
            Settings.locale settings

        marks day =
            Date.fromIso day.date
                |> Maybe.map
                    (\d ->
                        if day.absent + day.excused == day.marks then
                            Calendar.dot d Theme.Danger (text locale "Borte hele dagen" "Away the whole day")

                        else
                            Calendar.dot d Theme.Warning (text locale "Borte deler av dagen" "Away part of the day")
                    )

        withAbsence =
            List.filter (\d -> d.absent + d.excused > 0) data.days
    in
    [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
        [ DescriptionList.text (text locale "Til stede" "Present") (String.fromInt data.counts.present)
        , DescriptionList.text (text locale "Udokumentert fravær" "Absent") (String.fromInt data.counts.absent)
        , DescriptionList.text (text locale "For sent" "Late") (String.fromInt data.counts.late)
        , DescriptionList.text (text locale "Dokumentert fravær" "Excused") (String.fromInt data.counts.excused)
        , DescriptionList.text (text locale "Skoleaktivitet" "School activity") (String.fromInt data.counts.activity)
        ]
    , Calendar.view CalendarMsg
        [ Calendar.settings settings
        , Calendar.ariaLabel (text locale "Velg en dag for å se uken" "Choose a day to see its week")
        , Calendar.remote (Remote.Loaded (List.filterMap marks withAbsence))
        ]
        model.calendar
    ]


weekCard : Settings.Settings -> Model -> List (Html Msg)
weekCard settings model =
    let
        locale =
            Settings.locale settings

        range =
            Remote.toMaybe model.data
                |> Maybe.map (\d -> Ui.date settings d.weekFrom ++ " – " ++ Ui.date settings d.weekTo)
                |> Maybe.withDefault ""
    in
    [ Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ Button.view [ Button.small, Button.secondary, Button.id "attendance-week-previous", Button.onClick (StepWeek -1), Button.settings settings ] (text locale "Forrige uke" "Previous week")
        , Button.view [ Button.small, Button.secondary, Button.id "attendance-week-today", Button.onClick (StepWeek 0), Button.settings settings ] (text locale "Denne uken" "This week")
        , Button.view [ Button.small, Button.secondary, Button.id "attendance-week-next", Button.onClick (StepWeek 1), Button.settings settings ] (text locale "Neste uke" "Next week")
        , Html.span [ Html.Attributes.id "attendance-week-range" ] [ Html.text range ]
        ]
    , Table.view WeekTableMsg
        [ Table.ariaLabel (text locale "Ukens fravær per time" "The week's attendance by period")
        , Table.settings settings
        , Table.columns (weekColumns settings)
        , Table.rowId Ids.string .date
        , Table.remote (Remote.map weekRows model.data)
        , Table.onRetry Retry
        , Table.emptyState [ EmptyState.title (text locale "Ingen førte lister denne uken" "No registers taken this week") ]
        ]
        model.weekTable
    ]


type alias WeekRow =
    { date : String, marks : List WeekMark }


{-| One row per school day of the week that has marks, Monday to Friday.
-}
weekRows : Attendance -> List WeekRow
weekRows data =
    case Date.fromIso data.weekFrom of
        Nothing ->
            []

        Just monday ->
            List.range 0 4
                |> List.map (\i -> Date.toIso (Date.addDays i monday))
                |> List.map (\d -> { date = d, marks = List.filter (\m -> m.date == d) data.week })
                |> List.filter (\r -> not (List.isEmpty r.marks))


away : WeekRow -> Int
away row =
    List.length (List.filter (\m -> m.status == Absent || m.status == Excused) row.marks)


weekColumns : Settings.Settings -> List (Table.Column WeekRow Msg)
weekColumns settings =
    let
        locale =
            Settings.locale settings

        day row =
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Html.text (Ui.date settings row.date)
                , if away row == 0 then
                    Html.text ""

                  else if away row == List.length row.marks then
                    Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (text locale "Hele dagen" "Whole day")

                  else
                    Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (text locale "Deler av dagen" "Part of the day")
                ]

        period n =
            Table.text (Table.columnId ("p" ++ String.fromInt n))
                (text locale "Time " "Period " ++ String.fromInt n)
                (\row -> row.marks |> List.filter (\m -> m.period == n) |> List.map (.status >> Attendance.statusCode) |> String.join " ")
                [ Table.width 90, Table.unsortable, Table.cell (\row -> Layout.row [ Layout.gap 1 ] (List.map (markBadge settings) (List.filter (\m -> m.period == n) row.marks))) ]
    in
    Table.text (Table.columnId "day") (text locale "Dag" "Day") .date [ Table.minWidth 260, Table.unsortable, Table.cell day ]
        :: List.map period (List.range 1 7)


markBadge : Settings.Settings -> WeekMark -> Html msg
markBadge settings m =
    let
        locale =
            Settings.locale settings
    in
    Html.span [ Html.Attributes.title (m.course ++ ": " ++ statusName locale m.status) ]
        [ Badge.view [ Badge.tone (statusTone m.status), Badge.settings settings ] (Attendance.statusCode m.status) ]


statusTone : Status -> Theme.Tone
statusTone status =
    case status of
        Absent ->
            Theme.Danger

        Late ->
            Theme.Warning

        Excused ->
            Theme.Info

        _ ->
            Theme.Neutral


statusName : Locale -> Status -> String
statusName locale status =
    case status of
        Present ->
            text locale "til stede" "present"

        Absent ->
            text locale "udokumentert fravær" "absent"

        Late ->
            text locale "for sent" "late"

        Excused ->
            text locale "dokumentert fravær" "excused"

        Activity ->
            text locale "skoleaktivitet" "school activity"


courseColumns : Settings.Settings -> List (Table.Column CourseAbsence Msg)
courseColumns settings =
    let
        locale =
            Settings.locale settings

        share c =
            Format.percent locale 1 (toFloat c.shareBp / 10000)

        limit c =
            if c.overLimit then
                Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (text locale "Over grensen: ikke vurdert" "Over the limit: not assessed")

            else if c.warning then
                Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (text locale "Nær grensen" "Near the limit")

            else
                Html.text ""
    in
    [ Table.text (Table.columnId "section") (text locale "Gruppe" "Section") .section [ Table.minWidth 180 ]
    , Table.int (Table.columnId "marks") (text locale "Timer ført" "Lessons held") .marks [ Table.alignRight, Table.width 120 ]
    , Table.int (Table.columnId "absent") (text locale "Udokumentert fravær" "Absent") .absent [ Table.alignRight, Table.width 190 ]
    , Table.text (Table.columnId "share") (text locale "Andel" "Share") share [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "limit") (text locale "Grense" "Limit") (\c -> limitText c) [ Table.minWidth 220, Table.unsortable, Table.cell limit ]
    ]


limitText : CourseAbsence -> String
limitText c =
    if c.overLimit then
        "over"

    else if c.warning then
        "warning"

    else
        ""
