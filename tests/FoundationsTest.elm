module FoundationsTest exposing (suite)

{-| The markup of the foundations: `Klar.Text`, `Klar.Layout`, `Klar.Card` and
`Klar.Icon`.
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Text as Text
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "the foundations"
        [ textTests
        , layoutTests
        , cardTests
        , iconTests
        ]


attr : String -> String -> Selector
attr name value =
    Selector.attribute (Attr.attribute name value)



-- TEXT


textTests : Test
textTests =
    describe "Klar.Text"
        [ test "the headings are h1, h2 and h3" <|
            \_ ->
                Html.div [] [ Text.title "A", Text.heading "B", Text.subheading "C" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "h1" ] >> Query.has [ Selector.text "A", Selector.class "klar-text--title" ]
                        , Query.find [ Selector.tag "h2" ] >> Query.has [ Selector.text "B", Selector.class "klar-text--heading" ]
                        , Query.find [ Selector.tag "h3" ] >> Query.has [ Selector.text "C", Selector.class "klar-text--subheading" ]
                        ]
        , test "headingAt draws the element of the level, with the look of its kind" <|
            \_ ->
                Html.div [] [ Text.headingAt 4 "Lines", Text.headingAt 1 "Page", Text.headingAt 2 "Part" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "h4" ] >> Query.has [ Selector.text "Lines", Selector.class "klar-text--subheading" ]
                        , Query.find [ Selector.tag "h1" ] >> Query.has [ Selector.class "klar-text--title" ]
                        , Query.find [ Selector.tag "h2" ] >> Query.has [ Selector.class "klar-text--heading" ]
                        ]
        , test "a level outside 1 to 6 counts as the nearest" <|
            \_ ->
                Html.div [] [ Text.headingAt 0 "Low", Text.headingAt 9 "Deep" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "h1" ] >> Query.has [ Selector.text "Low" ]
                        , Query.find [ Selector.tag "h6" ] >> Query.has [ Selector.text "Deep" ]
                        ]
        , test "truncated text keeps the whole text, and shows it as the tooltip" <|
            \_ ->
                Text.truncated "Nordic Office Supplies AS"
                    |> Query.fromHtml
                    |> Query.has
                        [ Selector.tag "span"
                        , Selector.class "klar-text--truncated"
                        , attr "title" "Nordic Office Supplies AS"
                        , Selector.text "Nordic Office Supplies AS"
                        ]
        , test "the inline functions are spans, strong and code; the blocks are p, div and pre" <|
            \_ ->
                Html.div []
                    [ Text.secondary "s", Text.muted "m", Text.caption "c", Text.mono "o", Text.figure "1", Text.strong "b", Text.code "x", Text.paragraph "p", Text.lead "l", Text.overline "v" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "span" ] >> Query.count (Expect.equal 5)
                        , Query.findAll [ Selector.tag "strong" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.tag "code" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ Selector.tag "p" ] >> Query.count (Expect.equal 2)
                        ]
        , test "a code block can take the focus, so that it can be scrolled with the keyboard" <|
            \_ ->
                Text.codeBlock "x = 1"
                    |> Query.fromHtml
                    |> Query.has [ Selector.tag "pre", Selector.attribute (Attr.tabindex 0), Selector.text "x = 1" ]
        , test "a figure has tabular digits, so that a number that changes does not move" <|
            \_ ->
                Klar.css
                    |> String.split ".klar-text--figure {"
                    |> List.drop 1
                    |> List.head
                    |> Maybe.andThen (String.split "}" >> List.head)
                    |> Maybe.map (String.contains "font-variant-numeric: tabular-nums;")
                    |> Expect.equal (Just True)
        ]



-- LAYOUT


