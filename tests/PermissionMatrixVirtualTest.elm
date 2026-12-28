module PermissionMatrixVirtualTest exposing (suite)

{-| Klar.PermissionMatrix.virtual: which rows are drawn for a scroll offset, the room of
the rows that are not, the row of the tab stop kept when it is scrolled away, a key that
moves past the window, and the place of each drawn row for a screen reader.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.PermissionMatrix as PermissionMatrix exposing (Matrix)
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Klar.PermissionMatrix.virtual"
        [ windowTests
        , stopTests
        , keyTests
        , countTests
        , plainTests
        , longTests
        ]



-- THE DATA OF THE TESTS


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | Changed (List (PermissionMatrix.Change Int Int))


{-| 200 permissions (no groups, so row n of the body is permission n + 1) and 5 roles; a
cell is granted when the role and the permission add up to an even number.
-}
bigMatrix : Matrix Int Int
bigMatrix =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r)) (List.range 1 5)
        , roleKey = String.fromInt
        , permissions = List.map (\p -> PermissionMatrix.permission p ("Permission " ++ String.fromInt p)) (List.range 1 200)
        , permissionKey = String.fromInt
        , cell = cellOf
        }


cellOf : Int -> Int -> PermissionMatrix.Cell
cellOf r p =
    PermissionMatrix.direct (PermissionMatrix.fromBool (modBy 2 (r + p) == 0))


{-| 40 pixels a row in a box of 440: the header row takes one, so ten rows are in view, and
with the overscan and the chunks of the window the first 16 rows are drawn at the top.
-}
virtual : PermissionMatrix.Attribute Int Int Msg
virtual =
    PermissionMatrix.virtual { rowHeight = 40, height = 440 }


attributes : List (PermissionMatrix.Attribute Int Int Msg)
attributes =
    [ PermissionMatrix.onChange Changed, virtual ]


start : PermissionMatrix.State
start =
    PermissionMatrix.init "big"


viewAt : PermissionMatrix.State -> Html Msg
viewAt current =
    PermissionMatrix.view MatrixMsg attributes current bigMatrix



-- EVENTS


theScroll : List Selector
theScroll =
    [ Selector.class "klar-permissions__scroll" ]


through : ( String, Encode.Value ) -> PermissionMatrix.State -> PermissionMatrix.State
through event current =
    case H.sends theScroll event (viewAt current) of
        Ok (MatrixMsg inner) ->
            Tuple.first (PermissionMatrix.update inner current)

        _ ->
            current


scrolledTo : Float -> ( String, Encode.Value )
scrolledTo offset =
    ( "scroll", Encode.object [ ( "target", Encode.object [ ( "scrollTop", Encode.float offset ) ] ) ] )


targetAt : Int -> Int -> ( String, Encode.Value )
targetAt row column =
    ( "target"
    , Encode.object
        [ ( "dataset"
          , Encode.object
                [ ( "r", Encode.string (String.fromInt row) )
                , ( "c", Encode.string (String.fromInt column) )
                ]
          )
        ]
    )


focusIn : Int -> Int -> ( String, Encode.Value )
focusIn row column =
    ( "focusin", Encode.object [ targetAt row column ] )


keyDown : String -> Bool -> Int -> Int -> ( String, Encode.Value )
keyDown key ctrl row column =
    ( "keydown"
    , Encode.object
        [ ( "key", Encode.string key )
        , ( "ctrlKey", Encode.bool ctrl )
        , ( "metaKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , targetAt row column
        ]
    )



-- QUERIES


{-| How many rows of the body are drawn: every row of the grid but the header row.
-}
bodyRowCount : Int -> Html Msg -> Expect.Expectation
bodyRowCount n html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag "table" ]
        |> Query.findAll [ H.attr "role" "row" ]
        |> Query.count (Expect.equal (n + 1))


