module Page.Settings exposing (Msg(..), update, view)

{-| Settings: language, light or dark, density. Main applies the change and keeps it on the server
and in `localStorage` (COMMON 1.14); this page only asks.
-}

import Copy.Preferences as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type Msg
    = SetLocale Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density


update : Msg -> Settings -> Settings
update msg settings =
    case msg of
        SetLocale locale ->
            Settings.withLocale locale settings

        SetMode mode ->
            Settings.withMode mode settings

        SetDensity density ->
            Settings.withDensity density settings


view : Settings -> { header : Html Msg, body : Html Msg }
view settings =
    let
        pick en nb =
            Locale.pick (Settings.locale settings) { en = en, nb = nb }

        locale =
            Settings.locale settings

        choice label pressed msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings settings ] label
    in
    { header = PageHeader.view [ PageHeader.title (pick "Settings" "Innstillinger"), PageHeader.subtitle (pick "Kept with your account." "Lagres på kontoen din.") ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Card.view [ Card.title (Words.language locale), Card.headingLevel 2 ]
                [ Layout.row [ Layout.gap 2 ]
                    [ choice (Words.english locale) (locale == Locale.en) (SetLocale Locale.en)
                    , choice (Words.norwegian locale) (locale == Locale.nb) (SetLocale Locale.nb)
                    ]
                ]
            , Card.view [ Card.title (Words.mode locale), Card.headingLevel 2 ]
                [ Layout.row [ Layout.gap 2 ]
                    [ choice (Words.light locale) (Settings.mode settings == Theme.Light) (SetMode Theme.Light)
                    , choice (Words.dark locale) (Settings.mode settings == Theme.Dark) (SetMode Theme.Dark)
                    , choice (Words.system locale) (Settings.mode settings == Theme.System) (SetMode Theme.System)
                    ]
                ]
            , Card.view [ Card.title (Words.density locale), Card.headingLevel 2 ]
                [ Layout.row [ Layout.gap 2 ]
                    [ choice (Words.compact locale) (Settings.density settings == Theme.Compact) (SetDensity Theme.Compact)
                    , choice (Words.normal locale) (Settings.density settings == Theme.Normal) (SetDensity Theme.Normal)
                    , choice (Words.comfortable locale) (Settings.density settings == Theme.Comfortable) (SetDensity Theme.Comfortable)
                    ]
                ]
            ]
    }
