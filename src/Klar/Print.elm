module Klar.Print exposing
    ( page, Orientation(..), Attribute, orientation, back, onPrint, actions, settings
    , hide, only, breakBefore, breakAfter, keepTogether
    , table, row, caption
    )

{-| Print layout primitives: a printable document page with a screen-only toolbar,
named portrait and landscape `@page` orientations, visibility helpers, page-break
markers, and printable tables.

Use when: an application renders invoices, reports, transcripts, or rosters meant to be
printed or saved as PDF via `window.print()`.
Do not use when: displaying interactive data tables on screen (use `Klar.Table`).
Quick path: `page`, `onPrint`, `orientation`, `hide`, `keepTogether`, `table`, `row`

    import Klar.Print as Print

    Print.page
        [ Print.onPrint PrintClicked
        , Print.orientation Print.Portrait
        , Print.settings model.settings
        ]
        [ Print.table "Invoice lines"
            [ Print.caption "Lines"
            , Html.tbody [] [ Print.row [ Html.td [] [ Html.text "Widget" ] ] ]
            ]
        ]


# Page

@docs page, Orientation, Attribute, orientation, back, onPrint, actions, settings


# Visibility and page breaks

@docs hide, only, breakBefore, breakAfter, keepTogether


# Tables

@docs table, row, caption

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)


{-| The page orientation used when printing (`@page klar-print-portrait` or
`@page klar-print-landscape`).
-}
type Orientation
    = Portrait
    | Landscape


{-| A setting for `page`. Later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { orientation : Orientation
    , back : Maybe ( Link.Target, String )
    , onPrint : Maybe msg
    , actions : List (Html msg)
    , settings : Settings
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute fn) cfg -> fn cfg)
        { orientation = Portrait
        , back = Nothing
        , onPrint = Nothing
        , actions = []
        , settings = Settings.default
        }
        attributes


{-| Sets the printed page orientation. Defaults to `Portrait`.
-}
orientation : Orientation -> Attribute msg
orientation value =
    Attribute (\cfg -> { cfg | orientation = value })


{-| Adds a back link on the left side of the screen-only print bar.
-}
back : Link.Target -> String -> Attribute msg
back target label =
    Attribute (\cfg -> { cfg | back = Just ( target, label ) })


{-| Adds a primary Print button in the screen-only bar that sends this message (for
example, to trigger your `window.print()` port).
-}
onPrint : msg -> Attribute msg
onPrint msg =
    Attribute (\cfg -> { cfg | onPrint = Just msg })


{-| Adds extra screen-only actions next to the Print button.
-}
actions : List (Html msg) -> Attribute msg
actions items =
    Attribute (\cfg -> { cfg | actions = items })


{-| Supplies the application `Settings` for localized built-in button labels.
-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\cfg -> { cfg | settings = value })


{-| Renders a printable page with a screen-only toolbar (`klar-print__bar`) and the
document content (`klar-print__doc`).
-}
page : List (Attribute msg) -> List (Html msg) -> Html msg
page attributes body =
    let
        cfg =
            configure attributes

        lang =
            Settings.locale cfg.settings

        orientationClass =
            case cfg.orientation of
                Portrait ->
                    "klar-print--portrait"

                Landscape ->
                    "klar-print--landscape"

        printLabel =
            Locale.pick lang { nb = "Skriv ut", en = "Print" }

        hasBar =
            cfg.back /= Nothing || cfg.onPrint /= Nothing || not (List.isEmpty cfg.actions)
    in
    Html.div [ Internal.cls [ "klar-print", orientationClass ] ]
        [ Internal.viewIf hasBar
            (Html.div [ Internal.cls [ "klar-print__bar" ] ]
                [ case cfg.back of
                    Just ( target, label ) ->
                        Link.view [ Link.standalone, Link.settings cfg.settings, Link.icon Icon.arrowLeft ] target label

                    Nothing ->
                        Html.text ""
                , Html.div [ Internal.cls [ "klar-print__actions" ] ]
                    (cfg.actions
                        ++ (case cfg.onPrint of
                                Just msg ->
                                    [ Button.view
                                        [ Button.primary
                                        , Button.icon Icon.fileText
                                        , Button.id "print-now"
                                        , Button.onClick msg
                                        , Button.settings cfg.settings
                                        ]
                                        printLabel
                                    ]

                                Nothing ->
                                    []
                           )
                    )
                ]
            )
        , Html.main_ [ Internal.cls [ "klar-print__doc" ] ] body
        ]


{-| Hides content on paper while keeping it visible on screen.
-}
hide : List (Html msg) -> Html msg
hide children =
    Html.div [ Internal.cls [ "klar-print__hide" ] ] children


{-| Shows content only when printing, hiding it on screen.
-}
only : List (Html msg) -> Html msg
only children =
    Html.div [ Internal.cls [ "klar-print__only" ] ] children


{-| Starts a new printed page before its children.
-}
breakBefore : List (Html msg) -> Html msg
breakBefore children =
    Html.div [ Internal.cls [ "klar-print__break-before" ] ] children


{-| Starts a new printed page after its children.
-}
breakAfter : List (Html msg) -> Html msg
breakAfter children =
    Html.div [ Internal.cls [ "klar-print__break-after" ] ] children


{-| Keeps its children together on a single printed page when possible.
-}
keepTogether : List (Html msg) -> Html msg
keepTogether children =
    Html.div [ Internal.cls [ "klar-print__keep" ] ] children


{-| A print-friendly table labelled for screen readers.
-}
table : String -> List (Html msg) -> Html msg
table label parts =
    Html.table [ Internal.cls [ "klar-print__table" ], Attr.attribute "aria-label" label ] parts


{-| A table row that avoids splitting across printed pages.
-}
row : List (Html msg) -> Html msg
row cells =
    Html.tr [ Internal.cls [ "klar-print__row" ] ] cells


{-| A styled caption for a printable `table`.
-}
caption : String -> Html msg
caption text =
    Html.caption [ Internal.cls [ "klar-print__caption" ] ] [ Html.text text ]
