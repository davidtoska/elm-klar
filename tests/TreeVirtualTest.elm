module TreeVirtualTest exposing (suite)

{-| `Tree.virtual`: a flat list that draws only the rows in view, the same
`aria-level`, `aria-setsize` and `aria-posinset` as the nested view, the keyboard
bringing the row it moves to into the window, and the filter.
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Tree as Tree
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TreeMsg Tree.Msg


suite : Test
suite =
    describe "Klar.Tree.virtual"
        [ windowTests
        , ariaTests
        , keyboardTests
        , largeKeyTests
        , filterTests
        , scrolledTests
        ]



-- HELPERS


treeId : String
treeId =
    "t"


start : Tree.State String
start =
    Tree.init treeId


window : Tree.Attribute String Msg
window =
    Tree.virtual { rowHeight = 32, height = 320 }


role : String -> Selector.Selector
role name =
    Selector.attribute (Attr.attribute "role" name)


itemId : String -> String
itemId nodeId =
    treeId ++ "-n-" ++ nodeId


render : List (Tree.Attribute String Msg) -> Tree.State String -> List (Tree.Node String) -> Query.Single Msg
render attributes state nodes =
    Html.div [] [ Tree.view TreeMsg (Tree.ariaLabel "Catalog" :: attributes) state nodes ]
        |> Query.fromHtml


apply : Tree.State String -> Result String Msg -> Result String (Tree.State String)
apply state result =
    Result.map (\(TreeMsg inner) -> Tuple.first (Tree.update inner state)) result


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


click : ( String, Encode.Value )
click =
    Event.custom "click"
        (Encode.object
            [ ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "detail", Encode.int 1 )
            ]
        )


press : Tree.State String -> List (Tree.Node String) -> String -> String -> Result String (Tree.State String)
press state nodes nodeId key =
    render [ window ] state nodes
        |> Query.find [ role "tree" ]
        |> Event.simulate (keyDown (itemId nodeId) key)
        |> Event.toResult
        |> apply state


{-| Click the row with this label, which has to be drawn: the node gets the focus.
-}
clickRow : Tree.State String -> List (Tree.Node String) -> String -> Result String (Tree.State String)
clickRow state nodes label =
    render [ window ] state nodes
        |> Query.find [ Selector.class "klar-tree__row", Selector.containing [ Selector.exactText label ] ]
        |> Event.simulate click
        |> Event.toResult
        |> apply state


{-| 100 branches of 100 leaves each, all open: 10 100 rows. The ids use
hyphens, which a DOM id keeps as they are.
-}
big : List (Tree.Node String)
big =
    List.range 0 99
        |> List.map
            (\r ->
                Tree.branch Ids.string
                    ("r" ++ String.fromInt r)
                    ("R" ++ String.fromInt r)
                    (List.range 0 99
                        |> List.map
                            (\c ->
                                Tree.leaf Ids.string
                                    ("c" ++ String.fromInt r ++ "-" ++ String.fromInt c)
                                    ("R" ++ String.fromInt r ++ " item " ++ String.fromInt c)
                            )
                    )
            )


bigOpen : Tree.State String
bigOpen =
    Tree.expandAll big start


treeItems : Query.Single Msg -> Query.Multiple Msg
treeItems =
    Query.findAll [ role "treeitem" ]


ariaIs : String -> Int -> Int -> Int -> Query.Single Msg -> Expectation
ariaIs id level size pos =
    Query.find [ Selector.id (itemId id) ]
        >> Query.has
            [ Selector.attribute (Attr.attribute "aria-level" (String.fromInt level))
            , Selector.attribute (Attr.attribute "aria-setsize" (String.fromInt size))
            , Selector.attribute (Attr.attribute "aria-posinset" (String.fromInt pos))
            ]



-- THE WINDOW


windowTests : Test
windowTests =
    describe "the window"
        [ test "draws a few rows of 10 100 open ones" <|
            \_ ->
                render [ window ] bigOpen big
                    |> treeItems
                    |> Query.count (Expect.all [ Expect.atLeast 10, Expect.atMost 40 ])
        , test "the rows are in one flat list, with no nested group" <|
            \_ ->
                render [ window ] bigOpen big
                    |> Query.findAll [ role "group" ]
                    |> Query.count (Expect.equal 0)
        , test "the room of the rows that are not drawn is an empty element below them" <|
            \_ ->
                -- 10 100 rows of 32 pixels, 16 of them drawn
                render [ window ] bigOpen big
                    |> Query.find [ Selector.attribute (Attr.attribute "style" "height:322688px") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
        , test "the box has the height it was given" <|
            \_ ->
                render [ window ] bigOpen big
                    |> Query.find [ Selector.class "klar-tree__scroll" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "style" "height:320px") ]
        , test "without virtual the nodes are nested as before" <|
            \_ ->
                render [] (Tree.expand Ids.string "r0" start) big
                    |> Query.findAll [ role "group" ]
                    |> Query.count (Expect.equal 1)
        ]



