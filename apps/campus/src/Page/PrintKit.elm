module Page.PrintKit exposing (Column, date, frame, percent, right, sheet, signature, table, text)

{-| The paper parts the printed documents share (COMMON 1.19): the sheet with its Print button, a plain
table and a signature line. Plain `Html` with inline styles: a printed page has no component for it, and
`print.css` may not name a Klar class.
-}

import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Ui


type alias Column row =
    { label : String, value : row -> String, end : Bool }


text : String -> (row -> String) -> Column row
text label value =
    { label = label, value = value, end = False }


right : String -> (row -> String) -> Column row
right label value =
    { label = label, value = value, end = True }


date : Settings -> String -> String
date =
    Ui.date


{-| "81.5 %" of basis points; a dash where there is no percent.
-}
percent : Locale -> Maybe Int -> String
percent locale bp =
    case bp of
        Just v ->
            Format.decimal locale 1 (toFloat v / 100) ++ " %"

        Nothing ->
            "-"


{-| The sheet: the button (not on paper) and the pages under it.
-}
frame : Settings -> String -> msg -> List (Html msg) -> Html msg
frame settings id onPrint pages =
    Html.main_ [ Attributes.id id, Attributes.style "max-width" "190mm", Attributes.style "margin" "0 auto", Attributes.style "padding" "8mm" ]
        (Html.div [ Attributes.class "print-hide" ]
            [ Button.view [ Button.id "print-button", Button.primary, Button.onClick onPrint, Button.settings settings ]
                (Locale.pick (Settings.locale settings) { nb = "Skriv ut", en = "Print" })
            ]
            :: pages
        )


{-| One document on paper: a section that ends its page, its parts with room between them.
-}
sheet : List (Html.Attribute msg) -> List (Html msg) -> Html msg
sheet attributes parts =
    Html.section
        (attributes
            ++ [ Attributes.class "print-page"
               , Attributes.style "display" "grid"
               , Attributes.style "grid-template-columns" "minmax(0, 1fr)"
               , Attributes.style "gap" "5mm"
               , Attributes.style "padding" "8mm 0 16mm"
               ]
        )
        parts


table : { id : String, label : String, columns : List (Column row), rows : List row, foot : List ( String, String ) } -> Html msg
table config =
    let
        align end =
            Attributes.style "text-align"
                (if end then
                    "right"

                 else
                    "left"
                )

        width =
            List.length config.columns - 1
    in
    -- a phone shows the sheet too: the table scrolls by itself there, the page does not
    Html.div [ Attributes.style "overflow-x" "auto" ]
        [ Html.table [ Attributes.id config.id, Attributes.style "width" "100%", Attributes.style "border-collapse" "collapse", Attributes.attribute "aria-label" config.label ]
            [ Html.thead []
                [ Html.tr []
                    (List.map (\c -> Html.th [ align c.end, Attributes.style "border-bottom" "1px solid #000", Attributes.style "padding" "2px 4px" ] [ Html.text c.label ]) config.columns)
                ]
            , Html.tbody []
                (List.map
                    (\row -> Html.tr [ Attributes.class "print-row" ] (List.map (\c -> Html.td [ align c.end, Attributes.style "padding" "2px 4px" ] [ Html.text (c.value row) ]) config.columns))
                    config.rows
                )
            , Html.tfoot []
                (List.map
                    (\( label, value ) ->
                        Html.tr [ Attributes.class "print-row" ]
                            [ Html.th [ Attributes.colspan width, align False, Attributes.style "border-top" "1px solid #000", Attributes.style "padding" "2px 4px" ] [ Html.text label ]
                            , Html.td [ align True, Attributes.style "border-top" "1px solid #000", Attributes.style "padding" "2px 4px", Attributes.style "font-weight" "600" ] [ Html.text value ]
                            ]
                    )
                    config.foot
                )
            ]
        ]


signature : List String -> Html msg
signature labels =
    Html.div [ Attributes.class "print-row", Attributes.style "display" "flex", Attributes.style "gap" "20mm", Attributes.style "margin-top" "20mm" ]
        (List.map
            (\label -> Html.div [ Attributes.style "flex" "1", Attributes.style "border-top" "1px solid #000", Attributes.style "padding-top" "2mm" ] [ Html.text label ])
            labels
        )
