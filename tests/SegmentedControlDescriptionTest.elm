module SegmentedControlDescriptionTest exposing (suite)

{-| `SegmentedControl.withDescription` says why a segment cannot be chosen: the
native tooltip, and a hidden text that the radio button names with `aria-describedby`.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Icon as Icon
import Klar.SegmentedControl as SegmentedControl
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


control : Html ()
control =
    SegmentedControl.view
        [ SegmentedControl.label "Compare with"
        , SegmentedControl.id "compare"
        , SegmentedControl.options
            [ SegmentedControl.option "none" "Nothing"
            , SegmentedControl.option "budget" "Budget"
                |> SegmentedControl.withDescription "Needs whole months"
                |> SegmentedControl.disabledOption
            ]
        , SegmentedControl.selected "none"
        , SegmentedControl.onChange (always ())
        ]


suite : Test
suite =
    describe "Klar.SegmentedControl withDescription"
        [ test "the disabled segment's radio button is described by the reason" <|
            \_ ->
                control
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "compare-1" ]
                    |> Query.has
                        [ Selector.disabled True
                        , Selector.attribute (Attr.attribute "aria-describedby" "compare-option-1-description")
                        ]
        , test "the reason is in the page, hidden, outside the segment's label" <|
            \_ ->
                control
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id "compare-option-1-description" ]
                            >> Query.has [ Selector.text "Needs whole months", Selector.attribute (Attr.hidden True) ]
                        , Query.find [ Selector.id "compare-option-1" ]
                            >> Query.findAll [ Selector.id "compare-option-1-description" ]
                            >> Query.count (Expect.equal 0)
                        ]
        , test "the tooltip gives the label and the reason" <|
            \_ ->
                control
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "compare-option-1" ]
                    |> Query.findAll [ Selector.attribute (Attr.title "Budget: Needs whole months") ]
                    |> Query.count (Expect.equal 1)
        , test "a disabled segment's reason is read with the group, after the hint" <|
            \_ ->
                SegmentedControl.view
                    [ SegmentedControl.label "Compare with"
                    , SegmentedControl.id "compare"
                    , SegmentedControl.hint "What the columns are compared with"
                    , SegmentedControl.options
                        [ SegmentedControl.option "none" "Nothing" |> SegmentedControl.withDescription "No comparison"
                        , SegmentedControl.option "budget" "Budget"
                            |> SegmentedControl.withDescription "Needs whole months"
                            |> SegmentedControl.disabledOption
                        ]
                    , SegmentedControl.selected "none"
                    , SegmentedControl.onChange (always ())
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.attribute (Attr.attribute "role" "radiogroup") ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-describedby" "compare-hint compare-option-1-description") ]
        , test "an icon-only segment's tooltip gives the label and the reason" <|
            \_ ->
                SegmentedControl.view
                    [ SegmentedControl.label "Layout"
                    , SegmentedControl.id "layout"
                    , SegmentedControl.options
                        [ SegmentedControl.iconOption "list" Icon.list "List"
                        , SegmentedControl.iconOption "grid" Icon.grid "Grid" |> SegmentedControl.withDescription "Too many columns" |> SegmentedControl.disabledOption
                        ]
                    , SegmentedControl.selected "list"
                    , SegmentedControl.onChange (always ())
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "layout-option-1" ]
                    |> Query.findAll [ Selector.attribute (Attr.title "Grid: Too many columns") ]
                    |> Query.count (Expect.equal 1)
        , test "a segment without a description has no aria-describedby" <|
            \_ ->
                control
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.attribute "aria-describedby" "compare-option-0-description") ]
                    |> Query.count (Expect.equal 0)
        ]