-- ARIA


ariaTests : Test
ariaTests =
    let
        nodes =
            [ Tree.branch Ids.string
                "A"
                "A"
                [ Tree.leaf Ids.string "a1" "a1"
                , Tree.branch Ids.string "a2" "a2" [ Tree.leaf Ids.string "a2x" "a2x" ]
                ]
            , Tree.leaf Ids.string "B" "B"
            ]

        open =
            Tree.setExpandedIds Ids.string [ "A", "a2" ] start

        expected =
            [ ariaIs "A" 1 2 1
            , ariaIs "a1" 2 2 1
            , ariaIs "a2" 2 2 2
            , ariaIs "a2x" 3 1 1
            , ariaIs "B" 1 2 2
            ]
    in
    describe "level, size of the set and place in it"
        [ test "the nested view says them" <|
            \_ ->
                render [] open nodes |> Expect.all expected
        , test "the flat window says the same" <|
            \_ ->
                render [ window ] open nodes |> Expect.all expected
        ]



-- KEYBOARD


keyboardTests : Test
keyboardTests =
    let
        -- Row 14 (the 15th) is the last of the 16 drawn at first.
        lastDrawn =
            "c0-14"
    in
    describe "the keyboard"
        [ test "row 16 is not drawn at first" <|
            \_ ->
                render [ window ] bigOpen big
                    |> Query.findAll [ Selector.id (itemId "c0-15") ]
                    |> Query.count (Expect.equal 0)
        , test "ArrowDown at the last drawn row scrolls the next row into the window" <|
            \_ ->
                clickRow bigOpen big "R0 item 14"
                    |> Result.andThen (\state -> press state big lastDrawn "ArrowDown")
                    |> Result.map
                        (\state ->
                            ( Tree.focused Ids.string state
                            , render [ window ] state big |> Query.findAll [ Selector.id (itemId "c0-15") ] |> Query.count (Expect.equal 1)
                            )
                        )
                    |> Result.andThen
                        (\( focused, drawn ) ->
                            if focused == Just "c0-15" then
                                Ok drawn

                            else
                                Err ("focus is on " ++ Maybe.withDefault "nothing" focused)
                        )
                    |> resultToExpectation
        , test "End moves the focus to the last row and draws it" <|
            \_ ->
                clickRow bigOpen big "R0 item 3"
                    |> Result.andThen (\state -> press state big "c0-3" "End")
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> Expect.equal (Just "c99-99") (Tree.focused Ids.string state)
                                , \_ ->
                                    render [ window ] state big
                                        |> Query.find [ Selector.id (itemId "c99-99") ]
                                        |> Query.has [ Selector.attribute (Attr.attribute "aria-posinset" "100") ]
                                , \_ ->
                                    render [ window ] state big
                                        |> treeItems
                                        |> Query.count (Expect.atMost 40)
                                ]
                                ()
                        )
                    |> resultToExpectation
        , test "Home after End draws the first row again" <|
            \_ ->
                clickRow bigOpen big "R0 item 3"
                    |> Result.andThen (\state -> press state big "c0-3" "End")
                    |> Result.andThen (\state -> press state big "c99-99" "Home")
                    |> Result.map
                        (\state ->
                            render [ window ] state big
                                |> Query.find [ Selector.id (itemId "r0") ]
                                |> Query.has [ Selector.attribute (Attr.attribute "aria-posinset" "1") ]
                        )
                    |> resultToExpectation
        ]


{-| 50 branches of 100 leaves, all open: 5 050 rows. The last branch is "Zulu".
-}
large : List (Tree.Node String)
large =
    List.range 0 49
        |> List.map
            (\r ->
                let
                    label =
                        if r == 49 then
                            "Zulu"

                        else
                            "R" ++ String.fromInt r
                in
                Tree.branch Ids.string
                    ("r" ++ String.fromInt r)
                    label
                    (List.range 0 99
                        |> List.map
                            (\c ->
                                Tree.leaf Ids.string
                                    ("c" ++ String.fromInt r ++ "-" ++ String.fromInt c)
                                    (label ++ " item " ++ String.fromInt c)
                            )
                    )
            )


