module Page.Cover exposing (Model, Msg, init, overlays, update, view)

{-| Screen 33, Cover (S27): for one day (a `Calendar`) the teachers who are away, the lessons that
need cover and, for each, the server's ranked list of free teachers in a `Select` with "Assign".
An absence is recorded in a `Drawer` (teacher, days, reason). Assigning is the lesson PATCH with
`substituteId`; the server tells the substitute.
-}

import Api
import Api.Cover as Data exposing (Answer, Lesson, Teacher)
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Drawer as Drawer
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.CoverSpec as Spec
import Page.TimetableChange as TimetableChange
import Page.TimetableLesson exposing (longDate, text)
import Plural
import Route
import RouteTitle
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { date : String
    , calendar : Calendar.State
    , data : Remote Answer
    , table : Table.State Int
    , picks : Dict Int (Select.State Int)
    , assigning : Maybe Int
    , teachers : Remote (List Teacher)
    , drawer : Drawer.State
    , form : Form.State ()
    , keys : KlarApi.Keys
    , formKeys : KlarApi.Keys
    , refused : Maybe ( Int, String )
    }


type Msg
    = CalendarMsg Calendar.Msg
    | Got (Result Remote.Problem Answer)
    | GotTeachers (Result Remote.Problem (List Teacher))
    | TableMsg Table.Msg
    | PickMsg Int (Select.Msg Int)
    | Assign Lesson
    | Assigned Int (KlarApi.Reply ())
    | Retry
    | OpenAbsence
    | CloseDrawer
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Int)


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    let
        today =
            Settings.today context.settings

        date =
            today |> Maybe.map Date.toIso |> Maybe.withDefault "2000-01-03"

        calendar =
            case today of
                Just d ->
                    Calendar.init "cover-date" |> Calendar.setToday d |> Calendar.setValue (Just d)

                Nothing ->
                    Calendar.init "cover-date"
    in
    ( { date = date
      , calendar = calendar
      , data = Remote.Loading
      , table = Table.init "cover-table"
      , picks = Dict.empty
      , assigning = Nothing
      , teachers = Remote.Loading
      , drawer = Drawer.init "cover-drawer"
      , form = Form.init Spec.form |> Form.markClean
      , keys = KlarApi.keys nonce
      , formKeys = KlarApi.keys (nonce ++ "-form")
      , refused = Nothing
      }
    , Cmd.batch [ load context date, Ui.get context.settings "/api/timetable/teachers" Data.teachersDecoder GotTeachers ]
    )


