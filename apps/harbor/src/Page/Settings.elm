module Page.Settings exposing (Config, view)

{-| Language, mode and density, kept by Main through `PUT P/preferences` and the port, and the
profile of the signed-in person.
-}

import Context exposing (Context)
import Copy
import Copy.Admin
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


type alias Config msg =
    { setLocale : Locale.Locale -> msg
    , setMode : Theme.Mode -> msg
    , setDensity : Theme.Density -> msg
    }


view : Context -> Config msg -> Html msg
view ctx config =
    let
        settings =
            ctx.settings

        locale =
            ctx.locale

        user =
            ctx.user

        choice label pressed id msg =
            Button.view [ Button.secondary, Button.pressed pressed, Button.onClick msg, Button.settings settings, Button.id id ] label
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings locale) ]
        , Card.view [ Card.title (Shell.languageTitle locale), Card.subtitle (Shell.languageHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice "English" (locale == Locale.en) "language-en" (config.setLocale Locale.en)
                , choice "Norsk" (locale == Locale.nb) "language-nb" (config.setLocale Locale.nb)
                ]
            ]
        , Card.view [ Card.title (Shell.modeTitle locale), Card.subtitle (Shell.modeHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (Shell.light locale) (Settings.mode settings == Theme.Light) "mode-light" (config.setMode Theme.Light)
                , choice (Shell.dark locale) (Settings.mode settings == Theme.Dark) "mode-dark" (config.setMode Theme.Dark)
                , choice (Shell.system locale) (Settings.mode settings == Theme.System) "mode-system" (config.setMode Theme.System)
                ]
            ]
        , Card.view [ Card.title (Shell.densityTitle locale), Card.subtitle (Shell.densityHint locale), Card.headingLevel 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ choice (Copy.compact locale) (Settings.density settings == Theme.Compact) "density-compact" (config.setDensity Theme.Compact)
                , choice (Shell.normal locale) (Settings.density settings == Theme.Normal) "density-normal" (config.setDensity Theme.Normal)
                , choice (Copy.comfortable locale) (Settings.density settings == Theme.Comfortable) "density-comfortable" (config.setDensity Theme.Comfortable)
                ]
            ]
        , Card.view [ Card.title (Shell.profile locale), Card.subtitle (Shell.profileHint locale), Card.headingLevel 2 ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                [ DescriptionList.text (Copy.email locale) user.email
                , DescriptionList.text (Copy.Admin.name locale) user.actor.name
                , DescriptionList.text (Copy.Admin.role locale) (Copy.Admin.roleName locale user.actor.role)
                , DescriptionList.text (Copy.organization locale) user.actor.org
                ]
            , Text.caption (Shell.themeLine locale)
            ]
        ]
