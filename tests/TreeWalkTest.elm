module TreeWalkTest exposing (suite)

{-| The keys of `Klar.Tree` walk the rows on screen without making a record for
each of them (`foldVisible`, `findRow` and `placesOf` in `Klar.Tree`). These
tests hold that walk to a plain reference walk written here, on random trees:
open and closed branches, lazy nodes that load (a status row below them),
disabled nodes, a filter, a `maxChildren` limit, with and without `virtual`.
-}

import Expect exposing (Expectation)
import Fuzz exposing (Fuzzer)
import Html
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Tree as Tree
import Test exposing (Test, describe, fuzzWith)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TreeMsg Tree.Msg


suite : Test
suite =
    describe "Klar.Tree: the keys walk the rows on screen"
        [ walkFuzz "ArrowDown visits the rows in order, virtual" <|
            \spec -> walkDown virtualMode spec
        , walkFuzz "ArrowDown visits the rows in order, nested with maxChildren 10" <|
            \spec -> walkDown nestedMode spec
        , walkFuzz "ArrowDown visits the rows the filter keeps, virtual" <|
            \spec -> walkDown virtualMode { spec | query = "berry" }
        , walkFuzz "ArrowDown visits the rows the filter keeps, nested" <|
            \spec -> walkDown nestedMode { spec | query = "a" }
        , walkFuzz "End lands on the last row and Home on the first, virtual" <|
            \spec -> endAndHome virtualMode spec
        , walkFuzz "End lands on the last row and Home on the first, nested" <|
            \spec -> endAndHome nestedMode spec
        , walkFuzz "a focused row is drawn after every ArrowDown, virtual" <|
            \spec -> drawnWhileWalking spec
        , walkFuzz "ArrowLeft and ArrowRight on every row, virtual" <|
            \spec -> leftAndRight virtualMode spec
        , walkFuzz "ArrowLeft and ArrowRight on every row, nested" <|
            \spec -> leftAndRight nestedMode spec
        , walkFuzz "Space selects every row that can be selected" <|
            \spec -> spaceOnEvery virtualMode spec
        ]


{-| Each run draws the tree once per key, so fewer runs than the default.
-}
walkFuzz : String -> (Spec -> Expectation) -> Test
walkFuzz =
    fuzzWith { runs = 40, distribution = Test.noDistribution } specFuzzer



-- RANDOM TREES


{-| Node `i` hangs below an earlier node (or at the top), is open or not, and is
disabled or not. A node without children is a leaf, or every seventh one a lazy
node that is loading.
-}
type alias Spec =
    { nodes : List { parent : Int, open : Bool, disabled : Bool }
    , query : String
    }


specFuzzer : Fuzzer Spec
specFuzzer =
    Fuzz.map (\nodes -> { nodes = nodes, query = "" })
        (Fuzz.listOfLengthBetween 1
            30
            (Fuzz.map3 (\parent open disabled -> { parent = parent, open = open, disabled = disabled })
                (Fuzz.intRange 0 1000)
                (Fuzz.frequency [ ( 3, Fuzz.constant True ), ( 1, Fuzz.constant False ) ])
                (Fuzz.frequency [ ( 1, Fuzz.constant True ), ( 6, Fuzz.constant False ) ])
            )
        )


{-| A node of the reference: its id, its label, its children.
-}
type alias Ref =
    { id : String
    , label : String
    , lazy : Bool
    , open : Bool
    , disabled : Bool
    , children : Kids
    }


{-| A type alias cannot hold itself, so the children are wrapped.
-}
type Kids
    = Kids (List Ref)


kidsOf : Ref -> List Ref
kidsOf ref =
    case ref.children of
        Kids list ->
            list


idOf : Int -> String
idOf i =
    "n" ++ String.fromInt i


labelOf : Int -> String
labelOf i =
    Maybe.withDefault "x" (List.head (List.drop (modBy 5 i) [ "apple", "berry", "cherry", "date", "elder" ]))
        ++ " "
        ++ String.fromInt i


{-| The parent of node `i`: -1 for the top, or an earlier node.
-}
parentOf : Int -> Int -> Int
parentOf i choice =
    modBy (i + 1) choice - 1


refsOf : Spec -> List Ref
refsOf spec =
    childrenOf (List.indexedMap Tuple.pair spec.nodes) -1


childrenOf : List ( Int, { parent : Int, open : Bool, disabled : Bool } ) -> Int -> List Ref
childrenOf indexed parent =
    indexed
        |> List.filter (\( i, n ) -> parentOf i n.parent == parent)
        |> List.map
            (\( i, n ) ->
                let
                    kids =
                        childrenOf indexed i
                in
                { id = idOf i
                , label = labelOf i
                , lazy = List.isEmpty kids && modBy 7 i == 3
                , open = n.open
                , disabled = n.disabled
                , children = Kids kids
                }
            )


