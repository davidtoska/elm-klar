module Page.AbsenceLogColumns exposing (columns, statusName)

{-| The columns of the absence log and the words for a mark's status. Split out of `Page.AbsenceLog`.
-}

import Api.AbsenceLog exposing (LogRow)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.TimetableLesson exposing (text)
import Route
import Ui


statusName : Settings.Settings -> String -> String
statusName settings status =
    let
        locale =
            Settings.locale settings
    in
    case status of
        "absent" ->
            text locale "Udokumentert fravær" "Absent"

        "late" ->
            text locale "For sent" "Late"

        "excused" ->
            text locale "Dokumentert fravær" "Excused"

        "activity" ->
            text locale "Aktivitet" "Activity"

        _ ->
            text locale "Til stede" "Present"


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "absent" ->
            Theme.Danger

        "late" ->
            Theme.Warning

        "excused" ->
            Theme.Info

        _ ->
            Theme.Neutral


columns : Settings.Settings -> List (Table.Column LogRow msg)
columns settings =
    let
        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en
    in
    [ Table.text (Table.columnId "date") (tx "Dato" "Date") (.date >> Ui.date settings) [ Table.width 120 ]
    , Table.int (Table.columnId "period") (tx "Time" "Period") .period [ Table.alignRight, Table.width 80 ]
    , Table.text (Table.columnId "student") (tx "Elev" "Student") .student [ Table.minWidth 200, Table.cell (\r -> ListKit.link settings (Route.StudentDetail r.studentId) r.student) ]
    , Table.text (Table.columnId "group") (tx "Klasse" "Group") .group [ Table.width 90 ]
    , Table.text (Table.columnId "section") (tx "Gruppe" "Section") .section [ Table.minWidth 180 ]
    , Table.badge (Table.columnId "status") (tx "Status" "Status") (\r -> ( statusTone r.status, statusName settings r.status )) [ Table.width 190 ]
    , Table.text (Table.columnId "minutes") (tx "Minutter" "Minutes") (\r -> r.minutes |> Maybe.map String.fromInt |> Maybe.withDefault "") [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "note") (tx "Merknad" "Note") .note [ Table.minWidth 160 ]
    , Table.text (Table.columnId "takenBy") (tx "Ført av" "Taken by") .takenBy [ Table.minWidth 140 ]
    ]
