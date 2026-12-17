module ChartShowTableUnnamedTest exposing (suite)

{-| A visible data table of a chart with no title and no label scrolls sideways, so it
stays a keyboard stop (Safari does not make a scroller focusable on its own): a region
named by the localized "Data table", with no empty caption.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Chart.showTable without a name"
        [ test "a focusable region named Data table, no caption" <|
            \_ ->
                Chart.bar [ Chart.showTable ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.class "klar-chart__table" ]
                            >> Query.has
                                [ Selector.attribute (Attr.tabindex 0)
                                , Selector.attribute (Attr.attribute "role" "region")
                                , Selector.attribute (Attr.attribute "aria-label" "Data table")
                                ]
                        , Query.findAll [ Selector.tag "caption" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.tag "table" ] >> Query.count (Expect.equal 1)
                        ]
        , test "the name is Norwegian with the nb locale" <|
            \_ ->
                Chart.bar
                    [ Chart.showTable, Chart.settings (Settings.default |> Settings.withLocale Locale.nb) ]
                    [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__table" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Datatabell") ]
        , test "a chart with a title names the region by it" <|
            \_ ->
                Chart.bar [ Chart.showTable, Chart.title "Orders per week" ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__table" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Orders per week") ]
        ]
