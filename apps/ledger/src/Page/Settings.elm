module Page.Settings exposing (Msg, update, view)

{-| The settings page: language and mode (stored by Main through the `saveSettings` port), and
who is signed in. `update` changes the settings; Main saves them.
-}

import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme


type Msg
    = LanguageChosen String
    | ModeChosen Theme.Mode


update : Msg -> Settings -> Settings
update msg settings =
    case msg of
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
                [ SegmentedControl.label (Shell.language locale)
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
                [ SegmentedControl.label (Shell.appearance locale)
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
        , Card.view [ Card.title (Shell.aboutYou locale), Card.headingLevel 2 ]
            [ Layout.stack [ Layout.gap 1 ]
                [ Text.paragraph (Shell.signedInAs locale ++ ": " ++ context.user.name ++ " (" ++ context.user.email ++ ")")
                , Text.paragraph (Shell.role locale ++ ": " ++ Copy.roleName locale context.user.role)
                , Text.paragraph (Shell.permissions locale ++ ": " ++ String.join ", " context.permissions)
                ]
            ]
        ]
