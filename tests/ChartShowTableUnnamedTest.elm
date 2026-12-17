module ChartShowTableUnnamedTest exposing (suite)

{-| A visible data table of a chart with no title and no label has no name to give:
it is not a keyboard stop (no tabindex), not a region, and has no empty caption.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Chart.showTable without a name"
        [ test "no tabindex, no region role, no caption" <|
            \_ ->
                Chart.bar [ Chart.showTable ] [ Chart.series "Orders" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.class "klar-chart__table" ]
                            >> Expect.all
                                [ Query.hasNot [ Selector.attribute (Attr.tabindex 0) ]
                                , Query.hasNot [ Selector.attribute (Attr.attribute "role" "region") ]
                                ]
                        , Query.findAll [ Selector.tag "caption" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.tag "table" ] >> Query.count (Expect.equal 1)
                        ]
        ]
