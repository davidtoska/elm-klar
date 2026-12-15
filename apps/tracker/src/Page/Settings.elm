module Page.Settings exposing (Msg(..), apply, view)

{-| Appearance: language, mode and density. Main stores the result on the server and through
the `savePreferences` port.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type Msg
    = SetLocale Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density


apply : Msg -> Settings -> Settings
apply msg settings =
    case msg of
        SetLocale locale ->
            Settings.withLocale locale settings

        SetMode mode ->
            Settings.withMode mode settings

        SetDensity density ->
            Settings.withDensity density settings


view : Context -> Html Msg
view ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings l), PageHeader.subtitle (Copy.settingsHint l) ]
        , Card.view []
            [ Layout.stack [ Layout.gap 6 ]
                [ SegmentedControl.view
                    [ SegmentedControl.settings ctx.settings
                    , SegmentedControl.id "setting-language"
                    , SegmentedControl.label (Copy.language l)
                    , SegmentedControl.options [ SegmentedControl.option Locale.en "English", SegmentedControl.option Locale.nb "Norsk" ]
                    , SegmentedControl.selected l
                    , SegmentedControl.onChange SetLocale
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings ctx.settings
                    , SegmentedControl.id "setting-theme"
                    , SegmentedControl.label (Copy.theme l)
                    , SegmentedControl.options
                        [ SegmentedControl.option Theme.Light (Copy.light l)
                        , SegmentedControl.option Theme.Dark (Copy.dark l)
                        , SegmentedControl.option Theme.System (Copy.system l)
                        ]
                    , SegmentedControl.selected (Settings.mode ctx.settings)
                    , SegmentedControl.onChange SetMode
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings ctx.settings
                    , SegmentedControl.id "setting-density"
                    , SegmentedControl.label (Copy.density l)
                    , SegmentedControl.options
                        [ SegmentedControl.option Theme.Comfortable (Copy.comfortable l)
                        , SegmentedControl.option Theme.Compact (Copy.compact l)
                        ]
                    , SegmentedControl.selected (Settings.density ctx.settings)
                    , SegmentedControl.onChange SetDensity
                    ]
                ]
            ]
        ]