largeOpen : Tree.State String
largeOpen =
    Tree.expandAll large start


pressLarge : Tree.State String -> String -> String -> Result String (Tree.State String)
pressLarge state nodeId key =
    press state large nodeId key


largeKeyTests : Test
largeKeyTests =
    describe "the keys in a large open tree (5 050 rows)"
        [ test "ArrowDown moves one row down" <|
            \_ ->
                clickRow largeOpen large "R0 item 5"
                    |> Result.andThen (\state -> pressLarge state "c0-5" "ArrowDown")
                    |> Result.map (\state -> Expect.equal (Just "c0-6") (Tree.focused Ids.string state))
                    |> resultToExpectation
        , test "End lands on the last row and Home on the first" <|
            \_ ->
                clickRow largeOpen large "R0 item 3"
                    |> Result.andThen (\state -> pressLarge state "c0-3" "End")
                    |> Result.andThen
                        (\state ->
                            if Tree.focused Ids.string state == Just "c49-99" then
                                pressLarge state "c49-99" "Home"

                            else
                                Err "End did not land on the last row"
                        )
                    |> Result.map (\state -> Expect.equal (Just "r0") (Tree.focused Ids.string state))
                    |> resultToExpectation
        , test "PageDown near the end stops on the last row" <|
            \_ ->
                clickRow largeOpen large "R0 item 3"
                    |> Result.andThen (\state -> pressLarge state "c0-3" "End")
                    |> Result.andThen (\state -> pressLarge state "c49-99" "PageUp")
                    |> Result.andThen
                        (\state ->
                            if Tree.focused Ids.string state == Just "c49-89" then
                                pressLarge state "c49-89" "PageDown"
                                    |> Result.andThen (\next -> pressLarge next "c49-99" "PageDown")

                            else
                                Err "PageUp did not move ten rows up"
                        )
                    |> Result.map (\state -> Expect.equal (Just "c49-99") (Tree.focused Ids.string state))
                    |> resultToExpectation
        , test "type-ahead goes round to the top after the last row" <|
            \_ ->
                clickRow largeOpen large "R0 item 3"
                    |> Result.andThen (\state -> pressLarge state "c0-3" "End")
                    |> Result.andThen (\state -> pressLarge state "c49-99" "r")
                    |> Result.map (\state -> Expect.equal (Just "r0") (Tree.focused Ids.string state))
                    |> resultToExpectation
        , test "type-ahead looks at the label, not at the description or keywords" <|
            \_ ->
                let
                    nodes =
                        [ Tree.leaf Ids.string "a" "Alpha" |> Tree.withDescription "zebra"
                        , Tree.leaf Ids.string "b" "Bravo" |> Tree.withKeywords [ "zulu" ]
                        , Tree.leaf Ids.string "c" "Zeta" |> Tree.withDescription "first"
                        ]
                in
                clickRow start nodes "Alpha"
                    |> Result.andThen (\state -> press state nodes "a" "z")
                    |> Result.map (\state -> Expect.equal (Just "c") (Tree.focused Ids.string state))
                    |> resultToExpectation
        , test "type-ahead jumps to the row whose label starts with the letter" <|
            \_ ->
                clickRow largeOpen large "R0 item 3"
                    |> Result.andThen (\state -> pressLarge state "c0-3" "z")
                    |> Result.map
                        (\state ->
                            Expect.all
                                [ \_ -> Expect.equal (Just "r49") (Tree.focused Ids.string state)
                                , \_ ->
                                    render [ window ] state large
                                        |> Query.find [ Selector.id (itemId "r49") ]
                                        |> Query.has [ Selector.attribute (Attr.attribute "aria-posinset" "50") ]
                                ]
                                ()
                        )
                    |> resultToExpectation
        ]


resultToExpectation : Result String Expectation -> Expectation
resultToExpectation result =
    case result of
        Ok expectation ->
            expectation

        Err problem ->
            Expect.fail problem



-- FILTER


filterTests : Test
filterTests =
    let
        searched =
            Tree.setQuery "r57 item 42" bigOpen
    in
    describe "the filter"
        [ test "keeps only the match and the node it is in" <|
            \_ ->
                render [ window, Tree.filterBox ] searched big
                    |> treeItems
                    |> Query.count (Expect.equal 2)
        , test "the match says its place among what the filter leaves" <|
            \_ ->
                render [ window, Tree.filterBox ] searched big
                    |> ariaIs "c57-42" 2 1 1
        ]



-- A SCROLLED WINDOW
--
-- A view makes the rows of the window straight from the nodes and only counts
-- the others; these say that what it draws is what the whole flat list has at
-- those places.


