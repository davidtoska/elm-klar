module IndicatorTest exposing (suite)

{-| `Klar.Indicator`: the count and its cap, zero and `showZero`, the dot, the corners,
the hidden mark and the text for screen readers (default, localized, own label, and the
`id` for `aria-describedby` that always exists).
-}

import Expect
import Html
import Html.Attributes as Attr
import Klar.Indicator as Indicator
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


child : Html.Html msg
child =
    Html.button [ Attr.id "bell" ] [ Html.text "Notifications" ]


norwegian : Indicator.Attribute
norwegian =
    Indicator.settings (Settings.withLocale Locale.nb Settings.default)


suite : Test
suite =
    describe "Klar.Indicator"
        [ test "a count draws the number on the corner, hidden from screen readers" <|
            \_ ->
                Indicator.count [] 3 child
                    |> Query.fromHtml
                    |> Query.find
                        [ Selector.classes [ "klar-indicator__mark", "klar-badge--count", "klar-badge--danger", "klar-badge--solid" ]
                        , Selector.attribute (Attr.attribute "aria-hidden" "true")
                        ]
                    |> Query.has [ Selector.text "3" ]
        , test "the count says the same in words for screen readers" <|
            \_ ->
                Indicator.count [] 3 child
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "3 new" ]
        , test "a count above max shows the cap with a plus, the exact number in words" <|
            \_ ->
                let
                    html =
                        Indicator.count [ Indicator.max 9 ] 12 child |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> html |> Query.find [ Selector.class "klar-indicator__mark" ] |> Query.has [ Selector.text "9+" ]
                    , \_ -> html |> Query.find [ Selector.class "klar-sr-only" ] |> Query.has [ Selector.text "12 new" ]
                    ]
                    ()
        , test "the default cap is 99" <|
            \_ ->
                Indicator.count [] 100 child
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-indicator__mark" ]
                    |> Query.has [ Selector.text "99+" ]
        , test "zero shows no mark and no text" <|
            \_ ->
                Indicator.count [] 0 child
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-indicator__mark" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-sr-only" ] >> Query.count (Expect.equal 0)
                        , Query.has [ Selector.id "bell" ]
                        ]
        , test "a negative count shows no mark, even with showZero" <|
            \_ ->
                Indicator.count [ Indicator.showZero ] -2 child
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-indicator__mark" ]
                    |> Query.count (Expect.equal 0)
        , test "showZero shows a zero" <|
            \_ ->
                Indicator.count [ Indicator.showZero ] 0 child
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-indicator__mark" ]
                    |> Query.has [ Selector.text "0" ]
        , test "the element is the first child whether there is a mark or not" <|
            \_ ->
                Expect.all
                    (List.map
                        (\n _ ->
                            Indicator.count [] n child
                                |> Query.fromHtml
                                |> Query.children []
                                |> Query.first
                                |> Query.has [ Selector.id "bell" ]
                        )
                        [ 0, 5 ]
                    )
                    ()
        , test "Norwegian: the number with its separator, and singular and plural" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Indicator.count [ norwegian ] 1 child
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-sr-only" ]
                            |> Query.has [ Selector.text "1 ny" ]
                    , \_ ->
                        Indicator.count [ norwegian, Indicator.max 9999 ] 1280 child
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-sr-only" ]
                            |> Query.has [ Selector.text "nye" ]
                    ]
                    ()
        , test "an own label replaces the default text" <|
            \_ ->
                Indicator.count [ Indicator.ariaLabel "3 unread messages" ] 3 child
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "3 unread messages" ]
        , test "with an id the text is a hidden element with that id" <|
            \_ ->
                Indicator.count [ Indicator.id "bell-unread" ] 3 child
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "bell-unread" ]
                    |> Query.has [ Selector.text "3 new", Selector.attribute (Attr.hidden True) ]
        , test "with an id the element exists also when there is no mark" <|
            \_ ->
                Indicator.count [ Indicator.id "bell-unread" ] 0 child
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.id "bell-unread" ]
                    |> Query.count (Expect.equal 1)
        , test "a dot that is on draws a dot and its default text" <|
            \_ ->
                Indicator.dot [ Indicator.tone Primary ] True child
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.classes [ "klar-indicator__mark", "klar-indicator__dot", "klar-indicator__dot--primary" ] ]
                            >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.class "klar-sr-only" ] >> Query.has [ Selector.text "New activity" ]
                        ]
        , test "a dot that is off draws nothing but the element" <|
            \_ ->
                Indicator.dot [] False child
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-indicator__mark" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-sr-only" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the default corner is the top end, and the flags move it" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Indicator.dot [] True child
                            |> Query.fromHtml
                            |> Query.has [ Selector.classes [ "klar-indicator--top", "klar-indicator--end" ] ]
                    , \_ ->
                        Indicator.dot [ Indicator.bottom, Indicator.start, Indicator.round ] True child
                            |> Query.fromHtml
                            |> Query.has [ Selector.classes [ "klar-indicator--bottom", "klar-indicator--start", "klar-indicator--round" ] ]
                    ]
                    ()
        , test "the pulse is only on while there is a mark" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Indicator.dot [ Indicator.pulse ] True child
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-indicator--pulse" ]
                    , \_ ->
                        Indicator.dot [ Indicator.pulse ] False child
                            |> Query.fromHtml
                            |> Query.hasNot [ Selector.class "klar-indicator--pulse" ]
                    ]
                    ()
        ]
