module Page.GradebookPanel exposing (Config, view)

{-| The side panel of the gradebook (S17, 5.3): it follows the focused cell and shows the flag as a `Radio`,
the comment, the student's category averages and the projected result next to the saved one. It holds no
state: the page keeps the `pending` edits and passes the rows in.
-}

import Api.Gradebook exposing (Assessment, Category)
import Api.Scores exposing (Cell, Row)
import Html exposing (Html)
import Html.Attributes
import Klar.Layout as Layout
import Klar.Radio as Radio
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Page.TimetableLesson exposing (text)
import Scoring exposing (Frame)


type alias Config msg =
    { settings : Settings
    , readOnly : Bool
    , frame : Frame
    , categories : List Category
    , assessment : Assessment
    , saved : Row
    , effective : Row
    , cell : Cell
    , onFlag : String -> msg
    , onComment : String -> msg
    }


view : Config msg -> Html msg
view config =
    let
        locale =
            Settings.locale config.settings

        tx nb en =
            text locale nb en

        flagOption value nb en =
            Radio.option value (tx nb en)

        averages =
            Scoring.categoryAverages config.frame config.effective

        categoryName id =
            config.categories |> List.filter (\c -> c.id == id) |> List.head |> Maybe.map .name |> Maybe.withDefault ""

        change before after =
            if before == after then
                after

            else
                before ++ " -> " ++ after

        savedText =
            Scoring.percentText locale (Scoring.percentOfRow config.frame config.saved)

        projectedText =
            Scoring.percentText locale (Scoring.percentOfRow config.frame config.effective)

        savedMark =
            Scoring.markOfRow config.frame config.saved

        projectedMark =
            Scoring.markOfRow config.frame config.effective
    in
    Html.aside [ Html.Attributes.id "gradebook-panel", Html.Attributes.attribute "aria-label" (tx "Detaljer for cellen" "Cell details") ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.h2 [ Html.Attributes.id "gradebook-panel-title" ] [ Html.text (config.assessment.title ++ ", " ++ config.effective.name) ]
            , Radio.view
                [ Radio.id "panel-flag"
                , Radio.label (tx "Merke" "Flag")
                , Radio.options
                    [ flagOption "none" "Ingen" "None"
                    , flagOption "missing" "Mangler (teller som null)" "Missing (counts as zero)"
                    , flagOption "excused" "Fritatt (utelatt)" "Excused (left out)"
                    , flagOption "late" "Sent" "Late"
                    ]
                , Radio.selected (Just config.cell.flag)
                , Radio.onChange config.onFlag
                , Radio.disabled config.readOnly
                ]
            , TextArea.view
                [ TextArea.id "panel-comment"
                , TextArea.label (tx "Kommentar" "Comment")
                , TextArea.value config.cell.comment
                , TextArea.onInput config.onComment
                , TextArea.rows 3
                , TextArea.maxLength 500
                , TextArea.disabled config.readOnly
                , TextArea.settings config.settings
                ]
            , Html.p [ Html.Attributes.id "panel-projected" ]
                [ Text.secondary
                    (tx "Resultat: " "Result: "
                        ++ change savedText projectedText
                        ++ tx ", karakter " ", mark "
                        ++ change savedMark projectedMark
                    )
                ]
            , Html.ul [ Html.Attributes.id "panel-categories" ]
                (List.map
                    (\( id, bp ) ->
                        Html.li [] [ Html.text (categoryName id ++ ": " ++ Scoring.percentText locale bp) ]
                    )
                    averages
                )
            ]
        ]