load : Context -> String -> Cmd Msg
load context date =
    Ui.get context.settings ("/api/cover?date=" ++ date) Data.answerDecoder Got


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                chosen =
                    Calendar.value calendar |> Maybe.map Date.toIso |> Maybe.withDefault model.date
            in
            if chosen /= model.date then
                ( { model | calendar = calendar, date = chosen, data = Remote.refresh model.data, picks = Dict.empty }
                , Cmd.batch [ Cmd.map CalendarMsg cmd, load context chosen ]
                , NoEffect
                )

            else
                ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, NoEffect )

        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model | data = data }, Cmd.none, effect )

        GotTeachers result ->
            let
                ( teachers, effect ) =
                    Ui.settle model.teachers result
            in
            ( { model | teachers = teachers }, Cmd.none, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        PickMsg id inner ->
            let
                ( pick, cmd ) =
                    Select.update inner (pickOf id model)
            in
            ( { model
                | picks = Dict.insert id pick model.picks
                , refused =
                    -- another teacher for that lesson: what was wrong with the last one no longer holds
                    if Select.value pick == Select.value (pickOf id model) then
                        model.refused

                    else
                        Nothing
              }
            , Cmd.map (PickMsg id) cmd
            , NoEffect
            )

        Assign lesson ->
            case Dict.get lesson.id model.picks |> Maybe.andThen Select.value of
                Just staff ->
                    let
                        ( keys, sending ) =
                            Api.write
                                { language = Context.language context.settings
                                , method = "PATCH"
                                , path = "/api/lessons/" ++ String.fromInt lesson.id
                                , body =
                                    Just
                                        (Encode.object
                                            [ ( "lessonId", Encode.int lesson.id )
                                            , ( "version", Encode.int lesson.version )
                                            , ( "substituteId", Encode.int staff )
                                            ]
                                        )
                                , decoder = Decode.succeed ()
                                , toMsg = Assigned lesson.id
                                }
                                model.keys
                    in
                    ( { model | keys = keys, assigning = Just lesson.id, refused = Nothing }, sending, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Assigned id reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, assigning = Nothing }

                locale =
                    Settings.locale context.settings
            in
            case result of
                Ok () ->
                    ( { settled | picks = Dict.remove id model.picks }
                    , load context model.date
                    , Ui.Notice (text locale "Vikar satt inn" "Cover assigned") ""
                    )

                Err failure ->
                    ( { settled | refused = Just ( id, refusal locale failure ) }, load context model.date, Ui.ended result )

        Retry ->
            ( { model | data = Remote.refresh model.data, teachers = Remote.refresh model.teachers }
            , Cmd.batch [ load context model.date, Ui.get context.settings "/api/timetable/teachers" Data.teachersDecoder GotTeachers ]
            , NoEffect
            )

        OpenAbsence ->
            let
                ( drawer, cmd ) =
                    Drawer.open "cover-record" (Drawer.setInitialFocus [ Form.domId Spec.fields.teacher ] model.drawer)

                day =
                    Date.fromIso model.date |> Maybe.map (\d -> ( d, d ))

                ( keys, formKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | drawer = drawer, keys = keys, formKeys = formKeys, form = Form.init Spec.form |> Form.set Spec.fields.period day |> Form.markClean }
            , Cmd.map DrawerMsg cmd
            , NoEffect
            )

        CloseDrawer ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( formKeys, sending ) =
                    Api.whenValid attempt.request
                        (\r ->
                            { language = Context.language context.settings
                            , method = "POST"
                            , path = "/api/staff-absences"
                            , body = Just (Spec.encode r.values)
                            , decoder = Data.savedDecoder
                            , toMsg = Saved r.ticket
                            }
                        )
                        model.formKeys
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, formKeys = formKeys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) Spec.form model.form

                settled =
                    { model | form = state, formKeys = formKeys }

                locale =
                    Settings.locale context.settings
            in
            case result of
                Ok _ ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer
                    in
                    ( { settled | form = Form.markClean state, drawer = drawer, data = Remote.refresh model.data }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd, load context model.date ]
                    , Ui.Notice (text locale "Fraværet er registrert" "Absence recorded") ""
                    )

                Err failure ->
                    ( settled, Cmd.map FormMsg cmd, Ui.ended result )


{-| Why the teacher could not take the lesson: a clash says each reason, any other refusal its message.
-}
refusal : Locale -> Remote.Problem -> String
refusal locale failure =
    case TimetableChange.clashOf failure |> Maybe.map .clashes of
        Just (first :: rest) ->
            List.map .message (first :: rest) |> String.join " "

        _ ->
            Api.reason locale failure


pickOf : Int -> Model -> Select.State Int
pickOf id model =
    Dict.get id model.picks |> Maybe.withDefault (Select.init ("cover-pick-" ++ String.fromInt id))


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
            Stat.view [ Stat.label label, Stat.id id, Stat.onRetry Retry, Stat.remote model.data toStat, Stat.settings settings ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.Cover
            , subtitle = longDate locale model.date
            , back = Nothing
            , actions =
                [ Button.view [ Button.id "cover-record", Button.onClick OpenAbsence, Button.settings settings ]
                    (tx "Registrer fravær" "Record absence")
                ]
            , badges = []
            }
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ tile (tx "Lærere borte" "Teachers away") "tile-away" (\d -> [ Stat.int (List.length d.absent) ])
            , tile (tx "Timer uten vikar" "Lessons without cover") "tile-uncovered" (\d -> [ Stat.int d.uncovered ])
            ]
        , Calendar.view CalendarMsg
            [ Calendar.settings settings, Calendar.ariaLabel (tx "Velg dag" "Choose a day") ]
            model.calendar
        , absentList locale model
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Timer som trenger vikar" "Lessons that need cover")
            , Table.settings settings
            , Table.columns (columns settings model)
            , Table.rowId Ids.int .id
            , Table.remote (Remote.map .lessons model.data)
            , Table.onRetry Retry
            ]
            model.table
        ]


absentList : Locale -> Model -> Html Msg
absentList locale model =
    case Remote.toMaybe model.data of
        Just answer ->
            Html.ul [ Html.Attributes.id "cover-absent" ]
                (List.map
                    (\a ->
                        Html.li []
                            [ Html.text
                                (a.name
                                    ++ ", "
                                    ++ longDate locale a.from
                                    ++ (if a.to == a.from then
                                            ""

                                        else
                                            " – " ++ longDate locale a.to
                                       )
                                    ++ ", "
                                    ++ reasonName locale a.reason
                                    ++ ", "
                                    ++ Plural.count locale a.lessons { nb = ( "time", "timer" ), en = ( "lesson", "lessons" ) }
                                )
                            ]
                    )
                    answer.absent
                )

        Nothing ->
            Html.text ""


