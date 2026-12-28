module ShowMoreTest exposing (suite)

{-| `Klar.ShowMore`: the button and its ARIA, the labels (default, localized, own),
toggling, opening when the cut part is scrolled by find-in-page or the focus, the cut
set from `lines` and `maxHeight`, and the content that is always in the page.
-}

import Expect
import Html
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.ShowMore as ShowMore
import Klar.ShowMore.Measure as Measure exposing (Fit(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


content : List (Html.Html msg)
content =
    [ Html.p [] [ Html.text "Deliver to the back door; the front is closed on Mondays." ] ]


render : List ShowMore.Attribute -> ShowMore.State -> Query.Single ShowMore.Msg
render attributes state =
    ShowMore.view identity attributes state content |> Query.fromHtml


{-| A scroll event whose content box is scrolled to this offset.
-}
scrolledTo : Float -> Encode.Value
scrolledTo top =
    scrolled { top = top, left = 0 }


scrolled : { top : Float, left : Float } -> Encode.Value
scrolled { top, left } =
    Encode.object [ ( "target", Encode.object [ ( "scrollTop", Encode.float top ), ( "scrollLeft", Encode.float left ) ] ) ]


animation : String -> Encode.Value
animation name =
    Encode.object [ ( "animationName", Encode.string name ) ]


{-| Press the button and give the state after the message it sends.
-}
press : ShowMore.State -> Result String ShowMore.State
press state =
    render [] state
        |> Query.find [ Selector.id "notes-toggle" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (ShowMore.update msg state))


suite : Test
suite =
    describe "Klar.ShowMore"
        [ test "a new block is closed and cut, with the content in the page" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-show-more--clipped" ]
                        , Query.find [ Selector.id "notes" ] >> Query.has [ Selector.text "front is closed" ]
                        ]
        , test "before it is measured the button is shown, so nothing is out of reach" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes-toggle" ]
                    |> Query.has
                        [ Selector.text "Show more"
                        , Selector.attribute (Attr.attribute "aria-expanded" "false")
                        , Selector.attribute (Attr.attribute "aria-controls" "notes")
                        ]
        , test "the button opens the block" <|
            \_ ->
                press (ShowMore.init "notes")
                    |> Result.map ShowMore.isExpanded
                    |> Expect.equal (Ok True)
        , test "the open block is not cut" <|
            \_ ->
                render [] (ShowMore.setExpanded True (ShowMore.init "notes"))
                    |> Query.hasNot [ Selector.class "klar-show-more--clipped" ]
        , test "the open block's button says Show less and is expanded" <|
            \_ ->
                render [] (ShowMore.setExpanded True (ShowMore.init "notes"))
                    |> Query.find [ Selector.id "notes-toggle" ]
                    |> Query.has
                        [ Selector.text "Show less"
                        , Selector.attribute (Attr.attribute "aria-expanded" "true")
                        ]
        , test "pressing twice closes the block again" <|
            \_ ->
                press (ShowMore.init "notes")
                    |> Result.andThen press
                    |> Result.map ShowMore.isExpanded
                    |> Expect.equal (Ok False)
        , test "a scroll of the cut content below its top (find-in-page, focus) sends a message" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes" ]
                    |> Event.simulate (Event.custom "scroll" (scrolledTo 40))
                    |> Event.toResult
                    |> Expect.ok
        , test "the scroll back to the top sends nothing, so the block does not open again" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes" ]
                    |> Event.simulate (Event.custom "scroll" (scrolledTo 0))
                    |> Event.toResult
                    |> Expect.err
        , test "the cut is set in lines by default, 4 of them" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "style" "--klar-show-more-lines:4") ]
        , test "lines and maxHeight set the cut" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render [ ShowMore.lines 2 ] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes" ]
                            |> Query.has [ Selector.attribute (Attr.attribute "style" "--klar-show-more-lines:2") ]
                    , \_ ->
                        render [ ShowMore.maxHeight 120 ] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes" ]
                            |> Query.has [ Selector.attribute (Attr.attribute "style" "--klar-show-more-max:120px") ]
                    ]
                    ()
        , test "the probe that measures the cut is hidden from screen readers" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes-probe" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
        , test "Norwegian labels" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render [ ShowMore.settings (Settings.withLocale Locale.nb Settings.default) ] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Query.has [ Selector.text "Vis mer" ]
                    , \_ ->
                        render [ ShowMore.settings (Settings.withLocale Locale.nb Settings.default) ] (ShowMore.setExpanded True (ShowMore.init "notes"))
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Query.has [ Selector.text "Vis mindre" ]
                    ]
                    ()
        , test "own labels replace the defaults" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render [ ShowMore.moreLabel "Show all notes" ] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Query.has [ Selector.text "Show all notes" ]
                    , \_ ->
                        render [ ShowMore.lessLabel "Hide notes" ] (ShowMore.setExpanded True (ShowMore.init "notes"))
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Query.has [ Selector.text "Hide notes" ]
                    ]
                    ()
        , test "a sideways scroll of the cut content also sends a message" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes" ]
                    |> Event.simulate (Event.custom "scroll" (scrolled { top = 0, left = 12 }))
                    |> Event.toResult
                    |> Expect.ok
        , test "the probe's own animation start (put in the page) sends a message to measure" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes-probe" ]
                    |> Event.simulate (Event.custom "animationstart" (animation "klar-show-more-inserted"))
                    |> Event.toResult
                    |> Expect.ok
        , test "another animation's start sends nothing" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes-probe" ]
                    |> Event.simulate (Event.custom "animationstart" (animation "klar-fade-in"))
                    |> Event.toResult
                    |> Expect.err
        , test "the button reports its focus and blur" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render [] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Event.simulate Event.focus
                            |> Event.toResult
                            |> Expect.ok
                    , \_ ->
                        render [] (ShowMore.init "notes")
                            |> Query.find [ Selector.id "notes-toggle" ]
                            |> Event.simulate Event.blur
                            |> Event.toResult
                            |> Expect.ok
                    ]
                    ()
        , test "the content can take the focus from a button that goes away" <|
            \_ ->
                render [] (ShowMore.init "notes")
                    |> Query.find [ Selector.id "notes" ]
                    |> Query.has [ Selector.attribute (Attr.tabindex -1) ]
        , test "overflow: taller than the probe by more than a pixel" <|
            \_ ->
                [ Measure.overflows { scrollHeight = 120, probeHeight = 80 }
                , Measure.overflows { scrollHeight = 80.6, probeHeight = 80 }
                , Measure.overflows { scrollHeight = 20, probeHeight = 20 }
                ]
                    |> Expect.equal [ True, False, False ]
        , test "a click's measurement that finds the content fits moves the focus off the vanishing button" <|
            \_ ->
                Measure.measured { fit = Unknown, buttonFocused = True } False
                    |> Expect.equal { fit = Fits, focusContent = True }
        , test "a measurement that keeps the button keeps the focus where it is" <|
            \_ ->
                Measure.measured { fit = Unknown, buttonFocused = True } True
                    |> Expect.equal { fit = Overflows, focusContent = False }
        , test "stale overflow found to fit after widening, button focused: focus to the content" <|
            \_ ->
                Measure.measured { fit = Overflows, buttonFocused = True } False
                    |> Expect.equal { fit = Fits, focusContent = True }
        , test "the button going away without focus moves nothing" <|
            \_ ->
                Measure.measured { fit = Overflows, buttonFocused = False } False
                    |> Expect.equal { fit = Fits, focusContent = False }
        , test "content that already fitted stays without a button and moves nothing" <|
            \_ ->
                Measure.measured { fit = Fits, buttonFocused = True } False
                    |> Expect.equal { fit = Fits, focusContent = False }
        ]
