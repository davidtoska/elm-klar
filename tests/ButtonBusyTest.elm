module ButtonBusyTest exposing (suite)

import Expect
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Icon as Icon
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Button busy width"
        [ test "the label stays in the DOM while busy, and the button is still aria-busy" <|
            \_ ->
                Button.view [ Button.loading True ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-busy" "true") ]
                        , Query.find [ Selector.class "klar-button__label" ] >> Query.has [ Selector.text "Save" ]
                        ]
        , test "without an icon the spinner is laid over the label" <|
            \_ ->
                Button.view [ Button.loading True ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-button--spin-over" ]
                        , Query.find [ Selector.class "klar-button__spinner" ] >> Query.has [ Selector.class "klar-spinner" ]
                        ]
        , test "with an icon the spinner replaces the icon as before" <|
            \_ ->
                Button.view [ Button.loading True, Button.icon Icon.plus ] "Save"
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-button--loading" ]
                        , Query.findAll [ Selector.class "klar-button__spinner" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-spinner" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a button that is not busy has no overlay" <|
            \_ ->
                Button.view [] "Save"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-button__spinner" ]
                    |> Query.count (Expect.equal 0)
        ]
