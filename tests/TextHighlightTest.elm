module TextHighlightTest exposing (suite)

{-| Marking search matches inside typography: `Search.highlight` put into
`Text.paragraphWith` (or an element of the application's own), the one way the
`Klar.Text` docs show.
-}

import Expect
import Html
import Klar.Search as Search
import Klar.Text as Text
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Search matches in Klar.Text"
        [ test "a paragraph keeps its element and marks the match, whatever the case" <|
            \_ ->
                Text.paragraphWith (Search.highlight "ORD" "Orders shipped today")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "p" ]
                        , Query.findAll [ Selector.tag "mark" ] >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.tag "mark" ] >> Query.has [ Selector.text "Ord" ]
                        , Query.has [ Selector.text "ers shipped today" ]
                        ]
        , test "an accent in the text is matched by the plain letter and kept in the mark" <|
            \_ ->
                marks "cafe" "Café Oslo"
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "Café" ]
                        ]
        , test "ø in the query matches o in the text" <|
            \_ ->
                marks "Ørsted" "orsted and sons"
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "orsted" ]
                        ]
        , test "ø in the text is matched by o in the query" <|
            \_ ->
                marks "tromso" "Warehouse Tromsø"
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "Tromsø" ]
                        ]
        , test "every word of the query is marked" <|
            \_ ->
                marks "ada london" "Ada Lovelace, London"
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 0 >> Query.has [ Selector.text "Ada" ]
                        , Query.index 1 >> Query.has [ Selector.text "London" ]
                        ]
        , test "words that overlap give one mark over both" <|
            \_ ->
                marks "berg erg" "Bergen"
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "Berg" ]
                        ]
        , test "an empty or blank query gives the plain text" <|
            \_ ->
                Expect.all
                    [ \q -> marks q "Bergen" |> Query.count (Expect.equal 0)
                    , \q ->
                        Html.span [] (Search.highlight q "Bergen")
                            |> Query.fromHtml
                            |> Query.has [ Selector.text "Bergen" ]
                    ]
                    "   "
        , test "a query that is not in the text marks nothing and keeps the text" <|
            \_ ->
                Html.span [] (Search.highlight "xyz" "Order 1042")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "mark" ] >> Query.count (Expect.equal 0)
                        , Query.has [ Selector.text "Order 1042" ]
                        ]
        , test "the mark carries Klar's highlight class, which has forced-colors rules" <|
            \_ ->
                marks "ord" "Orders"
                    |> Query.first
                    |> Query.has [ Selector.class "klar-highlight" ]
        ]


marks : String -> String -> Query.Multiple msg
marks query text =
    Html.span [] (Search.highlight query text)
        |> Query.fromHtml
        |> Query.findAll [ Selector.tag "mark" ]
