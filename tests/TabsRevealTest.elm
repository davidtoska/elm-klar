module TabsRevealTest exposing (suite)

{-| `Tabs.reveal` measures a box laid over the active tab inside the strip's
scroller: both must have the ids it asks for, and only the active tab has the box.
-}

import Expect
import Html.Attributes
import Klar.Tabs as Tabs
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TabsMsg (Tabs.Msg Int)


strip : Int -> Query.Single Msg
strip activeKey =
    Tabs.view TabsMsg
        [ Tabs.tabs [ Tabs.tab 0 "Overview", Tabs.tab 1 "History", Tabs.tab 2 "Files" ] ]
        (Tabs.init "t" 0 |> Tabs.setActive activeKey)
        |> Query.fromHtml


suite : Test
suite =
    describe "Klar.Tabs reveal"
        [ test "the scroller has an id" <|
            \_ ->
                strip 0
                    |> Query.has [ Selector.id "t-scroller", Selector.class "klar-tabs__scroller" ]
        , test "the mark is inside the active tab, after setActive" <|
            \_ ->
                strip 2
                    |> Query.find [ Selector.id "t-tab-2" ]
                    |> Query.has [ Selector.id "t-active" ]
        , test "only one tab has the mark, hidden from screen readers" <|
            \_ ->
                strip 1
                    |> Query.findAll [ Selector.class "klar-tabs__mark" ]
                    |> Query.each (Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ])
        , test "the mark counts once" <|
            \_ ->
                strip 1
                    |> Query.findAll [ Selector.class "klar-tabs__mark" ]
                    |> Query.count (Expect.equal 1)
        ]