{-| The element of the body at this place (from 0), drawn or empty.
-}
elementAt : Int -> Html Msg -> Query.Single Msg
elementAt index html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag "tbody" ]
        |> Query.children [ Selector.tag "tr" ]
        |> Query.index index


{-| The row with this `aria-rowindex`: 1 is the header, 2 the first row of the body.
-}
rowAt : Int -> List Selector
rowAt index =
    [ H.attr "role" "row", H.attr "aria-rowindex" (String.fromInt index) ]


{-| Exactly this many rows of the body are empty (not drawn).
-}
emptyRows : Int -> Html Msg -> Expect.Expectation
emptyRows n =
    H.count n [ Selector.class "klar-permissions__spacer", H.attr "aria-hidden" "true" ]


theStop : Html Msg -> Query.Single Msg
theStop html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag "table" ]
        |> Query.find [ Selector.attribute (Attr.tabindex 0) ]



-- THE WINDOW


windowTests : Test
windowTests =
    describe "the window"
        [ test "at the top the first 16 rows are drawn, and the other 184 are empty rows" <|
            \_ ->
                viewAt start
                    |> Expect.all
                        [ bodyRowCount 16
                        , H.has (rowAt 2)
                        , H.has (rowAt 17)
                        , H.none (rowAt 18)
                        , emptyRows 184
                        ]
        , test "the grid says how many rows it has in all, not how many are drawn" <|
            \_ ->
                viewAt start
                    |> H.inside [ Selector.tag "table" ] [ H.attr "aria-rowcount" "201", H.attr "aria-colcount" "6" ]
        , test "the header row is row 1 and is drawn wherever the rows are scrolled" <|
            \_ ->
                viewAt (start |> through (scrolledTo 4000))
                    |> H.has [ Selector.tag "thead", Selector.containing (rowAt 1) ]
        , test "scrolled to row 100, the rows around it are drawn, with the room of the rows above and below" <|
            \_ ->
                -- the window starts at a chunk of 16 rows, 4 rows of overscan above row 100: row
                -- 96; the first row holds the tab stop (no cell has had the focus), so it stays
                viewAt (start |> through (scrolledTo 4000))
                    |> Expect.all
                        [ H.has (rowAt 2)
                        , H.none (rowAt 3)
                        , H.none (rowAt 97)
                        , H.has (rowAt 98)
                        , H.has (rowAt 102)
                        , H.has (rowAt 129)
                        , H.none (rowAt 130)
                        , emptyRows 167
                        , bodyRowCount 33
                        ]
        , test "at the end the last rows are drawn" <|
            \_ ->
                viewAt (start |> through (scrolledTo 1000000))
                    |> Expect.all
                        [ H.has (rowAt 201)
                        , H.has (rowAt 180)
                        , H.none (rowAt 150)
                        ]
        , test "every row of the body keeps its element in its place, drawn or not, however the rows are scrolled" <|
            \_ ->
                Expect.all
                    [ \_ -> viewAt (start |> through (focusIn 50 2)) |> elementAt 49 |> Query.has [ H.attr "aria-rowindex" "51" ]
                    , \_ -> viewAt (start |> through (focusIn 50 2) |> through (scrolledTo 1800)) |> elementAt 49 |> Query.has [ H.attr "aria-rowindex" "51" ]
                    , \_ -> viewAt (start |> through (focusIn 50 2) |> through (scrolledTo 6000)) |> elementAt 49 |> Query.has [ H.attr "aria-rowindex" "51" ]
                    , \_ -> viewAt (start |> through (scrolledTo 6000)) |> elementAt 49 |> Query.has [ Selector.class "klar-permissions__spacer" ]
                    , \_ ->
                        viewAt (start |> through (scrolledTo 6000))
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "tbody" ]
                            |> Query.children [ Selector.tag "tr" ]
                            |> Query.count (Expect.equal 200)
                    ]
                    ()
        , test "the box has the height given and the rows the height of a row" <|
            \_ ->
                viewAt start
                    |> H.has
                        [ Selector.class "klar-permissions__scroll--virtual"
                        , Selector.id "big-scroll"
                        , H.attr "style" "--klar-pm-cols:5;height:440px;--_row-h:40px"
                        ]
        , test "group rows are rows of the window like the others" <|
            \_ ->
                PermissionMatrix.view MatrixMsg attributes start groupedMatrix
                    |> Expect.all
                        [ H.has [ H.attr "aria-rowindex" "2", Selector.class "klar-permissions__row--group" ]
                        , H.has [ H.attr "aria-rowindex" "13", Selector.class "klar-permissions__row--group" ]
                        , bodyRowCount 16
                        ]
        ]