toNode : Ref -> Tree.Node String
toNode ref =
    let
        node =
            if not (List.isEmpty (kidsOf ref)) then
                Tree.branch Ids.string ref.id ref.label (List.map toNode (kidsOf ref))

            else if ref.lazy then
                Tree.lazy Ids.string ref.id ref.label Remote.Loading

            else
                Tree.leaf Ids.string ref.id ref.label
    in
    if ref.disabled then
        Tree.disabled node

    else
        node


openIds : List Ref -> List String
openIds refs =
    List.concatMap
        (\ref ->
            (if ref.open then
                [ ref.id ]

             else
                []
            )
                ++ openIds (kidsOf ref)
        )
        refs


expandable : Ref -> Bool
expandable ref =
    ref.lazy || not (List.isEmpty (kidsOf ref))



-- THE REFERENCE WALK


type alias Mode =
    { virtual : Bool, limit : Maybe Int }


virtualMode : Mode
virtualMode =
    { virtual = True, limit = Nothing }


nestedMode : Mode
nestedMode =
    { virtual = False, limit = Just 10 }


{-| The rows on screen, in order, with their parent: a branch shows its children
when it is open (without a filter) or when the filter keeps some of them.
-}
reference : Mode -> String -> List Ref -> List ( Ref, Maybe String )
reference mode query refs =
    if query == "" then
        refRows mode Nothing refs

    else
        refRows mode Nothing (filterRefs query refs)


refRows : Mode -> Maybe String -> List Ref -> List ( Ref, Maybe String )
refRows mode parent refs =
    let
        shown =
            case mode.limit of
                Just limit ->
                    List.take limit refs

                Nothing ->
                    refs
    in
    List.concatMap
        (\ref ->
            ( ref, parent )
                :: (if ref.open && expandable ref then
                        refRows mode (Just ref.id) (kidsOf ref)

                    else
                        []
                   )
        )
        shown


{-| The filter of the reference: a node stays when its label holds the text or a
node below it stays; it is open exactly when one below it stays.
-}
filterRefs : String -> List Ref -> List Ref
filterRefs query refs =
    List.filterMap
        (\ref ->
            let
                kept =
                    filterRefs query (kidsOf ref)
            in
            if not (List.isEmpty kept) then
                Just { ref | children = Kids kept, open = True }

            else if String.contains query ref.label then
                Just { ref | open = False }

            else
                Nothing
        )
        refs



-- DRIVING THE TREE


treeId : String
treeId =
    "w"


attributesOf : Mode -> List (Tree.Attribute String Msg)
attributesOf mode =
    Tree.ariaLabel "Walk"
        :: (if mode.virtual then
                [ Tree.virtual { rowHeight = 32, height = 320 } ]

            else
                []
           )
        ++ (case mode.limit of
                Just limit ->
                    [ Tree.maxChildren limit ]

                Nothing ->
                    []
           )


startOf : Spec -> List Ref -> Tree.State String
startOf spec refs =
    Tree.init treeId
        |> Tree.setExpandedIds Ids.string (openIds refs)
        |> (if spec.query == "" then
                identity

            else
                Tree.setQuery spec.query
           )


render : Mode -> Tree.State String -> List (Tree.Node String) -> Query.Single Msg
render mode state nodes =
    Html.div [] [ Tree.view TreeMsg (attributesOf mode) state nodes ]
        |> Query.fromHtml


keyDown : String -> String -> ( String, Encode.Value )
keyDown targetId key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            , ( "target", Encode.object [ ( "id", Encode.string targetId ) ] )
            ]
        )


{-| Press a key on the row with this id. A key that does nothing (no handler
for it, or `Noop`) leaves the state as it was.
-}
press : Mode -> List (Tree.Node String) -> String -> String -> Tree.State String -> Tree.State String
press mode nodes nodeId key state =
    case
        render mode state nodes
            |> Query.find [ Selector.attribute (Attr.attribute "role" "tree") ]
            |> Event.simulate (keyDown (treeId ++ "-n-" ++ nodeId) key)
            |> Event.toResult
    of
        Ok (TreeMsg msg) ->
            Tuple.first (Tree.update msg state)

        Err _ ->
            state


focusedOf : Tree.State String -> String
focusedOf state =
    Maybe.withDefault "-" (Tree.focused Ids.string state)