layoutTests : Test
layoutTests =
    let
        gapOf n =
            Layout.stack [ Layout.gap n ] []
                |> Query.fromHtml
    in
    describe "Klar.Layout"
        [ test "a gap is a step of the scale: 7, 9 and 11 go down one step, above 12 is 12, below 1 is none" <|
            \_ ->
                Expect.all
                    (List.map
                        (\( n, value ) -> \_ -> gapOf n |> Query.has [ attr "style" ("--klar-gap:" ++ value) ])
                        [ ( -1, "0px" )
                        , ( 0, "0px" )
                        , ( 1, "var(--klar-space-1)" )
                        , ( 7, "var(--klar-space-6)" )
                        , ( 9, "var(--klar-space-8)" )
                        , ( 11, "var(--klar-space-10)" )
                        , ( 12, "var(--klar-space-12)" )
                        , ( 13, "var(--klar-space-12)" )
                        , ( 100, "var(--klar-space-12)" )
                        ]
                    )
                    ()
        , test "a layout can carry an id" <|
            \_ ->
                Layout.stack [ Layout.id "orders-panel" ] []
                    |> Query.fromHtml
                    |> Query.has [ Selector.id "orders-panel" ]
        , test "a name for a screen reader makes the layout a named region" <|
            \_ ->
                Layout.stack [ Layout.ariaLabel "Recent orders" ] []
                    |> Query.fromHtml
                    |> Query.has [ attr "role" "region", attr "aria-label" "Recent orders" ]
        , test "an empty name is no name and no region" <|
            \_ ->
                Layout.stack [ Layout.ariaLabel "" ] []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ attr "role" "region" ]
                        , Query.hasNot [ attr "aria-label" "" ]
                        ]
        , test "scroll makes a scroll area that takes the focus, with no height limit of its own" <|
            \_ ->
                Layout.stack [ Layout.scroll, Layout.fillRest ] []
                    |> Query.fromHtml
                    |> Query.has
                        [ Selector.classes [ "klar-scroll", "klar-fill-rest" ]
                        , Selector.attribute (Attr.tabindex 0)
                        , attr "style" "--klar-gap:var(--klar-space-3);--klar-max-h:none"
                        ]
        , test "a layout that does not scroll is not a tab stop" <|
            \_ ->
                Layout.stack [] []
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.attribute (Attr.tabindex 0) ]
        , test "maxHeight scrolls by itself and sets its limit" <|
            \_ ->
                Layout.stack [ Layout.maxHeight 320 ] []
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-scroll", attr "style" "--klar-gap:var(--klar-space-3);--klar-max-h:320px" ]
        , test "a container with fillRest hands the height on" <|
            \_ ->
                Layout.container [ Layout.fillRest ] [ Layout.stack [ Layout.fillRest ] [] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.classes [ "klar-container", "klar-fill-rest" ] ]
        , test "on paper a scroll area shows all of its content, and a card is not cut in two" <|
            \_ ->
                Expect.all
                    [ \css -> String.contains "@media print {\n  .klar-scroll { max-height: none; overflow: visible; }" css |> Expect.equal True
                    , \css -> String.contains "  .klar-card { break-inside: avoid; }" css |> Expect.equal True
                    ]
                    Klar.css
        , test "the stylesheet makes a container with fillRest a flex column" <|
            \_ ->
                Expect.equal True (String.contains ".klar-container.klar-fill-rest { display: flex; flex-direction: column; }" Klar.css)
        , test "columnSpan marks the element with its span, at least 1" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Layout.stack [ Layout.columnSpan 2 ] []
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-span", attr "style" "--klar-gap:var(--klar-space-3);--klar-span:2" ]
                    , \_ ->
                        Layout.stack [ Layout.columnSpan -3 ] []
                            |> Query.fromHtml
                            |> Query.has [ attr "style" "--klar-gap:var(--klar-space-3);--klar-span:1" ]
                    , \_ ->
                        Layout.stack [] []
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.class "klar-span" ]
                    ]
                    ()
        , test "a span is never more than the columns of the grid; a responsive grid has one" <|
            \_ ->
                Expect.all
                    [ \_ -> String.contains ".klar-span { grid-column: span min(var(--klar-span, 1), var(--klar-span-max, 1));" Klar.css |> Expect.equal True
                    , \_ -> String.contains ".klar-grid--cols-3 > * { --klar-span-max: 3; }" Klar.css |> Expect.equal True
                    , \_ -> String.contains ".klar-grid--cols-24 > * { --klar-span-max: 24; }" Klar.css |> Expect.equal True
                    , \_ ->
                        Layout.grid [ Layout.columns 3 ] []
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-grid--cols-3", attr "style" "--klar-grid-template:repeat(3, minmax(0, 1fr));--klar-gap:var(--klar-space-3)" ]
                    , \_ ->
                        Layout.grid [ Layout.minColumn 200 ] []
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-grid--cols-1", attr "style" "--klar-grid-template:repeat(auto-fit, minmax(min(200px, 100%), 1fr));--klar-gap:var(--klar-space-3)" ]
                    , \_ ->
                        Layout.grid [ Layout.columns 30 ] []
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-grid--cols-24" ]
                    ]
                    ()
        , test "a grid inside a grid keeps the span it is given in the outer grid" <|
            \_ ->
                -- The count of the outer grid reaches the inner one through the class of
                -- the outer grid (`.klar-grid--cols-3 > *`), and the inner grid does not
                -- write a count of its own that would hide it: its own class is for its
                -- children only.
                Layout.grid [ Layout.columns 3 ]
                    [ Layout.grid [ Layout.columnSpan 2, Layout.columns 2 ] [ Html.text "a", Html.text "b" ]
                    , Html.text "chart"
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-grid--cols-3" ]
                        , Query.children [ Selector.class "klar-grid" ]
                            >> Query.first
                            >> Query.has [ Selector.class "klar-span", Selector.class "klar-grid--cols-2", attr "style" "--klar-grid-template:repeat(2, minmax(0, 1fr));--klar-gap:var(--klar-space-3);--klar-span:2" ]
                        ]
        , test "the vertical divider is a vertical separator" <|
            \_ ->
                Layout.dividerVertical
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-divider-v", attr "role" "separator", attr "aria-orientation" "vertical" ]
        ]



