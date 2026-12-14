module TreeFromFlatTest exposing (suite)

{-| `fromFlat` (`Klar.Tree.fromFlat` and `Klar.Picking.fromFlat`, one implementation in
`Klar.Internal.Hierarchy`): flat rows that name their parent become the forest, in
the order of the rows, with nothing lost and nothing looping. Orphans and rows that
are their own parent go to the top, a circle of parents is cut above its first row,
of two rows with one id the first is kept, and a chain of any depth is built.

The rules are pinned on the shared implementation with a plain node type; the
`Tree` tests draw the fully opened tree and read the rows in document order with
their `aria-level`, so they pin what the user sees.

-}

import Expect
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.Internal.Hierarchy as Hierarchy
import Klar.Tree as Tree
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Row =
    { id : String, parent : Maybe String, name : String }


row : String -> Maybe String -> Row
row id parent =
    { id = id, parent = parent, name = "Name " ++ id }


type Shape
    = Shape String (List Shape)


build : List Row -> List Shape
build =
    Hierarchy.fromFlat { key = .id, parent = .parent, make = \r kids -> Shape r.id kids }


{-| The forest as text: "a(b,c(d))".
-}
shape : List Row -> String
shape rows =
    let
        go shapes =
            shapes
                |> List.map
                    (\(Shape id kids) ->
                        if List.isEmpty kids then
                            id

                        else
                            id ++ "(" ++ go kids ++ ")"
                    )
                |> String.join ","
    in
    go (build rows)


{-| Every node, counted with a stack of its own (no recursion along the depth).
-}
count : List Shape -> Int -> Int
count stack n =
    case stack of
        [] ->
            n

        (Shape _ kids) :: rest ->
            count (kids ++ rest) (n + 1)


{-| The depth of a single chain, counted without recursion along it.
-}
chainDepth : Int -> List Shape -> Int
chainDepth n shapes =
    case shapes of
        [ Shape _ kids ] ->
            chainDepth (n + 1) kids

        _ ->
            n


treeNodes : List Row -> List (Tree.Node String)
treeNodes =
    Tree.fromFlat Ids.string { id = .id, parent = .parent, label = .name, decorate = \_ node -> node }


{-| The rows of the opened tree in document order, as node id and level.
-}
expectRows : List ( String, Int ) -> List Row -> Expect.Expectation
expectRows expected rows =
    let
        nodes =
            treeNodes rows

        items =
            Tree.view identity
                [ Tree.ariaLabel "Categories" ]
                (Tree.init "t" |> Tree.expandAll nodes)
                nodes
                |> Query.fromHtml
                |> Query.findAll [ Selector.attribute (Attr.attribute "role" "treeitem") ]
    in
    Expect.all
        ((\_ -> items |> Query.count (Expect.equal (List.length expected)))
            :: List.indexedMap
                (\index ( id, level ) _ ->
                    items
                        |> Query.index index
                        |> Query.has
                            [ Selector.id ("t-n-" ++ id)
                            , Selector.attribute (Attr.attribute "aria-level" (String.fromInt level))
                            ]
                )
                expected
        )
        ()


