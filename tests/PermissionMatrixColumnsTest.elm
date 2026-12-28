module PermissionMatrixColumnsTest exposing (suite)

{-| Klar.PermissionMatrix with many roles: only the role columns in view (and a few on each
side) are drawn, every column keeps an element in its place, every drawn cell says its
column (`aria-colindex`), the keys reach columns that are not drawn, and what counts every
cell does not depend on the window.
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
    describe "Klar.PermissionMatrix with many role columns"
        [ windowTests
        , ariaTests
        , keyTests
        , scrollTests
        , countTests
        , narrowTests
        ]



-- THE DATA OF THE TESTS


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | Changed (List (PermissionMatrix.Change Int Int))


{-| 200 roles and 20 permissions; permissions 1 to 10 are in the group "Orders". A cell is
granted when the role and the permission add up to an even number.
-}
wideMatrix : Matrix Int Int
wideMatrix =
    wideWith 200


wideWith : Int -> Matrix Int Int
wideWith roles =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r)) (List.range 1 roles)
        , roleKey = String.fromInt
        , permissions =
            List.map
                (\p ->
                    if p <= 10 then
                        PermissionMatrix.permission p ("Permission " ++ String.fromInt p) |> PermissionMatrix.inGroup "Orders"

                    else
                        PermissionMatrix.permission p ("Permission " ++ String.fromInt p)
                )
                (List.range 1 20)
        , permissionKey = String.fromInt
        , cell = \r p -> PermissionMatrix.direct (PermissionMatrix.fromBool (modBy 2 (r + p) == 0))
        }


start : PermissionMatrix.State
start =
    PermissionMatrix.init "wide"


viewAt : PermissionMatrix.State -> Html Msg
viewAt current =
    PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange Changed ] current wideMatrix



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


{-| A sideways scroll as the browser reports it: the offset, the width of the box, and the
widths of the first two cells of the header row (the labels and a role).
-}
scrolledAcross : Float -> ( String, Encode.Value )
scrolledAcross offset =
    ( "scroll"
    , Encode.object
        [ ( "target"
          , Encode.object
                [ ( "scrollTop", Encode.float 0 )
                , ( "scrollLeft", Encode.float offset )
                , ( "clientWidth", Encode.int 1000 )
                , ( "firstElementChild"
                  , Encode.object
                        [ ( "tHead"
                          , Encode.object
                                [ ( "rows"
                                  , Encode.object
                                        [ ( "0"
                                          , Encode.object
                                                [ ( "cells"
                                                  , Encode.object
                                                        [ ( "0", Encode.object [ ( "offsetWidth", Encode.int 240 ) ] )
                                                        , ( "1", Encode.object [ ( "offsetWidth", Encode.int 108 ) ] )
                                                        ]
                                                  )
                                                ]
                                          )
                                        ]
                                  )
                                ]
                          )
                        ]
                  )
                ]
          )
        ]
    )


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


keyDown : String -> Int -> Int -> ( String, Encode.Value )
keyDown key row column =
    ( "keydown"
    , Encode.object
        [ ( "key", Encode.string key )
        , ( "ctrlKey", Encode.bool False )
        , ( "metaKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , targetAt row column
        ]
    )



-- QUERIES


{-| The cell of a permission and a role, by its DOM id.
-}
cellOf : Int -> Int -> List Selector
cellOf p r =
    [ Selector.id ("wide/p" ++ String.fromInt p ++ "/r" ++ String.fromInt r) ]


theStop : Html Msg -> Query.Single Msg
theStop html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag "table" ]
        |> Query.find [ Selector.attribute (Attr.tabindex 0) ]


{-| The cells of a row of the grid, drawn or empty, by its `aria-rowindex`.
-}
cellsOfRow : Int -> Html Msg -> Query.Multiple Msg
cellsOfRow index html =
    html
        |> Query.fromHtml
        |> Query.find [ H.attr "role" "row", H.attr "aria-rowindex" (String.fromInt index) ]
        |> Query.children []


blank : List Selector
blank =
    [ H.attr "aria-hidden" "true", Selector.class "klar-permissions__cell" ]



-- THE WINDOW