{-| Home, then ArrowDown once per row and once more: the states on the way, the
first one on the first row.
-}
walk : Mode -> List (Tree.Node String) -> Int -> Tree.State String -> List (Tree.State String)
walk mode nodes count start =
    let
        first =
            press mode nodes "-" "Home" start
    in
    List.foldl
        (\_ states ->
            case states of
                state :: _ ->
                    press mode nodes (focusedOf state) "ArrowDown" state :: states

                [] ->
                    states
        )
        [ first ]
        (List.range 1 count)
        |> List.reverse



-- THE TESTS


walkDown : Mode -> Spec -> Expectation
walkDown mode spec =
    let
        refs =
            refsOf spec

        rows =
            reference mode spec.query refs

        ids =
            List.map (\( ref, _ ) -> ref.id) rows

        nodes =
            List.map toNode refs

        visited =
            walk mode nodes (List.length rows) (startOf spec refs)
                |> List.map focusedOf
    in
    case List.reverse ids of
        [] ->
            -- nothing on screen: no key does anything
            Expect.equal [] (List.filter (\id -> id /= "-") visited)

        last :: _ ->
            -- one more ArrowDown stays on the last row
            Expect.equal (ids ++ [ last ]) visited


endAndHome : Mode -> Spec -> Expectation
endAndHome mode spec =
    let
        refs =
            refsOf spec

        ids =
            List.map (\( ref, _ ) -> ref.id) (reference mode spec.query refs)

        nodes =
            List.map toNode refs

        atEnd =
            press mode nodes "-" "End" (startOf spec refs)

        atHome =
            press mode nodes (focusedOf atEnd) "Home" atEnd
    in
    Expect.equal
        [ List.head (List.reverse ids), List.head ids ]
        [ Tree.focused Ids.string atEnd, Tree.focused Ids.string atHome ]


{-| In a `virtual` tree of ten rows high, the row the focus moves to has to be in
the window: the place `Follow` scrolls to counts the status rows of the lazy
nodes above it.
-}
drawnWhileWalking : Spec -> Expectation
drawnWhileWalking spec =
    let
        refs =
            refsOf spec

        nodes =
            List.map toNode refs

        drawn state () =
            case Tree.focused Ids.string state of
                Just id ->
                    render virtualMode state nodes
                        |> Query.findAll [ Selector.id (treeId ++ "-n-" ++ id) ]
                        |> Query.count (Expect.equal 1)
                        |> Expect.onFail ("the focused row " ++ id ++ " is not drawn")

                Nothing ->
                    Expect.fail "nothing has the focus"
    in
    Expect.all
        (walk virtualMode nodes (List.length (reference virtualMode "" refs)) (startOf spec refs)
            |> List.map drawn
        )
        ()


leftAndRight : Mode -> Spec -> Expectation
leftAndRight mode spec =
    let
        refs =
            refsOf spec

        rows =
            reference mode "" refs

        nodes =
            List.map toNode refs

        states =
            walk mode nodes (List.length rows) (startOf spec refs)

        isOpen ref state =
            Tree.isExpanded Ids.string ref.id state

        check ( ( ref, parent ), state ) =
            let
                left =
                    press mode nodes ref.id "ArrowLeft" state

                right =
                    press mode nodes ref.id "ArrowRight" state

                open =
                    ref.open && expandable ref

                firstChild =
                    rows
                        |> List.filter (\( _, p ) -> p == Just ref.id)
                        |> List.head
                        |> Maybe.map (\( child, _ ) -> child.id)

                expectedLeft =
                    if open then
                        ( Just ref.id, False )

                    else
                        ( Just (Maybe.withDefault ref.id parent), isOpen ref state )

                expectedRight =
                    if expandable ref && not open then
                        ( Just ref.id, True )

                    else
                        ( Just (Maybe.withDefault ref.id firstChild), isOpen ref state )
            in
            ( ( Tree.focused Ids.string left, isOpen ref left ), ( Tree.focused Ids.string right, isOpen ref right ) )
                == ( expectedLeft, expectedRight )
    in
    List.map2 Tuple.pair rows states
        |> List.filter (check >> not)
        |> List.map (\( ( ref, _ ), _ ) -> ref.id)
        |> Expect.equal []


spaceOnEvery : Mode -> Spec -> Expectation
spaceOnEvery mode spec =
    let
        refs =
            refsOf spec

        rows =
            reference mode "" refs

        nodes =
            List.map toNode refs

        states =
            walk mode nodes (List.length rows) (startOf spec refs)
    in
    List.map2
        (\( ref, _ ) state ->
            let
                selected =
                    Tree.selectedIds Ids.string (press mode nodes ref.id " " state)
            in
            if ref.disabled then
                selected == []

            else
                selected == [ ref.id ]
        )
        rows
        states
        |> List.filter not
        |> List.length
        |> Expect.equal 0
