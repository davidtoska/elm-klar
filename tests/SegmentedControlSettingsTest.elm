module SegmentedControlSettingsTest exposing (suite)

{-| `SegmentedControl.settings`: the language and the density of `Klar.Settings`.
The control has no built-in text, so the language changes nothing in its markup, and
the density is carried by the page (`Settings.scope`, `AppShell.settings`), whose
control tokens the segments follow.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Density(..))
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.SegmentedControl.settings"
        [ languageTests
        , densityTests
        ]


type Period
    = Day
    | Week
    | Month


type Msg
    = PeriodChanged Period


norwegianCompact : Settings
norwegianCompact =
    Settings.default
        |> Settings.withLocale Locale.nb
        |> Settings.withDensity Compact


control : List (SegmentedControl.Attribute Period Msg) -> Html Msg
control extra =
    SegmentedControl.view
        ([ SegmentedControl.label "Period"
         , SegmentedControl.id "report-period"
         , SegmentedControl.options
            [ SegmentedControl.option Day "Day"
            , SegmentedControl.option Week "Week"
            , SegmentedControl.option Month "Month"
            ]
         , SegmentedControl.selected Week
         , SegmentedControl.onChange PeriodChanged
         ]
            ++ extra
        )


languageTests : Test
languageTests =
    describe "the language"
        [ test "the texts are the application's, in any language of the settings" <|
            \_ ->
                control [ SegmentedControl.settings norwegianCompact ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "report-period-label" ] >> Query.has [ Selector.text "Period" ]
                        , Query.findAll [ Selector.class "klar-segmented__label" ] >> Query.count (Expect.equal 3)
                        , Query.find [ Selector.class "klar-segmented__input", Selector.checked True ]
                            >> Query.has [ Selector.id "report-period" ]
                        ]
        , test "a required control adds no built-in word: the radio group has aria-required" <|
            \_ ->
                control [ SegmentedControl.required, SegmentedControl.settings norwegianCompact ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ]
                            >> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
                        , Query.hasNot [ Selector.text "må fylles ut" ]
                        , Query.hasNot [ Selector.text "required" ]
                        ]
        , test "the last settings win, and settings change none of the other attributes" <|
            \_ ->
                control
                    [ SegmentedControl.settings Settings.default
                    , SegmentedControl.settings norwegianCompact
                    , SegmentedControl.size Klar.Theme.Small
                    , SegmentedControl.fullWidth
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ]
                    |> Query.has
                        [ Selector.classes [ "klar-segmented", "klar-segmented--sm", "klar-segmented--full" ]
                        , Selector.attribute (Attr.attribute "aria-labelledby" "report-period-label")
                        ]
        ]


densityTests : Test
densityTests =
    describe "the density"
        [ test "the control leaves no density mark and no lang of its own: the page carries both" <|
            \_ ->
                control [ SegmentedControl.settings norwegianCompact ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.attribute (Attr.attribute "data-klar-density" "compact") ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "lang" "nb") ]
                        , Query.findAll [ Selector.attribute (Attr.attribute "data-klar-density" "compact") ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.attribute (Attr.attribute "lang" "nb") ] >> Query.count (Expect.equal 0)
                        ]
        , test "inside Settings.scope the control sits under the density mark of the settings" <|
            \_ ->
                Settings.scope norwegianCompact [ control [ SegmentedControl.settings norwegianCompact ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "data-klar-density" "compact"), Selector.attribute (Attr.attribute "lang" "nb") ]
                        , Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ] >> Query.has [ Selector.class "klar-segmented" ]
                        ]
        , test "the height of the segments comes from the control tokens that the density changes" <|
            \_ ->
                Expect.all
                    [ \rules -> Expect.equal True (String.contains ".klar-segmented{--_h: calc(var(--klar-control) - 6px)" rules)
                    , \rules -> Expect.equal True (String.contains ".klar-segmented--sm{--_h: calc(var(--klar-control-sm) - 6px)}" rules)
                    , \rules -> Expect.equal True (String.contains ".klar-segmented--lg{--_h: calc(var(--klar-control-lg) - 6px)}" rules)
                    , \rules -> Expect.equal True (String.contains "[data-klar-density=\"compact\"]{" rules)
                    , \rules -> Expect.equal True (String.contains "--klar-control: 28px" rules)
                    , \rules -> Expect.equal True (String.contains "--klar-control: 40px" rules)
                    ]
                    Css.rules
        ]
