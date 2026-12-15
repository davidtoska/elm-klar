module StepperLinksTest exposing (suite)

{-| `Klar.Stepper` as a chain of documents: `withHref` renders real links,
`withCount` is part of the accessible name, a link wins over `onSelect`.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = GoTo Int


chain : List Stepper.Step
chain =
    [ Stepper.step "Order" |> Stepper.withHref (Link.internal "/orders/17")
    , Stepper.step "Delivery" |> Stepper.withHref (Link.internal "/orders/17/delivery") |> Stepper.withCount 2
    , Stepper.step "Invoice" |> Stepper.withHref (Link.internal "/orders/17/invoice") |> Stepper.withCount 1
    ]


hrefAttr : String -> Html.Attribute msg
hrefAttr =
    Attr.href


ariaCurrent : String -> Html.Attribute msg
ariaCurrent =
    Attr.attribute "aria-current"


view : List (Stepper.Attribute Msg) -> List Stepper.Step -> Html Msg
view =
    Stepper.view


suite : Test
suite =
    describe "Klar.Stepper links and counts"
        [ test "a step that opens a new tab says so to screen readers, in both languages" <|
            \_ ->
                let
                    external =
                        case Link.external "https://example.com/docs" of
                            Just target ->
                                [ Stepper.step "Docs" |> Stepper.withHref target ]

                            Nothing ->
                                []

                    draw locale =
                        view [ Stepper.settings (Settings.withLocale locale Settings.default) ] external
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "a" ]
                in
                Expect.all
                    [ \_ -> draw Locale.en |> Query.has [ Selector.text "(opens in a new tab)" ]
                    , \_ -> draw Locale.nb |> Query.has [ Selector.text "(åpnes i en ny fane)" ]
                    ]
                    ()
        , test "an internal link step has no new-tab text" <|
            \_ ->
                view [ Stepper.current 1 ] chain
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.text "opens in a new tab" ]
        , test "steps with an href are real links, also those after the current step" <|
            \_ ->
                view [ Stepper.current 1 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a" ]
                    |> Query.count (Expect.equal 3)
        , test "the links carry their urls" <|
            \_ ->
                view [ Stepper.current 1 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a" ]
                    |> Query.index 1
                    |> Query.has [ Selector.attribute (hrefAttr "/orders/17/delivery") ]
        , test "the current step is the link with aria-current=step" <|
            \_ ->
                view [ Stepper.current 1 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a", Selector.attribute (ariaCurrent "step") ]
                    |> Query.count (Expect.equal 1)
        , test "the count is in the text of the step: label, comma, number" <|
            \_ ->
                view [ Stepper.current 0 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a" ]
                    |> Query.index 1
                    |> Query.has [ Selector.text "Delivery", Selector.text ", ", Selector.text "2" ]
        , test "a step without a count shows none" <|
            \_ ->
                view [ Stepper.current 0 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a" ]
                    |> Query.first
                    |> Query.hasNot [ Selector.class "klar-stepper__count" ]
        , test "a count of zero is shown" <|
            \_ ->
                view [] [ Stepper.step "Credit notes" |> Stepper.withCount 0 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-stepper__count" ]
                    |> Query.has [ Selector.text "0" ]
        , test "a negative count is not clamped (as Accordion and Tree)" <|
            \_ ->
                view [] [ Stepper.step "Credit notes" |> Stepper.withCount -3 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-stepper__count" ]
                    |> Query.has [ Selector.text (Format.int Locale.en -3) ]
        , test "the count follows the language of settings" <|
            \_ ->
                view [ Stepper.settings (Settings.withLocale Locale.nb Settings.default) ] [ Stepper.step "Leveranser" |> Stepper.withCount 12345 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-stepper__count" ]
                    |> Query.has [ Selector.text (Format.int Locale.nb 12345) ]
        , test "the count is outside the label that the ellipsis cuts" <|
            \_ ->
                view [] [ Stepper.step "A very long label" |> Stepper.withCount 2 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-stepper__label" ]
                    |> Query.hasNot [ Selector.class "klar-stepper__count" ]
        , test "the separator before the count is screen reader text" <|
            \_ ->
                view [] [ Stepper.step "Delivery" |> Stepper.withCount 2 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-stepper__count" ]
                    |> Query.has [ Selector.class "klar-sr-only", Selector.text ", " ]
        , test "link steps before the current one are not announced as completed" <|
            \_ ->
                view [ Stepper.current 2 ] chain
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.text "completed", Selector.class "klar-stepper__step--complete" ]
        , test "steps before the current one without a link are still completed" <|
            \_ ->
                view [ Stepper.current 1 ] [ Stepper.step "Customer", Stepper.step "Shipping" ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "completed" ]
        , test "the row keeps its tab stop when the only href is on a disabled step" <|
            \_ ->
                view [ Stepper.current 0 ]
                    [ Stepper.step "Order"
                    , Stepper.step "Invoice" |> Stepper.withHref (Link.internal "/i") |> Stepper.disabledStep
                    ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.attribute (Attr.tabindex 0) ]
        , test "aria-current is on the link only, not doubled on the list item" <|
            \_ ->
                view [ Stepper.current 1 ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (ariaCurrent "step") ]
                    |> Query.count (Expect.equal 1)
        , test "a link wins over onSelect: no button for a step with an href" <|
            \_ ->
                view [ Stepper.current 2, Stepper.onSelect GoTo ] chain
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button" ]
                    |> Query.count (Expect.equal 0)
        , test "steps without an href still use onSelect next to links" <|
            \_ ->
                view [ Stepper.current 1, Stepper.onSelect GoTo ]
                    [ Stepper.step "Order" |> Stepper.withHref (Link.internal "/o")
                    , Stepper.step "Delivery"
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button" ]
                    |> Event.simulate Event.click
                    |> Event.expect (GoTo 1)
        , test "a disabled step is never a link" <|
            \_ ->
                view [ Stepper.current 0 ]
                    [ Stepper.step "Order" |> Stepper.withHref (Link.internal "/o")
                    , Stepper.step "Invoice" |> Stepper.withHref (Link.internal "/i") |> Stepper.disabledStep
                    ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "a" ]
                    |> Query.count (Expect.equal 1)
        , test "a row of links is not a tab stop of its own" <|
            \_ ->
                view [ Stepper.current 0 ] chain
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.attribute (Attr.tabindex 0) ]
        ]
