module Page.PrintTranscript exposing (document)

{-| The transcript of a student (S34): every closed term with a published card, its courses, marks and the
credits they earned, and the sum. The server counts; the page only draws.
-}

import Api.ReportCards exposing (Transcript, TranscriptTerm)
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.DescriptionList as DescriptionList
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Page.PrintKit as Kit


document : Settings -> Transcript -> Html msg
document settings t =
    let
        tx nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }

        term : TranscriptTerm -> List (Html msg)
        term x =
            [ Html.h2 [] [ Html.text x.term ]
            , Html.p []
                [ Html.text
                    (tx "Utstedt " "Issued "
                        ++ Kit.date settings x.issuedOn
                        ++ (x.correctedOn |> Maybe.map (\day -> tx ", rettet " ", corrected " ++ Kit.date settings day) |> Maybe.withDefault "")
                    )
                ]
            , Kit.table
                { id = "transcript-" ++ String.fromInt x.cardId
                , label = x.term
                , columns =
                    [ Kit.text (tx "Kode" "Code") .courseCode
                    , Kit.text (tx "Fag" "Course") .courseTitle
                    , Kit.right (tx "Karakter" "Mark") .mark
                    , Kit.right (tx "Poeng" "Credits") (.credits >> String.fromInt)
                    ]
                , rows = x.lines
                , foot = [ ( tx "Sum" "Total", String.fromInt x.credits ) ]
                }
            ]
    in
    Kit.sheet []
        [ Html.h1 [] [ Html.text (t.school ++ ": " ++ tx "Karakterutskrift" "Transcript") ]
        , DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
            [ DescriptionList.text (tx "Elev" "Student") t.studentName
            , DescriptionList.text (tx "Elevnummer" "Student number") t.number
            , DescriptionList.text (tx "Fødselsdato" "Date of birth") (Kit.date settings t.dateOfBirth)
            , DescriptionList.text (tx "Klasse" "Group") t.group
            ]
        , if List.isEmpty t.terms then
            Html.p [] [ Html.text (tx "Eleven har ingen utstedte vitnemål ennå." "The student has no published report cards yet.") ]

          else
            Html.div [] (List.concatMap term t.terms)
        , Html.p [ Attributes.id "transcript-credits" ]
            [ Html.strong [] [ Html.text (tx "Poeng i alt: " "Total credits: " ++ String.fromInt t.credits) ]
            , Html.text (tx ". Karakterene 1 og IV gir ingen poeng." ". The marks 1 and IV earn no credits.")
            ]
        , Html.p [] [ Html.text (tx "Skrevet ut " "Printed " ++ Kit.date settings t.today) ]
        , Kit.signature [ tx "For skolen" "For the school" ]
        ]
