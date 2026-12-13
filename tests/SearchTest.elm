module SearchTest exposing (suite)

import Expect
import Fuzz exposing (Fuzzer)
import Html
import Klar.Search as Search
import Test exposing (Test, describe, fuzz, fuzz2, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.Search"
        [ scoring
        , normalizing
        , prepared
        , equivalence
        , filtering
        , highlighting
        , looseRanking
        ]


scoring : Test
scoring =
    describe "score"
        [ test "the same text scores 0" <|
            \_ -> Expect.equal (Just 0) (Search.score "ada" "Ada")
        , test "a prefix scores 1" <|
            \_ -> Expect.equal (Just 1) (Search.score "ada" "Ada Lovelace")
        , test "a word inside the text scores 2" <|
            \_ -> Expect.equal (Just 2) (Search.score "lovelace" "Ada Lovelace")
        , test "a word after a hyphen scores 2" <|
            \_ -> Expect.equal (Just 2) (Search.score "lovelace" "Ada-Lovelace")
        , test "a word after a slash scores 2" <|
            \_ -> Expect.equal (Just 2) (Search.score "b" "a/b")
        , test "a part of a word scores 3" <|
            \_ -> Expect.equal (Just 3) (Search.score "ovel" "Ada Lovelace")
        , test "all words must match, and the scores are added" <|
            \_ -> Expect.equal (Just 3) (Search.score "lovelace ada" "Ada Lovelace")
        , test "one missing word is no match" <|
            \_ -> Expect.equal Nothing (Search.score "ada xyz" "Ada Lovelace")
        , test "no match" <|
            \_ -> Expect.equal Nothing (Search.score "xyz" "Ada Lovelace")
        , test "an empty query matches everything" <|
            \_ -> Expect.equal (Just 0) (Search.score "" "anything")
        , test "a query of spaces matches everything" <|
            \_ -> Expect.equal (Just 0) (Search.score "   " "anything")
        , test "diacritics are ignored (ø and o)" <|
            \_ -> Expect.equal (Just 0) (Search.score "orsted" "Ørsted")
        , test "diacritics are ignored in the query too" <|
            \_ -> Expect.equal (Just 0) (Search.score "Ørsted" "orsted")
        , test "case is ignored" <|
            \_ -> Expect.equal (Just 1) (Search.score "BERGEN" "bergen kommune")
        , test "letters in order and close together match loosely" <|
            \_ -> Expect.equal (Just 7) (Search.score "brgn" "Bergen")
        , test "letters far apart do not" <|
            \_ -> Expect.equal Nothing (Search.score "aron" "Navigation and structure")
        , test "two letters are never fuzzy" <|
            \_ -> Expect.equal Nothing (Search.score "bn" "Bergen")
        , test "a close match further on is found when an earlier word has the first letter" <|
            \_ -> Expect.equal (Just 7) (Search.score "brgn" "Bob's Bergen")
        , test "the walk tries the next start when the first window is too wide" <|
            \_ -> Expect.equal (Just 7) (Search.score "lvlc" "Lars Ada Lovelace")
        , test "letters within 3n characters of a short text match" <|
            \_ -> Expect.equal (Just 8) (Search.score "abc" "axxxxxxbc")
        , test "letters one character wider than 3n do not" <|
            \_ -> Expect.equal Nothing (Search.score "abc" "axxxxxxxbc")
        , test "in a text longer than 60 characters letters within 2n + 2 match" <|
            \_ -> Expect.equal (Just 8) (Search.score "abc" ("axxxxxbc " ++ String.repeat 60 "z"))
        , test "and letters wider than 2n + 2 do not" <|
            \_ -> Expect.equal Nothing (Search.score "abc" ("axxxxxxbc " ++ String.repeat 60 "z"))
        , test "a label is now found with its letters spread a little wider" <|
            \_ -> Expect.equal (Just 8) (Search.score "gtco" "Go to customer orders")
        , test "a swapped letter is not forgiven" <|
            \_ -> Expect.equal Nothing (Search.score "lvoelace" "Ada Lovelace")
        , test "matches" <|
            \_ -> Expect.equal [ True, False ] [ Search.matches "ber" "Bergen", Search.matches "ber" "Oslo" ]
        ]


normalizing : Test
normalizing =
    describe "normalize"
        [ test "folds accents and case" <|
            \_ -> Expect.equal "aoaeun" (Search.normalize "ÆØÅéüñ")
        , test "keeps the length, so match positions line up" <|
            \_ -> Expect.equal 13 (String.length (Search.normalize "ÆØÅéüñ ÀÁÂÃÄÅ"))
        , fuzz Fuzz.string "never changes the length of plain text" <|
            \text ->
                let
                    plain =
                        String.filter (\c -> Char.toCode c < 128) text
                in
                Expect.equal (String.length plain) (String.length (Search.normalize plain))
        , fuzz Fuzz.string "is idempotent" <|
            \text -> Expect.equal (Search.normalize text) (Search.normalize (Search.normalize text))
        ]


prepared : Test
prepared =
    let
        texts =
            [ "a", "Bergen", "Ørsted", "Ada Lovelace", "", "x-y/z" ]

        queries =
            [ "a", "ber", "orsted", "lovelace ada", "", "z", "brgn" ]
    in
    describe "prepared texts"
        [ test "prepareMany gives one entry for every text" <|
            \_ -> Expect.equal (List.length texts) (List.length (Search.prepareMany texts))
        , test "prepareMany of nothing is nothing" <|
            \_ -> Expect.equal 0 (List.length (Search.prepareMany []))
        , test "prepared and plain scoring agree on every combination" <|
            \_ ->
                let
                    plain =
                        List.concatMap (\q -> List.map (Search.score q) texts) queries

                    fast =
                        List.concatMap
                            (\q -> List.map (Search.scorePrepared (Search.query q)) (Search.prepareMany texts))
                            queries

                    single =
                        List.concatMap
                            (\q -> List.map (\t -> Search.scorePrepared (Search.query q) (Search.prepare t)) texts)
                            queries
                in
                Expect.equal ( plain, plain ) ( fast, single )
        , test "texts that contain the separator character still work" <|
            \_ ->
                Expect.equal [ Just 0, Just 0 ]
                    (Search.prepareMany [ "a\u{0001}b", "c" ]
                        |> List.map2 (\q p -> Search.scorePrepared (Search.query q) p) [ "a\u{0001}b", "c" ]
                    )
        ]



-- EQUIVALENCE


{-| The scoring written out on plain strings, without the cheap letter test, and
with the loose tiers found by brute force: the pre-filter and the walks may only
make it faster, never change an answer.
-}
referenceScore : String -> String -> Maybe Int
referenceScore queryText text =
    let
        haystack =
            Search.normalize text

        spaced =
            " " ++ String.replace "-" " " (String.replace "/" " " haystack)

        words =
            Search.normalize queryText |> String.words |> List.filter (\w -> w /= "")

        scoreWord word =
            if haystack == word then
                Just 0

            else if String.startsWith word haystack then
                Just 1

            else if String.contains (" " ++ word) spaced then
                Just 2

            else if String.contains word haystack then
                Just 3

            else if String.length word >= 3 then
                looseTier (String.split "" word) haystack |> Maybe.map (\tier -> 6 + tier)

            else
                Nothing
    in
    List.foldl (\word total -> Maybe.map2 (+) total (scoreWord word)) (Just 0) words


{-| The loose tier (0 to 3 above 6) written out by brute force: every place where
the letters appear in order, kept when it is narrow enough (`3n` in a text of at
most 60 characters, `2n + 2` in a longer one), and the best tier of those. The
corpus is short, so the limit of starts never applies.
-}
looseTier : List String -> String -> Maybe Int
looseTier letters haystack =
    let
        n =
            List.length letters

        limit =
            if String.length haystack <= 60 then
                max (3 * n) (2 * n + 2)

            else
                2 * n + 2
    in
    placements letters haystack 0
        |> List.filterMap
            (\positions ->
                case ( List.head positions, List.head (List.reverse positions) ) of
                    ( Just first, Just last ) ->
                        if last - first + 1 <= limit then
                            Just (tierOf n haystack positions)

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.minimum


{-| Every place where the letters appear in this order, as the position of each.
-}
placements : List String -> String -> Int -> List (List Int)
placements letters haystack from =
    case letters of
        [] ->
            [ [] ]

        letter :: rest ->
            String.indexes letter haystack
                |> List.filter (\position -> position >= from)
                |> List.concatMap (\position -> List.map ((::) position) (placements rest haystack (position + String.length letter)))


{-| 0 every run of adjacent letters starts a word, 1 the first letter starts a
word and the letters lie within `2n`, 2 one of those two, 3 neither.
-}
tierOf : Int -> String -> List Int -> Int
tierOf n haystack positions =
    let
        startsWord position =
            position
                == 0
                || (case String.toList (String.slice (position - 1) position haystack) of
                        [ before ] ->
                            Char.toCode before < 128 && not (Char.isAlphaNum before)

                        _ ->
                            True
                   )

        runsAtWords =
            List.map2 (\before position -> position == before + 1 || startsWord position) (-2 :: positions) positions
                |> List.all identity

        first =
            List.head positions |> Maybe.withDefault 0

        wide =
            (List.head (List.reverse positions) |> Maybe.withDefault 0) - first + 1
    in
    if runsAtWords then
        0

    else if startsWord first && wide <= 2 * n then
        1

    else if startsWord first || wide <= 2 * n then
        2

    else
        3


{-| Short texts over a small alphabet, so loose matches, exact matches and
misses all happen often.
-}
corpusText : Fuzzer String
corpusText =
    Fuzz.listOfLengthBetween 0 14 (Fuzz.oneOfValues [ "a", "b", "c", "d", "e", " ", "-", "/", "A", "Ø" ])
        |> Fuzz.map String.concat


corpusQuery : Fuzzer String
corpusQuery =
    Fuzz.listOfLengthBetween 0 6 (Fuzz.oneOfValues [ "a", "b", "c", "d", "e", " ", "A" ])
        |> Fuzz.map String.concat


equivalence : Test
equivalence =
    describe "the pre-filter changes no score"
        [ fuzz2 corpusQuery (Fuzz.listOfLengthBetween 0 40 corpusText) "scorePrepared equals the plain scoring on a random corpus" <|
            \queryText texts ->
                let
                    query =
                        Search.query queryText
                in
                Expect.equal
                    (List.map (referenceScore queryText) texts)
                    (List.map (Search.scorePrepared query) (Search.prepareMany texts))
        , fuzz2 corpusQuery (Fuzz.listOfLengthBetween 0 40 corpusText) "rank keeps the same texts and scores" <|
            \queryText texts ->
                let
                    expected =
                        texts
                            |> List.filterMap (\text -> referenceScore queryText text |> Maybe.map (\points -> ( points, text )))
                            |> List.sortBy Tuple.first
                in
                if String.isEmpty (String.trim queryText) then
                    Expect.pass

                else
                    Expect.equal expected (Search.rank identity queryText texts)
        ]


filtering : Test
filtering =
    describe "filter and rank"
        [ test "best matches first" <|
            \_ -> Expect.equal [ "Bergen", "Åsberg" ] (Search.filter identity "ber" [ "Åsberg", "Oslo", "Bergen" ])
        , test "equal scores keep their order" <|
            \_ -> Expect.equal [ "b1", "b2", "b3" ] (Search.filter identity "b" [ "b1", "b2", "b3" ])
        , test "an empty query leaves the list alone" <|
            \_ -> Expect.equal [ "b", "a" ] (Search.filter identity "  " [ "b", "a" ])
        , test "works on records" <|
            \_ -> Expect.equal [ 2 ] (Search.filter .name "lov" [ { id = 1, name = "Alan" }, { id = 2, name = "Lovelace" } ] |> List.map .id)
        , test "filterBy puts a match in the main text before one in a later text" <|
            \_ ->
                Search.filterBy [ .name, .city ] "acme" [ { name = "Fjord Foods", city = "Acme" }, { name = "Acme", city = "Oslo" } ]
                    |> List.map .name
                    |> Expect.equal [ "Acme", "Fjord Foods" ]
        , test "filterBy finds each word in any text" <|
            \_ ->
                Search.filterBy [ .name, .city ] "fjord oslo" [ { name = "Fjord Foods", city = "Oslo" }, { name = "Fjord Foods", city = "Bergen" } ]
                    |> List.map .city
                    |> Expect.equal [ "Oslo" ]
        , test "filterBy with an empty query leaves the list alone" <|
            \_ ->
                Search.filterBy [ identity ] " " [ "b", "a" ]
                    |> Expect.equal [ "b", "a" ]
        , test "filterBy with no texts finds nothing" <|
            \_ ->
                Search.filterBy [] "a" [ "a" ]
                    |> Expect.equal []
        , test "filterBy with one text ranks like filter" <|
            \_ ->
                Search.filterBy [ identity ] "ber" [ "Åsberg", "Oslo", "Bergen" ]
                    |> Expect.equal (Search.filter identity "ber" [ "Åsberg", "Oslo", "Bergen" ])
        , test "rank keeps the scores" <|
            \_ -> Expect.equal [ ( 1, "Bergen" ), ( 3, "Åsberg" ) ] (Search.rank identity "ber" [ "Åsberg", "Oslo", "Bergen" ])
        ]


highlighting : Test
highlighting =
    let
        markCount query text =
            Html.span [] (Search.highlight query text)
                |> Query.fromHtml
                |> Query.findAll [ Selector.tag "mark" ]
                |> Query.count (Expect.equal 1)
    in
    describe "highlight"
        [ test "marks the match" <|
            \_ -> markCount "ber" "Bergen"
        , test "marks only the match and keeps the rest of the text" <|
            \_ ->
                Html.span [] (Search.highlight "ber" "Bergen")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "mark" ] >> Query.has [ Selector.text "Ber" ]
                        , Query.has [ Selector.text "gen" ]
                        ]
        , test "marks through accents" <|
            \_ ->
                Html.span [] (Search.highlight "orsted" "Ørsted")
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "mark" ]
                    |> Query.has [ Selector.text "Ørsted" ]
        , test "an empty query marks nothing" <|
            \_ ->
                Html.span [] (Search.highlight "" "Bergen")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "mark" ]
                    |> Query.count (Expect.equal 0)
        , test "overlapping words are merged into one mark" <|
            \_ -> markCount "ber erg" "Bergen"
        , test "the mark has the class of a highlight, not of a colour dot" <|
            \_ ->
                Html.span [] (Search.highlight "ber" "Bergen")
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "mark" ]
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-highlight" ]
                        , Query.hasNot [ Selector.class "klar-mark" ]
                        ]
        , test "marks the word start that the score used, not an earlier part of a word" <|
            \_ ->
                Html.span [] (Search.highlight "ber" "Åsberg Bergen")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "mark" ] >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.tag "mark" ] >> Query.has [ Selector.text "Ber" ]
                        , Query.has [ Selector.text "Åsberg " ]
                        ]
        , test "marks each letter of a match of letters in order" <|
            \_ ->
                Html.span [] (Search.highlight "lvlc" "Ada Lovelace")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "mark" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 4)
                        , Query.first >> Query.has [ Selector.text "L" ]
                        , Query.index 3 >> Query.has [ Selector.text "c" ]
                        ]
        , test "marks the letters of the close match, not the first letter of an earlier word" <|
            \_ ->
                Html.span [] (Search.highlight "brgn" "Bob's Bergen")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "mark" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.first >> Query.has [ Selector.text "B" ]
                        , Query.index 1 >> Query.has [ Selector.text "rg" ]
                        ]
        , test "a word that does not match marks nothing and keeps the text" <|
            \_ ->
                Html.span [] (Search.highlight "xyz" "Bergen")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "mark" ] >> Query.count (Expect.equal 0)
                        , Query.has [ Selector.text "Bergen" ]
                        ]
        ]



