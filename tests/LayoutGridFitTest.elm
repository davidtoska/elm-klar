module LayoutGridFitTest exposing (suite)

{-| A `Layout.grid` with both `columns` and `minColumn` has at most that many columns,
each at least that wide, and a `columnSpan` inside it never takes more columns than
there are (HANDOFF B25, Pulse S19: a `columnSpan 2` child in a phone-wide grid).
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar
import Klar.Layout as Layout
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


attr : String -> String -> Selector
attr name value =
    Selector.attribute (Attr.attribute name value)


suite : Test
suite =
    describe "Layout.grid with columns and minColumn"
        [ test "writes an auto-fill template capped at the columns, with the minimum and the count for its children" <|
            \_ ->
                Layout.grid [ Layout.columns 3, Layout.minColumn 320 ] []
                    |> Query.fromHtml
                    |> Query.has
                        [ Selector.classes [ "klar-grid", "klar-grid--fit" ]
                        , attr "style"
                            ("--klar-grid-template:repeat(auto-fill, minmax(min(100%, max(320px, (100% - 2 * var(--klar-gap)) / 3)), 1fr))"
                                ++ ";--klar-fit-min:320px;--klar-fit-cols:3;--klar-gap:var(--klar-space-3)"
                            )
                        ]
        , test "the order of the attributes does not matter, and minColumn is clamped" <|
            \_ ->
                Layout.grid [ Layout.minColumn 4, Layout.columns 2 ] []
                    |> Query.fromHtml
                    |> Query.has
                        [ Selector.class "klar-grid--fit"
                        , attr "style"
                            ("--klar-grid-template:repeat(auto-fill, minmax(min(100%, max(16px, (100% - 1 * var(--klar-gap)) / 2)), 1fr))"
                                ++ ";--klar-fit-min:16px;--klar-fit-cols:2;--klar-gap:var(--klar-space-3)"
                            )
                        ]
        , test "it has no fixed span limit of its own (the stylesheet counts the columns)" <|
            \_ ->
                Layout.grid [ Layout.columns 3, Layout.minColumn 320 ] []
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.class "klar-grid--cols-3" ]
        , test "one column with minColumn stays a plain single column" <|
            \_ ->
                Layout.grid [ Layout.columns 1, Layout.minColumn 320 ] []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-grid--cols-1", attr "style" "--klar-grid-template:repeat(1, minmax(0, 1fr));--klar-gap:var(--klar-space-3)" ]
                        , Query.hasNot [ Selector.class "klar-grid--fit" ]
                        ]
        , test "columns alone and minColumn alone are unchanged" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Layout.grid [ Layout.columns 3 ] []
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-grid--cols-3", attr "style" "--klar-grid-template:repeat(3, minmax(0, 1fr));--klar-gap:var(--klar-space-3)" ]
                    , \_ ->
                        Layout.grid [ Layout.minColumn 320 ] []
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.class "klar-grid--fit" ]
                    ]
                    ()
        , test "a spanned child keeps its span; the grid's count bounds it" <|
            \_ ->
                Layout.grid [ Layout.columns 3, Layout.minColumn 320 ]
                    [ Layout.stack [ Layout.columnSpan 2 ] [ Html.text "main" ]
                    , Html.text "side"
                    ]
                    |> Query.fromHtml
                    |> Query.children [ Selector.class "klar-span" ]
                    |> Query.first
                    |> Query.has [ attr "style" "--klar-gap:var(--klar-space-3);--klar-span:2" ]
        , test "the stylesheet makes the grid a size container and counts its columns for the children" <|
            \_ ->
                Expect.all
                    [ \css -> String.contains ".klar-grid--fit{container-type: inline-size" css |> Expect.equal True
                    , \css -> String.contains ".klar-grid--fit > *{--klar-span-max: clamp(1," css |> Expect.equal True
                    ]
                    Klar.css
        ]
