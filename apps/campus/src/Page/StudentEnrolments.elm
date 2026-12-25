module Page.StudentEnrolments exposing (view)

{-| The Enrolment tab of a student: every section with its status, and for the registrar Drop and Change
section. A final mark is only in the answer for those who see the student in full; without it there is no
Mark column.
-}

import Api.Sections exposing (StudentEnrolment)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Page.StudentParts exposing (dash)
import Route


type alias Config msg =
    { toTable : Table.Msg -> msg
    , onDrop : String -> StudentEnrolment -> msg
    , onMove : String -> StudentEnrolment -> msg
    }


view : Context -> Config msg -> Remote (List StudentEnrolment) -> Table.State Int -> Html msg
view context config enrolments table =
    let
        settings =
            context.settings

        say nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }

        canWrite =
            Context.can context "enrolment.write"

        open e =
            e.termStatus /= "closed" && (e.status == "enrolled" || e.status == "waitlisted")

        marks =
            Remote.toMaybe enrolments |> Maybe.withDefault [] |> List.any (\e -> e.finalMark /= Nothing)

        statusText e =
            case e.status of
                "enrolled" ->
                    say "Påmeldt" "Enrolled"

                "waitlisted" ->
                    say "Venteliste " "Waiting list " ++ String.fromInt e.position

                "completed" ->
                    say "Fullført" "Completed"

                _ ->
                    say "Meldt av" "Dropped"

        action name e onClick title label =
            let
                id =
                    name ++ String.fromInt e.id
            in
            Button.view
                [ Button.small, Button.secondary, Button.id id, Button.onClick (onClick id e), Button.title (title ++ e.section), Button.settings settings ]
                label

        actions e =
            if canWrite && open e then
                Layout.row [ Layout.gap 2 ]
                    (action "student-drop-" e config.onDrop (say "Meld av " "Drop ") (say "Meld av" "Drop")
                        :: (if List.isEmpty e.alternatives then
                                []

                            else
                                [ action "student-move-" e config.onMove (say "Bytt gruppe for " "Change section of ") (say "Bytt gruppe" "Change section") ]
                           )
                    )

            else
                Html.text ""
    in
    Table.view config.toTable
        [ Table.ariaLabel (say "Påmeldinger" "Enrolments")
        , Table.settings settings
        , Table.columns
            ([ Table.text (Table.columnId "term") (say "Termin" "Term") .term [ Table.minWidth 140 ]
             , Table.text (Table.columnId "section")
                (say "Gruppe" "Section")
                .section
                [ Table.minWidth 160, Table.cell (\e -> Html.a [ Html.Attributes.href (Route.href (Route.SectionDetail e.sectionId)) ] [ Html.text e.section ]) ]
             , Table.text (Table.columnId "block") (say "Blokk" "Block") .block [ Table.width 90 ]
             , Table.text (Table.columnId "status") (say "Status" "Status") statusText [ Table.minWidth 140 ]
             ]
                ++ (if marks then
                        [ Table.text (Table.columnId "mark") (say "Karakter" "Mark") (.finalMark >> Maybe.withDefault "" >> dash) [ Table.width 100 ] ]

                    else
                        []
                   )
                ++ (if canWrite then
                        [ Table.text (Table.columnId "actions") (say "Handling" "Action") (\_ -> "") [ Table.minWidth 240, Table.unsortable, Table.cell actions ] ]

                    else
                        []
                   )
            )
        , Table.rowId Ids.int .id
        , Table.remote enrolments
        , Table.emptyState [ EmptyState.title (say "Ingen påmeldinger" "No enrolments") ]
        ]
        table
