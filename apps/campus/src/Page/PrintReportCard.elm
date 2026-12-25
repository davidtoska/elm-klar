module Page.PrintReportCard exposing (document)

{-| Screen 25, the printed report card (COMMON 1.19): school name, student, term, the course table,
absence in days and lessons (undocumented and documented), the comment, the issue date, the
signatory and the signature lines. The labels follow the language of the settings.
-}

import Api.ReportCards exposing (Card)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.DescriptionList as DescriptionList
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Page.PrintKit as Kit


{-| One card on a page of its own; `id` is the id of its table.
-}
document : Settings -> String -> Card -> Html msg
document settings id c =
    let
        locale =
            Settings.locale settings

        tx nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    Kit.sheet [ Attributes.attribute "aria-label" (c.studentName ++ ", " ++ c.term) ]
        [ Html.h1 [] [ Html.text (c.school ++ ": " ++ tx "Vitnemål" "Report card") ]
        , if c.status == "draft" then
            Html.p [] [ Html.strong [] [ Html.text (tx "Kladd, ikke utstedt" "Draft, not published") ] ]

          else if c.supersededBy /= Nothing then
            Html.p [] [ Html.strong [] [ Html.text (tx "Erstattet av et nyere vitnemål" "Replaced by a newer card") ] ]

          else
            Html.text ""
        , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
            [ DescriptionList.text (tx "Elev" "Student") c.studentName
            , DescriptionList.text (tx "Elevnummer" "Student number") c.number
            , DescriptionList.text (tx "Klasse" "Group") c.group
            , DescriptionList.text (tx "Termin" "Term") c.term
            ]
        , Kit.table
            { id = id
            , label = tx "Fag og karakterer" "Courses and marks"
            , columns =
                [ Kit.text (tx "Fag" "Course") .courseTitle
                , Kit.text (tx "Lærer" "Teacher") .teacherName
                , Kit.right (tx "Prosent" "Percent") (.percentBp >> Kit.percent locale)
                , Kit.right (tx "Karakter" "Mark") .mark
                , Kit.right (tx "Poeng" "Credits") (.credits >> String.fromInt)
                , Kit.text (tx "Kommentar" "Comment") .comment
                ]
            , rows = c.lines
            , foot = []
            }
        , Html.h2 [] [ Html.text (tx "Fravær" "Absence") ]
        , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
            [ DescriptionList.text (tx "Hele dager" "Whole days") (String.fromInt c.days)
            , DescriptionList.text (tx "Timer i alt" "Lessons held") (String.fromInt c.lessons)
            , DescriptionList.text (tx "Timer med udokumentert fravær" "Lessons undocumented") (String.fromInt c.absentLessons)
            , DescriptionList.text (tx "Timer med dokumentert fravær" "Lessons documented") (String.fromInt c.excusedLessons)
            ]
        , Html.h2 [] [ Html.text (tx "Kommentar fra kontaktlæreren" "Homeroom teacher's comment") ]
        , Html.p []
            [ Html.text
                (if String.isEmpty c.homeroomComment then
                    tx "Ingen kommentar" "No comment"

                 else
                    c.homeroomComment
                )
            ]
        , Html.p []
            [ Html.text
                (tx "Utstedt " "Issued "
                    ++ Kit.date settings c.issuedOn
                    ++ (c.correctedOn |> Maybe.map (\day -> tx ", rettet " ", corrected " ++ Kit.date settings day) |> Maybe.withDefault "")
                    ++ ", "
                    ++ c.signatory
                )
            ]
        , Kit.signature [ tx "Rektor" "Principal", tx "Kontaktlærer" "Homeroom teacher" ]
        ]