suite : Test
suite =
    describe "fromFlat"
        [ describe "the rules"
            [ test "children go under their parent, wherever the parent is in the rows" <|
                \_ ->
                    shape [ row "b1" (Just "b"), row "a" Nothing, row "a1" (Just "a"), row "b" Nothing, row "a2" (Just "a"), row "a1x" (Just "a1") ]
                        |> Expect.equal "a(a1(a1x),a2),b(b1)"
            , test "siblings and the nodes at the top keep the order of the rows" <|
                \_ ->
                    shape [ row "z" Nothing, row "m" Nothing, row "z2" (Just "z"), row "z1" (Just "z"), row "a" Nothing ]
                        |> Expect.equal "z(z2,z1),m,a"
            , test "a row whose parent is missing goes to the top, in its place in the rows" <|
                \_ ->
                    shape [ row "a" Nothing, row "orphan" (Just "gone"), row "b" Nothing ]
                        |> Expect.equal "a,orphan,b"
            , test "a row that is its own parent goes to the top" <|
                \_ ->
                    shape [ row "self" (Just "self"), row "kid" (Just "self") ]
                        |> Expect.equal "self(kid)"
            , test "a circle is cut above its first row, the rest of the circle below it" <|
                \_ ->
                    shape [ row "c" (Just "b"), row "a" (Just "c"), row "b" (Just "a") ]
                        |> Expect.equal "c(a(b))"
            , test "the first row of a circle is found wherever the walk starts" <|
                \_ ->
                    -- the walk starts at "under", enters the circle (c, a, b) at "c"
                    -- and must still cut above "b", which comes first in the rows
                    shape [ row "x" Nothing, row "under" (Just "c"), row "b" (Just "c"), row "a" (Just "b"), row "c" (Just "a") ]
                        |> Expect.equal "x,b(a(c(under)))"
            , test "rows below a circle stay below it" <|
                \_ ->
                    shape [ row "under" (Just "a"), row "a" (Just "b"), row "b" (Just "a"), row "root" Nothing ]
                        |> Expect.equal "a(under,b),root"
            , test "two circles each go to the top, in the order of the rows" <|
                \_ ->
                    shape [ row "q" (Just "p"), row "a" (Just "b"), row "top" Nothing, row "p" (Just "q"), row "b" (Just "a") ]
                        |> Expect.equal "q(p),a(b),top"
            , test "of two rows with one id the first is kept" <|
                \_ ->
                    shape [ row "a" Nothing, row "x" (Just "a"), row "x" Nothing ]
                        |> Expect.equal "a(x)"
            , test "a second row with an id inside a circle does not change the circle" <|
                \_ ->
                    shape [ row "a" (Just "b"), row "b" (Just "a"), row "a" Nothing ]
                        |> Expect.equal "a(b)"
            , test "no rows give no nodes" <|
                \_ ->
                    shape [] |> Expect.equal ""
            , test "a hundred thousand rows are all in the forest once" <|
                \_ ->
                    List.range 0 99999
                        |> List.map
                            (\i ->
                                row (String.fromInt i)
                                    (if i < 10 then
                                        Nothing

                                     else
                                        Just (String.fromInt (i // 10 - 1))
                                    )
                            )
                        |> build
                        |> (\forest -> count forest 0)
                        |> Expect.equal 100000
            , test "a chain five thousand deep is built to its end" <|
                \_ ->
                    List.range 1 5000
                        |> List.map
                            (\n ->
                                row (String.fromInt n)
                                    (if n == 1 then
                                        Nothing

                                     else
                                        Just (String.fromInt (n - 1))
                                    )
                            )
                        |> List.reverse
                        |> build
                        |> chainDepth 0
                        |> Expect.equal 5000
            ]
        , describe "Tree.fromFlat"
            [ test "draws the forest with its levels" <|
                \_ ->
                    [ row "b1" (Just "b"), row "a" Nothing, row "a1" (Just "a"), row "b" Nothing, row "a2" (Just "a"), row "a1x" (Just "a1") ]
                        |> expectRows [ ( "a", 1 ), ( "a1", 2 ), ( "a1x", 3 ), ( "a2", 2 ), ( "b", 1 ), ( "b1", 2 ) ]
            , test "a cut circle and an orphan are drawn at the top" <|
                \_ ->
                    [ row "c" (Just "b"), row "orphan" (Just "gone"), row "a" (Just "c"), row "b" (Just "a") ]
                        |> expectRows [ ( "c", 1 ), ( "a", 2 ), ( "b", 3 ), ( "orphan", 1 ) ]
            , test "labels come from the rows and decorate adds to the node" <|
                \_ ->
                    Tree.view identity
                        [ Tree.ariaLabel "Categories" ]
                        (Tree.init "t")
                        (Tree.fromFlat Ids.string
                            { id = .id, parent = .parent, label = .name, decorate = \_ node -> Tree.withCount 7 node }
                            [ row "a" Nothing ]
                        )
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "t-n-a" ]
                        |> Query.has [ Selector.containing [ Selector.text "Name a" ], Selector.containing [ Selector.text "7" ] ]
            ]
        ]