-- CARD


cardTests : Test
cardTests =
    describe "Klar.Card"
        [ test "an empty subtitle is no subtitle, and with nothing else no header" <|
            \_ ->
                Card.view [ Card.subtitle "" ] [ Html.text "body" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.class "klar-card__header" ]
                        , Query.hasNot [ Selector.class "klar-card__subtitle" ]
                        ]
        , test "a card with an id and a title is a region named by its title" <|
            \_ ->
                Card.view [ Card.id "revenue", Card.title "Revenue" ] []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "section", Selector.id "revenue", attr "aria-labelledby" "revenue-title" ]
                        , Query.find [ Selector.tag "h2" ] >> Query.has [ Selector.id "revenue-title", Selector.text "Revenue" ]
                        ]
        , test "a card without an id or without a title points at nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> Card.view [ Card.title "Revenue" ] [] |> Query.fromHtml |> Query.hasNot [ attr "aria-labelledby" "revenue-title" ]
                    , \_ ->
                        Card.view [ Card.id "revenue" ] []
                            |> Query.fromHtml
                            |> Query.hasNot [ attr "aria-labelledby" "revenue-title" ]
                    ]
                    ()
        , test "the footer holds a list, and an empty list is no footer" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Card.view [ Card.footer [ Html.text "Updated", Html.text "now" ] ] []
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "footer" ]
                            |> Query.has [ Selector.class "klar-card__footer", Selector.text "Updated", Selector.text "now" ]
                    , \_ ->
                        Card.view [ Card.footer [] ] []
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.tag "footer" ]
                    ]
                    ()
        , test "the header follows the density: its height comes from the control token" <|
            \_ ->
                Expect.equal True (String.contains "min-height: calc(var(--klar-control) + var(--klar-space-3));" Klar.css)
        ]



-- ICON


iconTests : Test
iconTests =
    let
        styleOf icon =
            Icon.view icon |> Query.fromHtml
    in
    describe "Klar.Icon"
        [ test "a drawing written on several lines is one line in the url" <|
            \_ ->
                styleOf (Icon.fromSvg "lines" "<path d='M1 1'/>\n\t<path d='M2 2'/>\u{000D}\n")
                    |> Query.has
                        [ attr "style"
                            "--klar-icon:url(\"data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><path d='M1 1'/>  <path d='M2 2'/> </svg>\")"
                        ]
        , test "a backslash cannot start a CSS escape in the url" <|
            \_ ->
                styleOf (Icon.fromSvg "slash" "<text>a\\b</text>")
                    |> Query.has
                        [ attr "style"
                            "--klar-icon:url(\"data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='black' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><text>a%5Cb</text></svg>\")"
                        ]
        , test "a blank label is no name: the icon is decorative, not an image without a name" <|
            \_ ->
                Icon.labelled "  " Icon.warning
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ attr "aria-hidden" "true" ]
                        , Query.hasNot [ attr "role" "img" ]
                        ]
        , test "a label names the icon" <|
            \_ ->
                Icon.labelled "Overdue" Icon.warning
                    |> Query.fromHtml
                    |> Query.has [ attr "role" "img", attr "aria-label" "Overdue" ]
        , test "a name with a space or a dot is one class" <|
            \_ ->
                Icon.view (Icon.custom "my icon.v2")
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-icon--my-icon-v2" ]
        , test "a name is never a size: custom \"lg\" is 16 pixels" <|
            \_ ->
                Icon.sized Icon.Large (Icon.custom "lg")
                    |> Query.fromHtml
                    |> Query.has [ Selector.classes [ "klar-icon--lg", "klar-icon--size-20" ] ]
        , test "an icon prints: its color is kept when the page is printed" <|
            \_ ->
                Expect.equal True (String.contains "vertical-align: -0.2em;\n  -webkit-print-color-adjust: exact;\n  print-color-adjust: exact;" Klar.css)
        ]
