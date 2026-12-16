module Page.TimetableLesson exposing (Wanted, fromQuery, lessonDetails, lessonList, longDate, markers, noSchoolAlert, schoolDayFrom, text)

{-| The parts of the timetable screen that read one lesson or one date and know nothing of its
model: the long date, the lesson drawer's details, the phone's list of the day, the calendar's
markers and the "No school" alert.
-}

import Api.Timetable exposing (CalendarAnswer, Lesson)
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Timetable
import Ui
import Url


{-| "Monday 14 December" (nb: "mandag 14. desember") for an ISO date.
-}
longDate : Locale -> String -> String
longDate locale iso =
    case Date.fromIso iso of
        Just d ->
            Locale.weekdayLong locale (Date.weekday d)
                ++ " "
                ++ String.fromInt (Date.day d)
                ++ (if Locale.toCode locale == "nb" then
                        ". "

                    else
                        " "
                   )
                ++ Locale.monthLong locale (Date.month d)

        Nothing ->
            iso


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


markers : Locale -> CalendarAnswer -> List Calendar.Marker
markers locale answer =
    answer.noSchool
        |> List.filterMap Date.fromIso
        |> List.map (\d -> Calendar.dot d Theme.Warning (text locale "Skolefri" "No school"))


{-| The alert for a day with no school, empty on any other day.
-}
noSchoolAlert : Settings.Settings -> String -> Remote CalendarAnswer -> Html msg
noSchoolAlert settings date marks =
    let
        locale =
            Settings.locale settings
    in
    case
        marks
            |> Remote.toMaybe
            |> Maybe.map .events
            |> Maybe.withDefault []
            |> List.filter (\e -> e.noSchool && e.fromDate <= date && e.toDate >= date)
            |> List.head
    of
        Just e ->
            Alert.view [ Alert.tone Theme.Info, Alert.title (text locale "Skolefri" "No school"), Alert.settings settings ] e.title

        Nothing ->
            Html.text ""


{-| The day's lessons as a list, the phone's way to read and open them.
-}
lessonList : Settings.Settings -> Remote (List Lesson) -> Html msg
lessonList settings lessons =
    let
        locale =
            Settings.locale settings
    in
    case lessons of
        Remote.Loaded list ->
            if List.isEmpty list then
                Html.text ""

            else
                Html.ul [ Html.Attributes.id "timetable-list", Html.Attributes.attribute "aria-label" (text locale "Timer denne dagen" "Lessons of the day") ]
                    (List.map
                        (\l ->
                            Html.li []
                                [ Html.text
                                    (Timetable.clock l.startsMin
                                        ++ " "
                                        ++ l.section
                                        ++ ", "
                                        ++ l.room
                                    )
                                ]
                        )
                        list
                    )

        _ ->
            Html.text ""


lessonDetails : Settings.Settings -> Lesson -> Html msg
lessonDetails settings l =
    let
        locale =
            Settings.locale settings

        none value =
            if String.isEmpty value then
                "–"

            else
                value
    in
    Layout.stack [ Layout.gap 3 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            ([ DescriptionList.html (text locale "Gruppe" "Section") (ListKit.link settings (Route.SectionDetail l.sectionId) l.section)
             , DescriptionList.text (text locale "Fag" "Course") (l.courseCode ++ " " ++ l.courseTitle)
             , DescriptionList.text (text locale "Dato" "Date") (Ui.date settings l.date)
             , DescriptionList.text (text locale "Tid" "Time")
                (Timetable.clock l.startsMin
                    ++ "–"
                    ++ Timetable.clock l.endsMin
                    ++ (if l.length == 2 then
                            text locale " (dobbelttime)" " (double lesson)"

                        else
                            ""
                       )
                )
             , DescriptionList.text (text locale "Rom" "Room") (none l.room)
             , DescriptionList.text (text locale "Lærer" "Teacher") (none l.teacher)
             ]
                ++ (if String.isEmpty l.substitute then
                        []

                    else
                        [ DescriptionList.text (text locale "Vikar" "Substitute") l.substitute ]
                   )
                ++ [ DescriptionList.text (text locale "Elever" "Students") (String.fromInt l.enrolled)
                   , DescriptionList.text (text locale "Oppmøteliste" "Register")
                        (if l.registerStatus == "taken" then
                            text locale "Tatt" "Taken"

                         else
                            text locale "Ikke tatt" "Not taken"
                        )
                   ]
            )
        , case l.status of
            "cancelled" ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (text locale "Avlyst" "Cancelled"), Alert.settings settings ] (none l.cancelReason)

            "substituted" ->
                Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (text locale "Vikar" "Substitute")

            _ ->
                Html.text ""
        ]


{-| The next school day before or after a date (Saturday and Sunday are skipped).
-}
schoolDayFrom : Int -> String -> String
schoolDayFrom step iso =
    case Date.fromIso iso of
        Just d ->
            Date.toIso (stepOverWeekend (clamp -1 1 step) (Date.addDays step d))

        Nothing ->
            iso


stepOverWeekend : Int -> Date -> Date
stepOverWeekend step d =
    if Date.weekday d >= 6 then
        stepOverWeekend step (Date.addDays step d)

    else
        d


type alias Wanted =
    { date : String, building : String, page : Int, mode : String, kind : String, who : String }


fromQuery : String -> String -> Wanted
fromQuery today query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    { date =
        case Date.fromIso (get "date") of
            Just d ->
                Date.toIso d

            Nothing ->
                today
    , building = get "building"
    , page = String.toInt (get "rooms") |> Maybe.withDefault 1 |> max 1
    , mode =
        if get "view" == "week" then
            "week"

        else
            "day"
    , kind = get "kind"
    , who = get "who"
    }
