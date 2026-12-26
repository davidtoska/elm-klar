module Page.PrintKit exposing (page, table)

{-| What the print pages share (COMMON 1.19): the button above the document, and a table that is wider
than a phone scrolls in its own frame. On paper the frame is gone.
-}

import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Settings exposing (Settings)


page : { settings : Settings, label : String, onPrint : msg } -> List (Html msg) -> Html msg
page config document =
    Html.div [ Attributes.class "print-page" ]
        [ Html.div [ Attributes.class "print-hide" ]
            [ Layout.row [ Layout.gap 3, Layout.padding 4 ]
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.receipt
                    , Button.id "print-now"
                    , Button.onClick config.onPrint
                    , Button.settings config.settings
                    ]
                    config.label
                ]
            ]
        , Html.main_ [ Attributes.class "print-doc" ] document
        ]


{-| The rows of a printed table; `name` is what a screen reader calls the frame.
-}
table : String -> List (Html msg) -> Html msg
table name parts =
    Layout.stack [ Layout.scroll, Layout.ariaLabel name ] [ Html.table [ Attributes.class "print-lines" ] parts ]