{-| Scroll the box of the tree to this many pixels.
-}
scrollTo : List (Tree.Attribute String Msg) -> Float -> List (Tree.Node String) -> Tree.State String -> Result String (Tree.State String)
scrollTo attributes top nodes state =
    render attributes state nodes
        |> Query.find [ Selector.class "klar-tree__scroll" ]
        |> Event.simulate (Event.custom "scroll" (Encode.object [ ( "target", Encode.object [ ( "scrollTop", Encode.float top ) ] ) ]))
        |> Event.toResult
        |> apply state


{-| The pixels at which the row at this place of the flat list is at the top.
-}
placeTop : Int -> Float
placeTop place =
    toFloat (place * 32)


checkedIs : String -> String -> Query.Single Msg -> Expectation
checkedIs id value =
    Query.find [ Selector.id (itemId id) ]
        >> Query.has [ Selector.attribute (Attr.attribute "aria-checked" value) ]


notDrawn : String -> Query.Single Msg -> Expectation
notDrawn id =
    Query.findAll [ Selector.id (itemId id) ] >> Query.count (Expect.equal 0)


{-| Whether the scrolling box has taken the tab stop: only then does it listen
for the focus (to bring the row with the tab stop back).
-}
boxHasStop : Query.Single Msg -> Bool
boxHasStop view =
    view
        |> Query.find [ Selector.class "klar-tree__scroll" ]
        |> Event.simulate Event.focus
        |> Event.toResult
        |> Result.map (\_ -> True)
        |> Result.withDefault False


leavesOf : Int -> List String
leavesOf region =
    List.range 0 99 |> List.map (\c -> "c" ++ String.fromInt region ++ "-" ++ String.fromInt c)


