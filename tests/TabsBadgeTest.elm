module TabsBadgeTest exposing (suite)

{-| `Tabs.withBadge`: a badge after the label, inside the tab button, so its text
is part of the tab's accessible name.
-}

import Expect
import Html
import Klar.Badge as Badge
import Klar.Tabs as Tabs
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TabsMsg (Tabs.Msg Int)


strip : List (Tabs.Tab Int Msg) -> Query.Single Msg
strip tabs =
    Tabs.view TabsMsg [ Tabs.tabs tabs ] (Tabs.init "t" 0)
        |> Query.fromHtml


suite : Test
suite =
    describe "Klar.Tabs withBadge"
        [ test "the badge is drawn inside the tab button" <|
            \_ ->
                strip
                    [ Tabs.tab 0 "Overview"
                    , Tabs.tab 1 "Delivery" |> Tabs.withBadge (Badge.view [ Badge.tone Danger ] "2 errors")
                    ]
                    |> Query.find [ Selector.id "t-tab-1" ]
                    |> Query.find [ Selector.class "klar-tabs__badge" ]
                    |> Query.has [ Selector.text "2 errors" ]
        , test "the badge comes after the label and the count" <|
            \_ ->
                strip
                    [ Tabs.tab 0 "Delivery"
                        |> Tabs.withCount 3
                        |> Tabs.withBadge (Html.text "New")
                    ]
                    |> Query.find [ Selector.id "t-tab-0" ]
                    |> Query.children []
                    |> Query.index -2
                    |> Query.has [ Selector.class "klar-tabs__badge", Selector.text "New" ]
        , test "a tab without a badge draws none" <|
            \_ ->
                strip [ Tabs.tab 0 "Overview", Tabs.tab 1 "History" |> Tabs.withCount 2 ]
                    |> Query.findAll [ Selector.class "klar-tabs__badge" ]
                    |> Query.count (Expect.equal 0)
        , test "a click on the badge selects the tab" <|
            \_ ->
                strip
                    [ Tabs.tab 0 "Overview"
                    , Tabs.tab 1 "Delivery" |> Tabs.withBadge (Html.text "!")
                    ]
                    |> Query.find [ Selector.id "t-tab-1" ]
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Result.map (\(TabsMsg m) -> Tabs.active (Tuple.first (Tabs.update m (Tabs.init "t" 0))))
                    |> Expect.equal (Ok 1)
        , test "a disabled tab keeps its badge" <|
            \_ ->
                strip
                    [ Tabs.tab 0 "Overview"
                    , Tabs.tab 1 "Billing" |> Tabs.disabledTab |> Tabs.withBadge (Html.text "Locked")
                    ]
                    |> Query.find [ Selector.id "t-tab-1" ]
                    |> Query.has [ Selector.text "Locked" ]
        ]
