module CardTest exposing (suite)

{-| `Klar.Card` draws its id as an attribute, and none at all without one, so a
card never has `id=""` (a duplicate id on a page with two of them).

The bug itself is a patch effect that `Query` cannot see: Elm reusing the element
of a card with an id for one without, and removing the `id` property by writing
"". Only a browser shows it. These tests pin what can be seen here: no id without
one, and an empty `Card.id` is no id (new behaviour).

-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Card as Card
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Card"
        [ test "a card with an id and a title is a region named by its title" <|
            \_ ->
                Card.view [ Card.id "activity", Card.title "Recent activity" ] [ Html.text "content" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "id" "activity"), Selector.attribute (Attr.attribute "aria-labelledby" "activity-title") ]
                        , Query.find [ Selector.class "klar-card__title" ] >> Query.has [ Selector.attribute (Attr.attribute "id" "activity-title") ]
                        ]
        , test "a card without an id has no id and no aria-labelledby" <|
            \_ ->
                Card.view [ Card.title "Recent activity" ] [ Html.text "content" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.attribute (Attr.attribute "id" "") ]
                        , Query.findAll [ Selector.attribute (Attr.attribute "aria-labelledby" "-title") ] >> Query.count (Expect.equal 0)
                        ]
        , test "a card with an id takes focus from a command (Klar.focus), a card without one does not" <|
            \_ ->
                let
                    card attributes =
                        Card.view (Card.title "Recent activity" :: attributes) [ Html.text "content" ] |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> card [ Card.id "activity" ] |> Query.has [ Selector.attribute (Attr.tabindex -1) ]
                    , \_ -> card [] |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                    , \_ -> card [ Card.id "" ] |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                    ]
                    ()
        , test "an empty id is no id" <|
            \_ ->
                Card.view [ Card.id "", Card.title "Recent activity" ] [ Html.text "content" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.attribute (Attr.attribute "id" "") ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "aria-labelledby" "-title") ]
                        , Query.find [ Selector.class "klar-card__title" ] >> Query.hasNot [ Selector.attribute (Attr.attribute "id" "-title") ]
                        ]
        ]
