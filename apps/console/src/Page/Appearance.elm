module Page.Appearance exposing (Msg, update, view)

{-| The five preferences: language, mode, density, theme and time zone. A choice takes effect
at once (Main applies it and saves it to the server and to `localStorage`); the page keeps no
state of its own. In a support view the choices are those of the staff member and the server keeps none
of them, so they cannot be changed: the screen would speak another language than the server.
-}

import Context exposing (Context, Out(..))
import Copy
import Copy.Settings as Texts
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Radio as Radio
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Theme as Theme
import Ui


type Msg
    = Chose String String
    | ZoneSwitched Bool


update : Msg -> List Out
update msg =
    case msg of
        Chose key value ->
            [ SetPreference key value ]

        ZoneSwitched utc ->
            [ SetPreference "zone"
                (if utc then
                    "utc"

                 else
                    "browser"
                )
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


view : Context -> { header : Html Msg, body : Html Msg }
view context =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        segmented key label current values name =
            SegmentedControl.view
                [ SegmentedControl.id ("pref-" ++ key)
                , SegmentedControl.label label
                , SegmentedControl.selected current
                , SegmentedControl.onChange (Chose key)
                , SegmentedControl.disabled context.viewing
                , SegmentedControl.settings settings
                , SegmentedControl.options (List.map (\value -> SegmentedControl.option value (name value)) values)
                ]
    in
    { header = Ui.pageHeader { title = Copy.appearance locale, subtitle = Texts.appearanceIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Card.view []
                [ Layout.stack [ Layout.gap 4 ]
                    [ if context.viewing then
                        Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Texts.appearanceLocked locale)

                      else
                        Html.text ""
                    , segmented "locale" (Texts.language locale) (Locale.toCode locale) (List.map Locale.toCode Locale.all) (Texts.languageName locale)
                    , segmented "mode" (Texts.mode locale) (Theme.modeKey (Settings.mode settings)) (List.map Theme.modeKey Theme.modes) (Texts.modeName locale)
                    , segmented "density" (Texts.density locale) (densityKey (Settings.density settings)) [ "compact", "normal", "comfortable" ] (Texts.densityName locale)
                    , Radio.view
                        [ Radio.id "pref-theme"
                        , Radio.label (Texts.theme locale)
                        , Radio.horizontal
                        , Radio.selected (Just (Theme.key (Settings.theme settings)))
                        , Radio.onChange (Chose "theme")
                        , Radio.disabled context.viewing
                        , Radio.options (List.map (\theme -> Radio.option (Theme.key theme) (Theme.name locale theme)) Theme.all)
                        ]
                    , Switch.view
                        [ Switch.id "pref-zone"
                        , Switch.label (Texts.zoneName locale "utc")
                        , Switch.hint (Texts.zone locale)
                        , Switch.checked (context.zoneKey == "utc")
                        , Switch.onCheck ZoneSwitched
                        , Switch.disabled context.viewing
                        , Switch.settings settings
                        ]
                    ]
                ]
            , Card.view [ Card.title (Texts.previewTitle locale) ]
                [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (Texts.previewText locale) ]
            ]
    }