windowTests : Test
windowTests =
    describe "the window of columns"
        [ test "before the box is measured the first 45 role columns are drawn (25 in a 2560 pixel box, a chunk of 16 and 4 more), the others are empty" <|
            \_ ->
                viewAt start
                    |> Expect.all
                        [ H.has (cellOf 1 1)
                        , H.has (cellOf 1 45)
                        , H.none (cellOf 1 46)
                        , H.none (cellOf 1 200)
                        , H.count (21 * 155) blank
                        ]
        , test "every row keeps one element per column, drawn or not: the header, a group row and a permission row" <|
            \_ ->
                viewAt start
                    |> Expect.all
                        [ cellsOfRow 1 >> Query.count (Expect.equal 201)
                        , cellsOfRow 2 >> Query.count (Expect.equal 201)
                        , cellsOfRow 3 >> Query.count (Expect.equal 201)
                        , cellsOfRow 13 >> Query.count (Expect.equal 201)
                        ]
        , test "the header of a column that is not drawn is an empty sticky header, hidden from screen readers" <|
            \_ ->
                viewAt start
                    |> cellsOfRow 1
                    |> Query.index 100
                    |> Query.has [ Selector.tag "th", Selector.class "klar-permissions__th--role", H.attr "aria-hidden" "true" ]
        , test "the group row draws the summaries of the drawn columns only" <|
            \_ ->
                viewAt start
                    |> Expect.all
                        [ H.has [ H.attr "aria-label" "Orders, Role 45: 5 of 10 granted" ]
                        , H.none [ H.attr "aria-label" "Orders, Role 46: 5 of 10 granted" ]
                        ]
        ]



-- ARIA


ariaTests : Test
ariaTests =
    describe "the place of each drawn cell"
        [ test "the grid says how many columns it has in all, not how many are drawn" <|
            \_ ->
                viewAt start
                    |> H.inside [ Selector.tag "table" ] [ H.attr "aria-colcount" "201", H.attr "aria-rowcount" "22" ]
        , test "every drawn cell says its column: the labels are column 1, role n is column n + 1" <|
            \_ ->
                viewAt start
                    |> Expect.all
                        [ H.inside (cellOf 1 1) [ H.attr "aria-colindex" "2" ]
                        , H.inside (cellOf 1 40) [ H.attr "aria-colindex" "41" ]
                        , H.count 1 [ H.attr "role" "columnheader", H.attr "aria-colindex" "8", H.attr "aria-label" "Role 7" ]
                        , H.count 1 [ H.attr "role" "rowheader", H.attr "aria-colindex" "1", H.attr "aria-label" "Permission 1" ]
                        , H.inside [ Selector.id "wide/gOrders/r3" ] [ H.attr "aria-colindex" "4" ]
                        , H.inside [ Selector.id "wide/gOrders/l" ] [ H.attr "aria-colindex" "1" ]
                        , H.count 1 [ Selector.class "klar-permissions__th--corner", H.attr "aria-colindex" "1" ]
                        ]
        , test "a column far to the right says its own column once it is drawn" <|
            \_ ->
                viewAt (start |> through (focusIn 2 1) |> through (keyDown "End" 2 1))
                    |> H.inside (cellOf 1 200) [ H.attr "aria-colindex" "201", H.attr "aria-label" "Role 200, Permission 1, denied" ]
        ]



-- KEYS


