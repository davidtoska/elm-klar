module ListItemHighlightTest exposing (suite)

{-| `ListItem.highlight` marks the search text in the title with the same marks as
`Search.highlight`, and leaves the tooltip and the accessible name of the row as they were.
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Search as Search
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Opened


title : String -> List (ListItem.Attribute Msg) -> Query.Single Msg
title text attributes =
    ListItem.list [] [ ListItem.view attributes text ]
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-list-item__title" ]


marks : Query.Single Msg -> Query.Multiple Msg
marks =
    Query.findAll [ Selector.tag "mark", Selector.class "klar-highlight" ]


suite : Test
suite =
    describe "ListItem.highlight"
        [ test "the match in the title is a mark of the same element and class as Search.highlight" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        title "Ada Lovelace" [ ListItem.highlight "ada" ]
                            |> marks
                            |> Expect.all
                                [ Query.count (Expect.equal 1)
                                , Query.first >> Query.has [ Selector.text "Ada" ]
                                ]
                    , \_ ->
                        Html.span [] (Search.highlight "ada" "Ada Lovelace")
                            |> Query.fromHtml
                            |> marks
                            |> Expect.all
                                [ Query.count (Expect.equal 1)
                                , Query.first >> Query.has [ Selector.text "Ada" ]
                                ]
                    ]
                    ()
        , test "case and diacritics are ignored, as in Search" <|
            \_ ->
                title "Ørsted Energi" [ ListItem.highlight "ORSTED" ]
                    |> marks
                    |> Query.first
                    |> Query.has [ Selector.text "Ørsted" ]
        , test "every word of the query is marked" <|
            \_ ->
                title "Ada Lovelace" [ ListItem.highlight "love ada" ]
                    |> marks
                    |> Query.count (Expect.equal 2)
        , test "the tooltip is the whole title, and a link row gets no aria-label: its name is its text" <|
            \_ ->
                ListItem.list [] [ ListItem.view [ ListItem.href (Link.internal "#/customers/1"), ListItem.highlight "love" ] "Ada Lovelace" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.class "klar-list-item__title" ]
                            >> Query.has [ Selector.attribute (Attr.title "Ada Lovelace") ]
                        , Query.find [ Selector.tag "a" ]
                            >> Query.hasNot [ Selector.attribute (Attr.attribute "aria-label" "Ada Lovelace") ]
                        , Query.find [ Selector.class "klar-list-item__title" ]
                            >> Query.has [ Selector.text "Ada ", Selector.text "lace" ]
                        ]
        , test "the secondary line is not marked" <|
            \_ ->
                ListItem.list [] [ ListItem.view [ ListItem.secondary "Ada's office", ListItem.highlight "ada" ] "Ada Lovelace" ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-list-item__secondary" ]
                    |> Query.hasNot [ Selector.tag "mark" ]
        , test "no highlight, or an empty one, marks nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> title "Ada Lovelace" [] |> marks |> Query.count (Expect.equal 0)
                    , \_ -> title "Ada Lovelace" [ ListItem.highlight "  " ] |> marks |> Query.count (Expect.equal 0)
                    , \_ -> title "Ada Lovelace" [ ListItem.highlight "zzz" ] |> marks |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "a row with onClick is still one button" <|
            \_ ->
                ListItem.list [] [ ListItem.view [ ListItem.onClick Opened, ListItem.highlight "ada" ] "Ada Lovelace" ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.tag "button" ]
        ]