{-| 100 permissions in groups of 10: a group row, then its ten permissions.
-}
groupedMatrix : Matrix Int Int
groupedMatrix =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r)) (List.range 1 5)
        , roleKey = String.fromInt
        , permissions =
            List.map
                (\p ->
                    PermissionMatrix.permission p ("Permission " ++ String.fromInt p)
                        |> PermissionMatrix.inGroup ("Group " ++ String.fromInt (p // 10))
                )
                (List.range 0 99)
        , permissionKey = String.fromInt
        , cell = cellOf
        }



-- THE TAB STOP


stopTests : Test
stopTests =
    describe "the row of the tab stop"
        [ test "stays drawn when it is scrolled out of the window, so it keeps the focus" <|
            \_ ->
                viewAt (start |> through (focusIn 1 2) |> through (scrolledTo 4000))
                    |> Expect.all
                        [ H.has (rowAt 2)
                        , theStop >> Query.has [ Selector.id "big/p1/r2" ]
                        , emptyRows 167
                        , H.none (rowAt 3)
                        ]
        , test "a row below the window is kept too" <|
            \_ ->
                viewAt (start |> through (scrolledTo 4000) |> through (focusIn 100 1) |> through (scrolledTo 0))
                    |> Expect.all
                        [ H.has (rowAt 101)
                        , theStop >> Query.has [ Selector.id "big/p100/r1" ]
                        , emptyRows 183
                        , bodyRowCount 17
                        ]
        ]



-- KEYS


keyTests : Test
keyTests =
    describe "keys past the window"
        [ test "ArrowDown from the last drawn row scrolls the next row into the window and moves the stop to it" <|
            \_ ->
                viewAt (start |> through (focusIn 16 1) |> through (keyDown "ArrowDown" False 16 1))
                    |> Expect.all
                        [ theStop >> Query.has [ Selector.id "big/p17/r1" ]
                        , H.has (rowAt 18)
                        ]
        , test "Ctrl+End goes to the last row, which is drawn, and the top rows are not" <|
            \_ ->
                viewAt (start |> through (focusIn 1 1) |> through (keyDown "End" True 1 1))
                    |> Expect.all
                        [ theStop >> Query.has [ Selector.id "big/p200/r5" ]
                        , H.has (rowAt 201)
                        , H.none (rowAt 3)
                        ]
        , test "PageDown moves ten rows and keeps the row in view" <|
            \_ ->
                viewAt (start |> through (focusIn 10 1) |> through (keyDown "PageDown" False 10 1))
                    |> Expect.all
                        [ theStop >> Query.has [ Selector.id "big/p20/r1" ]
                        , H.has (rowAt 21)
                        ]
        , test "Ctrl+Home from the end goes back to the header row" <|
            \_ ->
                viewAt (start |> through (focusIn 1 1) |> through (keyDown "End" True 1 1) |> through (keyDown "Home" True 200 5))
                    |> theStop
                    |> Query.has [ Selector.id "big/h/r1" ]
        ]



-- WHAT NEEDS EVERY CELL


countTests : Test
countTests =
    describe "counts over every cell, drawn or not"
        [ test "the number of unsaved changes counts cells that are not drawn" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    (PermissionMatrix.saved
                        (\r p ->
                            if p == 150 && r == 1 then
                                PermissionMatrix.direct (PermissionMatrix.fromBool (modBy 2 (r + p) /= 0))

                            else
                                cellOf r p
                        )
                        :: attributes
                    )
                    start
                    bigMatrix
                    |> H.has [ Selector.text "1 unsaved change" ]
        , test "the checkbox of a role counts every row: half of them are granted" <|
            \_ ->
                viewAt start
                    |> H.has
                        [ Selector.class "klar-check--indeterminate"
                        , Selector.containing [ Selector.tag "input", H.attr "aria-label" "Grant all permissions for Role 1" ]
                        ]
        , test "a click on the checkbox of a role changes the rows that are not drawn too" <|
            \_ ->
                case
                    viewAt start
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "input", H.attr "aria-label" "Grant all permissions for Role 1" ]
                        |> Event.simulate (Event.check True)
                        |> Event.toResult
                of
                    Ok (Changed changes) ->
                        List.length changes |> Expect.equal 100

                    _ ->
                        Expect.fail "no change"
        ]