scrolledTests : Test
scrolledTests =
    let
        -- In `big`, all open, region r is at place r * 101 and its leaf c at
        -- r * 101 + 1 + c: region 49 is at place 4 949.
        region49 =
            scrollTo [ window ] (placeTop 4949) big bigOpen

        checks =
            [ window, Tree.checkboxes ]
    in
    describe "a scrolled window"
        [ test "draws the rows at the places scrolled to, with their level and place" <|
            \_ ->
                region49
                    |> Result.map
                        (\state ->
                            render [ window ] state big
                                |> Expect.all
                                    [ ariaIs "r49" 1 100 50
                                    , ariaIs "c49-0" 2 100 1
                                    , ariaIs "c48-99" 2 100 100
                                    , notDrawn "r0"
                                    , notDrawn "c49-30"
                                    , treeItems >> Query.count (Expect.all [ Expect.atLeast 10, Expect.atMost 40 ])
                                    ]
                        )
                    |> resultToExpectation
        , test "the room above and below adds up to the rows that are not drawn" <|
            \_ ->
                -- The window starts at a multiple of 16 rows, 4 rows of overscan
                -- above the row in view: place 4 944 (4 944 x 32 = 158 208 px).
                region49
                    |> Result.map
                        (\state ->
                            render [ window ] state big
                                |> Query.find [ Selector.attribute (Attr.attribute "style" "height:158208px") ]
                                |> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        )
                    |> resultToExpectation
        , test "the window has the rows of the flat list in order, closed branches without their children" <|
            \_ ->
                let
                    nodes =
                        [ Tree.branch Ids.string
                            "A"
                            "A"
                            [ Tree.leaf Ids.string "a1" "a1"
                            , Tree.branch Ids.string "a2" "a2" [ Tree.leaf Ids.string "a2x" "a2x" ]
                            ]
                        , Tree.branch Ids.string "B" "B" [ Tree.leaf Ids.string "b1" "b1" ]
                        , Tree.leaf Ids.string "C" "C"
                        ]

                    items =
                        render [ window ] (Tree.setExpandedIds Ids.string [ "A", "B" ] start) nodes |> treeItems
                in
                Expect.all
                    (Query.count (Expect.equal 6)
                        :: List.indexedMap (\index id -> Query.index index >> Query.has [ Selector.id (itemId id) ])
                            [ "A", "a1", "a2", "B", "b1", "C" ]
                    )
                    items
        , test "the end of the list draws the last row" <|
            \_ ->
                scrollTo [ window ] (placeTop 10099) big bigOpen
                    |> Result.map (\state -> render [ window ] state big |> ariaIs "c99-99" 2 100 100)
                    |> resultToExpectation
        , test "a checkbox far down counts the leaves below it" <|
            \_ ->
                scrollTo checks (placeTop 4949) big (Tree.setCheckedIds Ids.string [ "c49-0", "c49-5" ] bigOpen)
                    |> Result.map
                        (\state ->
                            render checks state big
                                |> Expect.all
                                    [ checkedIs "r49" "mixed"
                                    , checkedIs "c49-0" "true"
                                    , checkedIs "c49-1" "false"
                                    , checkedIs "c48-99" "false"
                                    ]
                        )
                    |> resultToExpectation
        , test "a checkbox far down with every leaf below it checked is checked" <|
            \_ ->
                scrollTo checks (placeTop 4949) big (Tree.setCheckedIds Ids.string (leavesOf 49) bigOpen)
                    |> Result.map (\state -> render checks state big |> checkedIs "r49" "true")
                    |> resultToExpectation
        , test "filtered, a checkbox still counts the leaves the filter hides" <|
            \_ ->
                let
                    searched =
                        Tree.setQuery "r57 item 42" bigOpen
                in
                Expect.all
                    [ \_ ->
                        render checks (Tree.setCheckedIds Ids.string [ "c57-42" ] searched) big
                            |> Expect.all [ checkedIs "r57" "mixed", checkedIs "c57-42" "true" ]
                    , \_ ->
                        render checks (Tree.setCheckedIds Ids.string (leavesOf 57) searched) big
                            |> checkedIs "r57" "true"
                    , \_ ->
                        render checks (Tree.setCheckedIds Ids.string [ "c57-1" ] searched) big
                            |> Expect.all [ checkedIs "r57" "mixed", checkedIs "c57-42" "false" ]
                    ]
                    ()
        , test "Space on a branch far down checks every leaf below it" <|
            \_ ->
                scrollTo checks (placeTop 4949) big bigOpen
                    |> Result.andThen
                        (\state ->
                            render checks state big
                                |> Query.find [ Selector.id (itemId "r49") ]
                                |> Event.simulate Event.focus
                                |> Event.toResult
                                |> apply state
                        )
                    |> Result.andThen
                        (\state ->
                            render checks state big
                                |> Query.find [ role "tree" ]
                                |> Event.simulate (keyDown (itemId "r49") " ")
                                |> Event.toResult
                                |> apply state
                        )
                    |> Result.map (\state -> Expect.equal (List.sort (leavesOf 49)) (List.sort (Tree.checkedIds Ids.string state)))
                    |> resultToExpectation
        , test "a selected row out of the window gives the tab stop to the box" <|
            \_ ->
                let
                    selected =
                        Tree.setSelectedIds Ids.string [ "c99-99" ] bigOpen
                in
                Expect.all
                    [ \_ ->
                        render [ window ] selected big
                            |> boxHasStop
                            |> Expect.equal True
                    , \_ ->
                        scrollTo [ window ] (placeTop 10099) big selected
                            |> Result.map
                                (\state ->
                                    render [ window ] state big
                                        |> Query.find [ Selector.id (itemId "c99-99") ]
                                        |> Query.has [ Selector.attribute (Attr.tabindex 0) ]
                                )
                            |> resultToExpectation
                    , \_ ->
                        scrollTo [ window ] (placeTop 10099) big selected
                            |> Result.map
                                (\state ->
                                    render [ window ] state big
                                        |> boxHasStop
                                        |> Expect.equal False
                                )
                            |> resultToExpectation
                    ]
                    ()
        , test "with nothing selected the first row has the tab stop" <|
            \_ ->
                render [ window ] bigOpen big
                    |> Query.find [ Selector.id (itemId "r0") ]
                    |> Query.has [ Selector.attribute (Attr.tabindex 0) ]
        , test "an open branch that loads has a status row and the live region says so" <|
            \_ ->
                let
                    nodes =
                        [ Tree.leaf Ids.string "a" "Alpha"
                        , Tree.lazy Ids.string "b" "Bravo" Remote.Loading
                        , Tree.leaf Ids.string "c" "Charlie"
                        ]

                    view =
                        render [ window ] (Tree.expand Ids.string "b" start) nodes
                in
                Expect.all
                    [ \_ ->
                        view
                            |> Query.children [ Selector.class "klar-tree-wrap" ]
                            |> Query.first
                            |> Query.children [ role "status" ]
                            |> Query.first
                            |> Query.has [ Selector.text "Loading Bravo ..." ]
                    , \_ -> view |> Query.findAll [ Selector.class "klar-tree__status" ] |> Query.count (Expect.equal 1)
                    , \_ -> view |> treeItems |> Query.count (Expect.equal 3)
                    ]
                    ()
        ]