columns : Settings.Settings -> Model -> List (Table.Column Lesson Msg)
columns settings model =
    let
        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en
    in
    -- narrow facts first, so the choice of a teacher, the work of the page, shows without sideways scrolling
    [ Table.text (Table.columnId "period") (tx "Time" "Period") (\l -> String.fromInt l.period ++ ", " ++ Timetable.clock l.startsMin ++ "–" ++ Timetable.clock l.endsMin) [ Table.width 130, Table.unsortable ]
    , Table.text (Table.columnId "section") (tx "Gruppe" "Section") .section [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "room") (tx "Rom" "Room") .room [ Table.width 75, Table.unsortable ]
    , Table.text (Table.columnId "teacher") (tx "Lærer" "Teacher") .teacher [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "state")
        (tx "Vikar" "Cover")
        (\l -> l.substitute)
        [ Table.minWidth 330
        , Table.unsortable
        , Table.cell (cover settings model)
        ]
    ]


cover : Settings.Settings -> Model -> Lesson -> Html Msg
cover settings model l =
    let
        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        options =
            List.map
                (\f ->
                    let
                        department =
                            if f.sameDepartment then
                                tx "Samme avdeling" "Same department"

                            else
                                tx "Annen avdeling" "Other department"

                        option =
                            Select.option f.id f.name |> Select.withMeta (String.fromInt f.load ++ "/" ++ String.fromInt f.max)
                    in
                    if f.full then
                        option
                            |> Select.withDescription (department ++ tx ", har allerede maks antall timer denne uken" ", already at the weekly maximum")
                            |> Select.disabledOption

                    else
                        Select.withDescription department option
                )
                l.free
    in
    if l.covered then
        Badge.view [ Badge.tone Theme.Success, Badge.settings settings ] (tx "Vikar: " "Cover: " ++ l.substitute)

    else if List.isEmpty l.free then
        Badge.view [ Badge.tone Theme.Danger, Badge.settings settings ] (tx "Ingen ledige lærere" "Nobody is free")

    else
        Layout.row [ Layout.gap 2 ]
            [ Select.view (PickMsg l.id)
                [ Select.options options
                , Select.label (tx "Ledig lærer" "Free teacher")
                , Select.labelHidden
                , Select.placeholder (tx "Velg vikar" "Choose cover")
                , Select.errorMaybe
                    (model.refused
                        |> Maybe.andThen
                            (\( id, message ) ->
                                if id == l.id then
                                    Just message

                                else
                                    Nothing
                            )
                    )
                , Select.settings settings
                ]
                (pickOf l.id model)
            , Button.view
                [ Button.id ("cover-assign-" ++ String.fromInt l.id)
                , Button.onClick (Assign l)
                , Button.loading (model.assigning == Just l.id)
                , Button.disabled (Dict.get l.id model.picks |> Maybe.andThen Select.value |> (==) Nothing)
                , Button.settings settings
                ]
                (tx "Sett inn" "Assign")
            ]


reasonName : Locale -> String -> String
reasonName locale reason =
    case reason of
        "illness" ->
            text locale "Sykdom" "Illness"

        "course" ->
            text locale "Kurs" "Course"

        "leave" ->
            text locale "Permisjon" "Leave"

        _ ->
            text locale "Annet" "Other"


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer, Drawer.busy (saving model), Drawer.settings settings ]
        model.drawer
        (text locale "Registrer lærerfravær" "Record teacher absence")
        [ FormLayout.view
            [ FormLayout.id "cover-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            [ FormLayout.requiredNote [ FormLayout.settings settings ]
            , Form.summary bound
            , Form.select bound
                f.teacher
                (Remote.map (List.map (\t -> Select.option t.id t.name)) model.teachers)
                [ Select.onRetry Retry, Select.settings settings ]
            , Form.dateRangePicker bound f.period [ DateRangePicker.maxRangeDays 120, DateRangePicker.settings settings ]
            , Form.select bound
                f.reason
                (Remote.Loaded (List.map (\r -> Select.option r (reasonName locale r)) Spec.reasons))
                [ Select.settings settings ]
            , Form.textInput bound f.note [ TextInput.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "cover-cancel", Button.onClick CloseDrawer, Button.settings settings ] (text locale "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "cover-save", Button.settings settings ]
                    (text locale "Lagre" "Save")
                ]
            ]
        ]
    ]
