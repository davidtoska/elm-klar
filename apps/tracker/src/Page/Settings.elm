module Page.Settings exposing (Msg(..), apply, frame, view)

{-| Settings: the tabs (an address each) and Appearance, which is language, mode and density. Main stores
the result on the server and through the `savePreferences` port. Profile, notifications and shortcuts
are `Page.Account`, drawn in the same frame.
-}

import Context exposing (Context)
import Copy
import Copy.Live as Text
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Route exposing (SettingsTab(..))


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


{-| The page header and the tabs of Settings around the content of one tab.
-}
frame : Settings -> SettingsTab -> Html msg -> Html msg
frame settings tab content =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.settings l), PageHeader.subtitle (Copy.settingsHint l) ]
        , Tabs.links
            [ Tabs.ariaLabel (Text.tabsLabel l)
            , Tabs.tabs
                [ Tabs.tab SettingsAppearance (Text.tabAppearance l)
                , Tabs.tab SettingsProfile (Text.tabProfile l)
                , Tabs.tab SettingsNotifications (Text.tabNotifications l)
                , Tabs.tab SettingsShortcuts (Text.tabShortcuts l)
                ]
            , Tabs.settings settings
            ]
            { current = tab, href = \t -> Link.internal (Route.href (Route.SettingsRoute t)) }
        , content
        ]


view : Context -> Html Msg
view ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    frame ctx.settings
        SettingsAppearance
        (Card.view []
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
                        , SegmentedControl.option Theme.Normal (Copy.normalDensity l)
                        , SegmentedControl.option Theme.Compact (Copy.compact l)
                        ]
                    , SegmentedControl.selected (Settings.density ctx.settings)
                    , SegmentedControl.onChange SetDensity
                    ]
                ]
            ]
        )
