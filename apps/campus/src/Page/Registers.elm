module Page.Registers exposing (Model, Msg, init, update, view)

{-| Registers of the day (S12): a calendar with dots on days that have registers missing, the three
tiles and the day's lessons by period. A teacher sees their own and the lessons they cover; the
office sees all, with a "missing only" switch.
-}

import Api
import Api.Attendance as Attendance exposing (DayAnswer, DayLesson)
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.TimetableLesson exposing (longDate, text)
import Plural
import Route
import RouteTitle
import Timetable
import Ui exposing (Effect(..))


type alias Model =
    { date : String
    , calendar : Calendar.State
    , day : Remote DayAnswer
    , missing : Remote (List String)
    , onlyMissing : Bool
    , table : Table.State Int
    , keys : KlarApi.Keys
    , reminding : Bool
    , note : Maybe String
    }


type Msg
    = CalendarMsg Calendar.Msg
    | GotDay (Result Remote.Problem DayAnswer)
    | GotMissing (Result Remote.Problem (List String))
    | TableMsg Table.Msg
    | OnlyMissing Bool
    | Retry
    | Remind
    | Reminded (KlarApi.Reply Attendance.Reminded)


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
                    Calendar.init "registers-date" |> Calendar.setToday d |> Calendar.setValue (Just d)

                Nothing ->
                    Calendar.init "registers-date"
    in
    ( { date = date
      , calendar = calendar
      , day = Remote.Loading
      , missing = Remote.Loading
      , onlyMissing = False
      , table = Table.init "registers-table"
      , keys = KlarApi.keys nonce
      , reminding = False
      , note = Nothing
      }
    , Cmd.batch [ loadDay context date, today |> Maybe.map (loadMissing context) |> Maybe.withDefault Cmd.none ]
    )


loadDay : Context -> String -> Cmd Msg
loadDay context date =
    Ui.get context.settings ("/api/attendance/day?date=" ++ date) Attendance.dayDecoder GotDay


loadMissing : Context -> Date.Date -> Cmd Msg
loadMissing context today =
    Ui.get context.settings
        ("/api/attendance/missing-days?from=" ++ Date.toIso (Date.addDays -30 today) ++ "&to=" ++ Date.toIso today)
        Attendance.missingDaysDecoder
        GotMissing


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
                ( { model | calendar = calendar, date = chosen, day = Remote.refresh model.day }
                , Cmd.batch [ Cmd.map CalendarMsg cmd, loadDay context chosen ]
                , NoEffect
                )

            else
                ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, NoEffect )

        GotDay result ->
            let
                ( day, effect ) =
                    Ui.settle model.day result
            in
            ( { model | day = day }, Cmd.none, effect )

        GotMissing result ->
            let
                ( missing, effect ) =
                    Ui.settle model.missing result
            in
            ( { model | missing = missing }, Cmd.none, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        OnlyMissing on ->
            ( { model | onlyMissing = on }, Cmd.none, NoEffect )

        Remind ->
            let
                due =
                    Remote.toMaybe model.day |> Maybe.map (\d -> List.filter (\l -> l.state == "missing") d.items) |> Maybe.withDefault []

                -- the server passes over a teacher it reminded in the last half hour, so two presses are one
                -- reminder; a press later in the day is a new one, though it names the same lessons
                ( keys, sending ) =
                    Api.writeAnew
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/attendance/remind"
                        , body = Just (Encode.object [ ( "lessonIds", Encode.list (.id >> Encode.int) due ) ])
                        , decoder = Attendance.remindedDecoder
                        , toMsg = Reminded
                        }
                        model.keys
            in
            ( { model | keys = keys, reminding = True, note = Nothing }
            , sending
            , NoEffect
            )

        Reminded reply ->
            let
                locale =
                    Settings.locale context.settings

                ( keys, result ) =
                    KlarApi.settle reply model.keys

                note =
                    case result of
                        Ok done ->
                            remindText locale done

                        Err _ ->
                            text locale "Kunne ikke sende påminnelser" "Could not send the reminders"
            in
            ( { model | reminding = False, keys = keys, note = Just note }, Cmd.none, Ui.ended result )

        Retry ->
            ( { model | day = Remote.refresh model.day, missing = Remote.refresh model.missing }
            , Cmd.batch [ loadDay context model.date, Settings.today context.settings |> Maybe.map (loadMissing context) |> Maybe.withDefault Cmd.none ]
            , NoEffect
            )


