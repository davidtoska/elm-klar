module LinkNewTabTest exposing (suite)

{-| `Link.newTab` on a page of the application: the screen-reader text and the icon
are added, and `onClick` is dropped so the browser can open the tab.
-}

import Expect
import Html
import Klar.Link as Link
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Opened


view : List (Link.Attribute Msg) -> Html.Html Msg
view attributes =
    Link.view attributes (Link.internal "/print/4") "Print"


suite : Test
suite =
    describe "Link.newTab"
        [ test "adds the screen-reader text and the arrow icon" <|
            \_ ->
                view [ Link.newTab ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "(opens in a new tab)" ]
                        , Query.has [ Selector.class "klar-link__external" ]
                        ]
        , test "without it there is neither" <|
            \_ ->
                view []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "(opens in a new tab)" ]
                        , Query.hasNot [ Selector.class "klar-link__external" ]
                        ]
        , test "drops onClick" <|
            \_ ->
                view [ Link.newTab, Link.onClick Opened ]
                    |> Query.fromHtml
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Expect.err
        ]
