module TabsCountTest exposing (suite)

{-| `Tabs.withCount`: the count is separated from the label in the tab's
accessible name by a visually hidden ", ".
-}

import Expect
import Klar.Tabs as Tabs
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TabsMsg (Tabs.Msg Int)


tabButton : Query.Single Msg
tabButton =
    Tabs.view TabsMsg
        [ Tabs.tabs [ Tabs.tab 0 "Waiting list" |> Tabs.withCount 3 ] ]
        (Tabs.init "t" 0)
        |> Query.fromHtml
        |> Query.find [ Selector.id "t-tab-0" ]


suite : Test
suite =
    describe "Klar.Tabs withCount"
        [ test "a visually hidden separator sits between the label and the count" <|
            \_ ->
                tabButton
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text ", " ]
        , test "the accessible text reads label, separator, count" <|
            \_ ->
                tabButton
                    |> Query.children [ Selector.tag "span" ]
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ Selector.class "klar-tabs__label", Selector.text "Waiting list" ]
                        , Query.index 1
                            >> Query.children [ Selector.tag "span" ]
                            >> Expect.all
                                [ Query.index 0 >> Query.has [ Selector.class "klar-sr-only", Selector.text ", " ]
                                , Query.index 1 >> Query.has [ Selector.class "klar-tabs__count", Selector.text "3" ]
                                ]
                        ]
        ]