-- WITHOUT virtual


plainTests : Test
plainTests =
    describe "without virtual"
        [ test "every row is drawn, each with its place, and there is no empty row" <|
            \_ ->
                PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange Changed ] start bigMatrix
                    |> Expect.all
                        [ bodyRowCount 200
                        , H.has (rowAt 1)
                        , H.has (rowAt 201)
                        , H.none [ Selector.class "klar-permissions__spacer" ]
                        , H.none [ Selector.class "klar-permissions__scroll--virtual" ]
                        ]
        , test "a scroll sends nothing" <|
            \_ ->
                PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange Changed ] start bigMatrix
                    |> H.sends theScroll (scrolledTo 400)
                    |> Expect.err
        ]



-- A LONG LIST


{-| 10 000 permissions: the grid keeps the first 500 (the cap of the layout), and a scroll
draws a window of them, however many permissions there are.
-}
longMatrix : Matrix Int Int
longMatrix =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r)) (List.range 1 2)
        , roleKey = String.fromInt
        , permissions = List.map (\p -> PermissionMatrix.permission p ("Permission " ++ String.fromInt p)) (List.range 1 10000)
        , permissionKey = String.fromInt
        , cell = cellOf
        }


longAt : PermissionMatrix.State -> Html Msg
longAt current =
    PermissionMatrix.view MatrixMsg attributes current longMatrix


longTests : Test
longTests =
    describe "10 000 permissions"
        [ test "at the top 16 rows are drawn and the rest of the 500 kept rows are empty" <|
            \_ ->
                longAt start
                    |> Expect.all
                        [ bodyRowCount 16
                        , H.has (rowAt 17)
                        , H.none (rowAt 18)
                        , emptyRows 484
                        , H.inside [ Selector.tag "table" ] [ H.attr "aria-rowcount" "501" ]
                        ]
        , test "scrolled to row 100 the window is rows 97 to 129, plus the row of the tab stop" <|
            \_ ->
                longAt (start |> through (scrolledTo 4000))
                    |> Expect.all
                        [ bodyRowCount 33
                        , H.has (rowAt 2)
                        , H.none (rowAt 3)
                        , H.none (rowAt 97)
                        , H.has (rowAt 98)
                        , H.has (rowAt 129)
                        , H.none (rowAt 130)
                        , emptyRows 467
                        ]
        , test "scrolled to the end the last of the 500 rows is drawn, and the rows are in their places" <|
            \_ ->
                longAt (start |> through (scrolledTo 1000000))
                    |> Expect.all
                        [ H.has (rowAt 501)
                        , H.none (rowAt 400)
                        , \html -> elementAt 99 html |> Query.has [ Selector.class "klar-permissions__spacer" ]
                        , \html -> elementAt 499 html |> Query.has [ H.attr "aria-rowindex" "501" ]
                        ]
        ]
