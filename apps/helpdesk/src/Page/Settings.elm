module Page.Settings exposing (view)

{-| The settings screen: language and colour mode. The messages are Main's, handed in.
-}

import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Theme as Theme


view :
    Settings
    -> Maybe ( Theme.Tone, String )
    -> { dismiss : msg, setLanguage : String -> msg, setMode : String -> msg, setDensity : String -> msg, setSingleKeys : Bool -> msg, singleKeys : Bool }
    -> Html msg
view settings notice msgs =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.settingsTitle l) ]
        , notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss msgs.dismiss, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Card.view [ Card.title (Copy.language l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-language"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.language l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options [ SegmentedControl.option "en" "English", SegmentedControl.option "nb" "Norsk bokmål" ]
                , SegmentedControl.selected (Locale.toCode l)
                , SegmentedControl.onChange msgs.setLanguage
                ]
            ]
        , Card.view [ Card.title (Copy.theme l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-mode"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.theme l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "system" (Copy.system l)
                    , SegmentedControl.option "light" (Copy.light l)
                    , SegmentedControl.option "dark" (Copy.dark l)
                    ]
                , SegmentedControl.selected (Theme.modeKey (Settings.mode settings))
                , SegmentedControl.onChange msgs.setMode
                ]
            ]
        , Card.view [ Card.title (Copy.density l) ]
            [ SegmentedControl.view
                [ SegmentedControl.id "setting-density"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.density l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "compact" (Copy.compact l)
                    , SegmentedControl.option "normal" (Copy.normalDensity l)
                    , SegmentedControl.option "comfortable" (Copy.comfortable l)
                    ]
                , SegmentedControl.selected (densityKey (Settings.density settings))
                , SegmentedControl.onChange msgs.setDensity
                ]
            ]
        , Card.view [ Card.title (Copy.p l "Hurtigtaster" "Keyboard") ]
            [ Switch.view
                [ Switch.id "setting-single-keys"
                , Switch.label (Copy.p l "Enkelttaster" "Single-key shortcuts")
                , Switch.hint (Copy.p l "Slått av virker bare Ctrl-kombinasjoner og paletten. Rekkefølger som g d er også av." "When off, only Ctrl combinations and the palette work. Sequences such as g d are off too.")
                , Switch.checked msgs.singleKeys
                , Switch.onCheck msgs.setSingleKeys
                , Switch.settings settings
                ]
            ]
        ]


densityKey : Theme.Density -> String
densityKey density =
    case density of
        Theme.Compact ->
            "compact"

        Theme.Normal ->
            "normal"

        Theme.Comfortable ->
            "comfortable"