-- RANKING LOOSE MATCHES


looseRanking : Test
looseRanking =
    let
        marks query text =
            Html.span [] (Search.highlight query text)
                |> Query.fromHtml
                |> Query.findAll [ Selector.tag "mark" ]
    in
    describe "loose matches are ranked among themselves"
        [ test "runs that start words score 6" <|
            \_ ->
                Expect.equal [ Just 6, Just 6, Just 6 ]
                    [ Search.score "gtord" "Go to orders", Search.score "gto" "Go to orders", Search.score "abc" "a big cat" ]
        , test "a word start and close letters score 7, one of the two 8, neither 9" <|
            \_ ->
                Expect.equal [ Just 7, Just 8, Just 8, Just 9 ]
                    [ Search.score "brgn" "Bergen"
                    , Search.score "brgn" "Åsbergen"
                    , Search.score "gtord" "Gift card order"
                    , Search.score "abc" "xaxxxxxbc"
                    ]
        , test "\"gtord\" ranks \"Go to orders\" above a scattered match" <|
            \_ ->
                Search.filter identity "gtord" [ "Gift card order", "Go to orders" ]
                    |> Expect.equal [ "Go to orders", "Gift card order" ]
        , test "\"gto\" ranks \"Go to orders\" above \"Agitator\"" <|
            \_ ->
                Search.filter identity "gto" [ "Agitator", "Go to orders" ]
                    |> Expect.equal [ "Go to orders", "Agitator" ]
        , test "a match that starts a word beats one inside a word" <|
            \_ ->
                Search.rank identity "brgn" [ "Åsbergen", "Bergen" ]
                    |> Expect.equal [ ( 7, "Bergen" ), ( 8, "Åsbergen" ) ]
        , test "the exact tiers stay above every loose one" <|
            \_ ->
                Search.rank identity "ord" [ "Go to orders", "Reorder", "Order", "ord" ]
                    |> Expect.equal [ ( 0, "ord" ), ( 1, "Order" ), ( 2, "Go to orders" ), ( 3, "Reorder" ) ]
        , test "equal loose scores keep the input order" <|
            \_ ->
                Expect.equal
                    ( [ ( 7, "Borgen" ), ( 7, "Bergen" ) ], [ ( 7, "Bergen" ), ( 7, "Borgen" ) ] )
                    ( Search.rank identity "brgn" [ "Borgen", "Bergen" ], Search.rank identity "brgn" [ "Bergen", "Borgen" ] )
        , test "the highlight marks the runs that scored, not the first letters in order" <|
            \_ ->
                marks "gtord" "Go to orders"
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.index 0 >> Query.has [ Selector.exactText "G" ]
                        , Query.index 1 >> Query.has [ Selector.exactText "t" ]
                        , Query.index 2 >> Query.has [ Selector.exactText "ord" ]
                        ]
        , test "of two equally good places the highlight marks the first" <|
            \_ ->
                marks "abc" "Ab-c aB-C"
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 0 >> Query.has [ Selector.exactText "Ab" ]
                        , Query.index 1 >> Query.has [ Selector.exactText "c" ]
                        ]
        , test "the highlight of a looser match marks the place that scored best" <|
            \_ ->
                marks "brgn" "Bob's Bergen"
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.index 0 >> Query.has [ Selector.exactText "B" ]
                        , Query.index 1 >> Query.has [ Selector.exactText "rg" ]
                        , Query.index 2 >> Query.has [ Selector.exactText "n" ]
                        ]
        , test "10 000 labels: the word-start matches first, in input order, then the rest" <|
            \_ ->
                let
                    labels =
                        List.range 0 9999
                            |> List.map
                                (\i ->
                                    if modBy 1000 i == 0 then
                                        "Go to orders " ++ String.fromInt i

                                    else
                                        "Gift card order " ++ String.fromInt i
                                )

                    ranked =
                        Search.rank identity "gtord" labels
                in
                Expect.equal
                    ( 10000, List.map (\i -> ( 6, "Go to orders " ++ String.fromInt (i * 1000) )) (List.range 0 9), Just ( 8, "Gift card order 1" ) )
                    ( List.length ranked, List.take 10 ranked, List.head (List.drop 10 ranked) )
        , test "10 000 labels without the letters are rejected" <|
            \_ ->
                List.range 0 9999
                    |> List.map (\i -> "Gift card order " ++ String.fromInt i)
                    |> Search.rank identity "zqx"
                    |> Expect.equal []
        ]
