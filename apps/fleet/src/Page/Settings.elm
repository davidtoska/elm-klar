module Page.Settings exposing (Config, view)

{-| Language, mode and density, kept by Main through `PUT /api/preferences` and the port.
-}

import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.Theme as Theme


type alias Config msg =
    { context : Context
    , setLocale : Locale.Locale -> msg
    , setMode : Theme.Mode -> msg
    , setDensity : Theme.Density -> msg
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings settings ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settingsTitle locale) ]
        , Card.view [ Card.title (Copy.language locale), Card.subtitle (Copy.languageHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) (config.setLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) (config.setLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (Copy.themeMode locale), Card.subtitle (Copy.themeModeHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (Copy.light locale) (Settings.mode settings == Theme.Light) (config.setMode Theme.Light)
                , choice (Copy.dark locale) (Settings.mode settings == Theme.Dark) (config.setMode Theme.Dark)
                , choice "System" (Settings.mode settings == Theme.System) (config.setMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (Copy.density locale), Card.subtitle (Copy.densityHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (Copy.compact locale) (Settings.density settings == Theme.Compact) (config.setDensity Theme.Compact)
                , choice (Copy.normal locale) (Settings.density settings == Theme.Normal) (config.setDensity Theme.Normal)
                , choice (Copy.comfortable locale) (Settings.density settings == Theme.Comfortable) (config.setDensity Theme.Comfortable)
                ]
            ]
        ]