keyTests : Test
keyTests =
    describe "keys across columns that are not drawn"
        [ test "End goes to the last role, which is drawn with the columns before it, and the first columns are not" <|
            \_ ->
                viewAt (start |> through (focusIn 2 1) |> through (keyDown "End" 2 1))
                    |> Expect.all
                        [ theStop >> Query.has (cellOf 1 200)
                        , H.has (cellOf 1 173)
                        , H.has (cellOf 5 185)
                        , H.none (cellOf 1 1)
                        , H.none (cellOf 1 172)
                        ]
        , test "ArrowRight from the last drawn column draws the next one and moves the stop to it" <|
            \_ ->
                viewAt (start |> through (focusIn 2 45) |> through (keyDown "ArrowRight" 2 45))
                    |> Expect.all
                        [ theStop >> Query.has (cellOf 1 46)
                        , H.has (cellOf 1 61)
                        , H.none (cellOf 1 62)
                        , H.has (cellOf 1 13)
                        , H.none (cellOf 1 12)
                        ]
        , test "Home from the last role goes to the label (sticky, so the columns in view stay), and ArrowRight then draws the first role again" <|
            \_ ->
                let
                    home =
                        start |> through (focusIn 2 1) |> through (keyDown "End" 2 1) |> through (keyDown "Home" 2 200)

                    back =
                        home |> through (keyDown "ArrowRight" 2 0)
                in
                Expect.all
                    [ \_ -> viewAt home |> theStop |> Query.has [ Selector.id "wide/p1/l" ]
                    , \_ -> viewAt home |> H.has (cellOf 1 200)
                    , \_ -> viewAt back |> theStop |> Query.has (cellOf 1 1)
                    , \_ -> viewAt back |> H.none (cellOf 1 200)
                    ]
                    ()
        , test "the column of the stop stays drawn when it is scrolled out of the window, also in the header row" <|
            \_ ->
                viewAt (start |> through (focusIn 0 3) |> through (scrolledAcross 10800))
                    |> Expect.all
                        [ theStop >> Query.has [ Selector.id "wide/h/r3" ]
                        , H.has (cellOf 1 3)
                        , H.none (cellOf 1 4)
                        ]
        , test "a key on a cell far to the right moves the stop down in the same column" <|
            \_ ->
                viewAt (start |> through (focusIn 2 1) |> through (keyDown "End" 2 1) |> through (keyDown "ArrowDown" 2 200))
                    |> theStop
                    |> Query.has (cellOf 2 200)
        ]



-- SCROLL


scrollTests : Test
scrollTests =
    describe "scrolling sideways"
        [ test "scrolled to role 101 in a box of 1000 pixels, the roles 93 to 125 are drawn (the chunk of 16 from role 97, the 9 columns in view, 4 more on each side), and the stop" <|
            \_ ->
                viewAt (start |> through (scrolledAcross 10800))
                    |> Expect.all
                        [ H.has (cellOf 1 93)
                        , H.has (cellOf 1 125)
                        , H.none (cellOf 1 92)
                        , H.none (cellOf 1 126)
                        , H.has (cellOf 1 1)
                        , H.has [ Selector.id "wide/h/r100" ]
                        ]
        , test "a scroll that keeps the same columns drawn sends nothing, once the box is measured" <|
            \_ ->
                viewAt (start |> through (scrolledAcross 10800))
                    |> H.sends theScroll (scrolledAcross 10830)
                    |> Expect.err
        , test "the first scroll is sent, to measure the box" <|
            \_ ->
                case viewAt start |> H.sends theScroll (scrolledAcross 0) of
                    Ok (MatrixMsg _) ->
                        Expect.pass

                    _ ->
                        Expect.fail "the first scroll was not sent"
        ]



-- WHAT NEEDS EVERY CELL


countTests : Test
countTests =
    describe "counts over every column, drawn or not"
        [ test "the checkbox of a row counts every role: half of them are granted" <|
            \_ ->
                viewAt start
                    |> H.has
                        [ Selector.class "klar-check--indeterminate"
                        , Selector.containing [ Selector.tag "input", H.attr "aria-label" "Grant Permission 1 to all roles" ]
                        ]
        , test "a click on the checkbox of a row changes the columns that are not drawn too" <|
            \_ ->
                case
                    viewAt start
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "input", H.attr "aria-label" "Grant Permission 1 to all roles" ]
                        |> Event.simulate (Event.check True)
                        |> Event.toResult
                of
                    Ok (Changed changes) ->
                        List.length changes |> Expect.equal 100

                    _ ->
                        Expect.fail "no change"
        , test "the header of a role far to the right counts every permission once it is drawn" <|
            \_ ->
                viewAt (start |> through (focusIn 2 1) |> through (keyDown "End" 2 1))
                    |> H.has
                        [ Selector.class "klar-check--indeterminate"
                        , Selector.containing [ Selector.tag "input", H.attr "aria-label" "Grant all permissions for Role 200" ]
                        ]
        ]



-- NOT WIDE


narrowTests : Test
narrowTests =
    describe "48 roles or fewer"
        [ test "every column is drawn and there is no empty cell" <|
            \_ ->
                PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange Changed ] start (wideWith 48)
                    |> Expect.all
                        [ H.has [ Selector.id "wide/p1/r48" ]
                        , H.none blank
                        ]
        , test "a scroll sends nothing" <|
            \_ ->
                PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange Changed ] start (wideWith 48)
                    |> H.sends theScroll (scrolledAcross 400)
                    |> Expect.err
        ]
