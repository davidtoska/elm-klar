module Page.Settings exposing (Msg(..), update, view)

{-| The settings page: language, mode and density (stored by Main through the `savePreferences`
port and `PUT /api/preferences`), and who is signed in. `update` changes the settings; Main saves them.
-}

import Context exposing (Context)
import Copy
import Copy.Admin as A
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Route


type Msg
    = LanguageChosen String
    | ModeChosen Theme.Mode
    | DensityChosen Theme.Density


update : Msg -> Settings -> Settings
update msg settings =
    case msg of
        DensityChosen density ->
            Settings.withDensity density settings

        LanguageChosen code ->
            Settings.withLocale (Locale.fromCode code |> Maybe.withDefault Locale.en) settings

        ModeChosen mode ->
            Settings.withMode mode settings


view : Context -> Html Msg
view context =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings locale) ]
        , Card.view [ Card.title (Shell.language locale), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Shell.language locale)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-language"
                , SegmentedControl.options
                    [ SegmentedControl.option "en" (Shell.english locale)
                    , SegmentedControl.option "nb" (Shell.norwegian locale)
                    ]
                , SegmentedControl.selected (Locale.toCode locale)
                , SegmentedControl.onChange LanguageChosen
                ]
            ]
        , Card.view [ Card.title (Shell.appearance locale), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Shell.appearance locale)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option Theme.Light (Shell.modeLight locale)
                    , SegmentedControl.option Theme.Dark (Shell.modeDark locale)
                    , SegmentedControl.option Theme.System (Shell.modeSystem locale)
                    ]
                , SegmentedControl.selected (Settings.mode settings)
                , SegmentedControl.onChange ModeChosen
                ]
            ]
        , Card.view [ Card.title (Shell.density locale), Card.headingLevel 2 ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Shell.density locale)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "settings-density"
                , SegmentedControl.options
                    [ SegmentedControl.option Theme.Compact (Shell.densityCompact locale)
                    , SegmentedControl.option Theme.Normal (Shell.densityNormal locale)
                    , SegmentedControl.option Theme.Comfortable (Shell.densityComfortable locale)
                    ]
                , SegmentedControl.selected (Settings.density settings)
                , SegmentedControl.onChange DensityChosen
                ]
            ]
        , Card.view [ Card.title (Shell.aboutYou locale), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.paragraph (Shell.signedInAs locale ++ ": " ++ context.user.name ++ " (" ++ context.user.email ++ ")")
                , Text.paragraph (Shell.role locale ++ ": " ++ Copy.roleName locale context.user.role)
                , Text.paragraph (Shell.permissions locale ++ ": " ++ String.join ", " context.permissions)
                , Link.view [ Link.settings settings ] (Link.internal (Route.href Route.Profile)) (A.profile locale)
                ]
            ]
        ]
