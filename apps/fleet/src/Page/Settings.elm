module Page.Settings exposing (Config, view)

{-| Language, mode and density, kept by Main through `PUT /api/preferences` and the port.
-}

import Context exposing (t)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.Theme as Theme


type alias Config msg =
    { settings : Settings.Settings
    , setLocale : Locale.Locale -> msg
    , setMode : Theme.Mode -> msg
    , setDensity : Theme.Density -> msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.settings

        locale =
            Settings.locale settings

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings settings ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t settings SettingsTitle) ]
        , Card.view [ Card.title (t settings Language), Card.subtitle (t settings LanguageHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) (config.setLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) (config.setLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (t settings ThemeMode), Card.subtitle (t settings ThemeModeHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t settings Light) (Settings.mode settings == Theme.Light) (config.setMode Theme.Light)
                , choice (t settings Dark) (Settings.mode settings == Theme.Dark) (config.setMode Theme.Dark)
                , choice "System" (Settings.mode settings == Theme.System) (config.setMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (t settings Density), Card.subtitle (t settings DensityHint), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (t settings Compact) (Settings.density settings == Theme.Compact) (config.setDensity Theme.Compact)
                , choice (t settings Normal) (Settings.density settings == Theme.Normal) (config.setDensity Theme.Normal)
                , choice (t settings Comfortable) (Settings.density settings == Theme.Comfortable) (config.setDensity Theme.Comfortable)
                ]
            ]
        ]