{-| "5 lessons reminded. 16 not: the teacher has no user account." Each reason is said with its own number.
-}
remindText : Locale -> Attendance.Reminded -> String
remindText locale done =
    let
        rest =
            done.skipped - done.recentlyReminded - done.noAccount

        part n nb en =
            if n > 0 then
                [ String.fromInt n ++ " " ++ text locale nb en ]

            else
                []

        reasons =
            part done.recentlyReminded "er påminnet de siste 30 minuttene" "reminded in the last 30 minutes"
                ++ part done.noAccount "har en lærer uten brukerkonto" "with a teacher who has no user account"
                ++ part rest "trenger ikke påminnelse lenger" "no longer due"
    in
    Plural.count locale done.reminded { nb = ( "påminnelse sendt.", "påminnelser sendt." ), en = ( "reminder sent.", "reminders sent." ) }
        ++ (if List.isEmpty reasons then
                ""

            else
                text locale " Hoppet over: " " Skipped: " ++ String.join ", " reasons ++ "."
           )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        office =
            Context.can context "attendance.amend"

        tile label id toStat =
            Stat.view [ Stat.label label, Stat.id id, Stat.onRetry Retry, Stat.remote model.day toStat, Stat.settings settings ]

        rows =
            Remote.map
                (\d ->
                    if model.onlyMissing then
                        List.filter (\l -> l.state == "missing") d.items

                    else
                        d.items
                )
                model.day
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.Registers
            , subtitle = longDate locale model.date
            , back = Nothing
            , actions = remindButton context model
            , badges = []
            }
        , case model.note of
            Just note ->
                Alert.viewWith [ Alert.id "remind-result", Alert.tone Theme.Success, Alert.settings settings ] [ Html.text note ]

            Nothing ->
                Html.text ""
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ tile (tx "Førte lister" "Registers taken") "tile-taken" (\d -> [ Stat.int d.taken ])
            , tile (tx "Mangler" "Registers missing") "tile-missing" (\d -> [ Stat.int d.missing ])
            , tile (tx "Oppmøte" "Attendance rate")
                "tile-rate"
                (\d ->
                    case d.rateBp of
                        Just bp ->
                            [ Stat.decimal 1 (toFloat bp / 100), Stat.unit "%" ]

                        Nothing ->
                            [ Stat.value "–", Stat.caption (tx "Ingen lister er ført" "No registers yet") ]
                )
            ]
        , Calendar.view CalendarMsg
            [ Calendar.settings settings
            , Calendar.ariaLabel (tx "Velg dag" "Choose a day")
            , Calendar.remote
                (Remote.map
                    (List.filterMap Date.fromIso >> List.map (\d -> Calendar.dot d Theme.Danger (tx "Lister mangler" "Registers missing")))
                    model.missing
                )
            , Calendar.onRetry Retry
            ]
            model.calendar
        , if office then
            Switch.view
                [ Switch.id "registers-only-missing"
                , Switch.label (tx "Bare de som mangler" "Missing only")
                , Switch.checked model.onlyMissing
                , Switch.onCheck OnlyMissing
                , Switch.settings settings
                ]

          else
            Html.text ""
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Timene denne dagen" "The day's lessons")
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.remote rows
            , Table.onRetry Retry
            ]
            model.table
        ]


columns : Settings.Settings -> List (Table.Column DayLesson Msg)
columns settings =
    let
        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en
    in
    [ Table.text (Table.columnId "period") (tx "Time" "Period") (\l -> String.fromInt l.period) [ Table.width 85 ]
    , Table.text (Table.columnId "time") (tx "Tid" "Time") (\l -> Timetable.clock l.startsMin ++ "–" ++ Timetable.clock l.endsMin) [ Table.width 120 ]
    , Table.text (Table.columnId "section")
        (tx "Gruppe" "Section")
        .section
        [ Table.minWidth 160
        , Table.cell (\l -> ListKit.link settings (Route.Register l.id) l.section)
        ]
    , Table.text (Table.columnId "teacher")
        (tx "Lærer" "Teacher")
        (\l ->
            if String.isEmpty l.substitute then
                l.teacher

            else
                l.substitute ++ tx " (vikar)" " (cover)"
        )
        [ Table.minWidth 150 ]
    , Table.text (Table.columnId "room") (tx "Rom" "Room") .room [ Table.width 90 ]
    , Table.text (Table.columnId "state")
        (tx "Status" "State")
        (stateName locale)
        [ Table.width 110
        , Table.cell (\l -> Badge.view [ Badge.tone (stateTone l.state), Badge.settings settings ] (stateName locale l))
        ]
    , Table.text (Table.columnId "counts")
        (tx "Til stede / borte / for sent / dokumentert" "Present / absent / late / excused")
        (\l ->
            if l.state == "taken" then
                String.fromInt l.present ++ " / " ++ String.fromInt l.absent ++ " / " ++ String.fromInt l.late ++ " / " ++ String.fromInt l.excused

            else
                ""
        )
        [ Table.width 250 ]
    ]


stateName : Locale -> DayLesson -> String
stateName locale l =
    case l.state of
        "taken" ->
            text locale "Ført" "Taken"

        "missing" ->
            text locale "Mangler" "Missing"

        "cancelled" ->
            text locale "Avlyst" "Cancelled"

        _ ->
            text locale "Senere" "Later"


stateTone : String -> Theme.Tone
stateTone state =
    case state of
        "taken" ->
            Theme.Success

        "missing" ->
            Theme.Danger

        _ ->
            Theme.Neutral


remindButton : Context -> Model -> List (Html Msg)
remindButton context model =
    let
        locale =
            Settings.locale context.settings

        missing =
            Remote.toMaybe model.day |> Maybe.map (\d -> d.missing) |> Maybe.withDefault 0
    in
    if Context.can context "attendance.amend" && missing > 0 then
        [ Button.view
            [ Button.id "remind-teachers"
            , Button.onClick Remind
            , Button.loading model.reminding
            , Button.settings context.settings
            ]
            (text locale "Påminn lærere" "Remind teachers")
        ]

    else
        []
