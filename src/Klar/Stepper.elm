module Klar.Stepper exposing
    ( view, progress
    , Step, step, withDescription, withHref, withCount, failed, disabledStep
    , Attribute, current, onSelect, nonLinear, vertical, small, ariaLabel, settings
    )

{-| The steps of a wizard or a checkout flow, laid out horizontally or vertically.

Use when: the user needs to see where they are in the steps of a wizard or a checkout flow, or in a chain of related documents (Order, Delivery, Invoice) that are pages of their own.
Do not use when: you need switchable views of the same thing (use `Klar.Tabs`), a plain progress measure (use `Klar.Progress`) or a hierarchy rather than a sequence (use `Klar.Breadcrumbs`).

    import Klar.Link as Link
    import Klar.Stepper as Stepper

    steps : List Stepper.Step
    steps =
        [ Stepper.step "Customer"
        , Stepper.step "Shipping"
            |> Stepper.withDescription "Address and carrier"
        , Stepper.step "Payment"
            |> Stepper.failed
        , Stepper.step "Review"
        ]

    -- in the view
    Stepper.view
        [ Stepper.current model.step
        , Stepper.onSelect GoToStep
        ]
        steps

The stepper only shows where the user is. It keeps no state and decides nothing:
your model holds the index of the current step, and `onSelect` reports a click on
another step.

Steps are numbered from 0. The step with the index given to `current` is the
current one, the steps before it are complete and the ones after it are upcoming.
Mark exceptions on the step itself: `failed` (validation did not pass) and
`disabledStep` (not available yet). With `onSelect` the steps up to the current one
become buttons, so the user can go back but not skip ahead past a step that is not done;
add `nonLinear` when any step may be opened (your `update` then decides what a jump
ahead does).

The steps are an ordered list. The current step has `aria-current="step"`, and a
step that is complete, failed or disabled is also announced in words ("completed",
"has errors", "unavailable"), because the marker alone does not reach screen
readers.

A chain of documents is a stepper of links with counts. Each page renders the
chain with its own `current`; no `onSelect` is needed:

    Stepper.view [ Stepper.current 1 ]
        [ Stepper.step "Order" |> Stepper.withHref (Link.internal "/orders/17")
        , Stepper.step "Delivery" |> Stepper.withHref (Link.internal "/orders/17/delivery") |> Stepper.withCount 2
        , Stepper.step "Invoice" |> Stepper.withHref (Link.internal "/orders/17/invoice") |> Stepper.withCount 1
        ]

A step with `withHref` is a link and wins over `onSelect` (see `withHref`). A chain
of documents is not progress, so a link step before the current one is not marked
completed: it keeps its number and is not announced as "completed".

A row in a narrow container shows the label of the current step only (see `view`).
`progress` is the matching one-line summary, "Step 2 of 5", a good companion there or
above a form:

    Stepper.progress [ Stepper.current model.step ] steps

The built-in text follows `settings` (English by default).


# Views

@docs view, progress


# Steps

@docs Step, step, withDescription, withHref, withCount, failed, disabledStep


# Attributes

@docs Attribute, current, onSelect, nonLinear, vertical, small, ariaLabel, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Link as Link
import Klar.Link.Destination as Destination
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)



-- STEPS


{-| One step of the flow. Make it with `step` and refine it with
`withDescription`, `failed` and `disabledStep`.
-}
type Step
    = Step
        { label : String
        , description : Maybe String
        , failed : Bool
        , disabled : Bool
        , href : Maybe Link.Target
        , count : Maybe Int
        }


{-| A step with a label. Whether it is complete, current or upcoming follows from
its place in the list and from `current`. The marker shows the number of the step
(counting from 1), or a check mark once the step is complete.

    Stepper.step "Shipping"

-}
step : String -> Step
step label =
    Step { label = label, description = Nothing, failed = False, disabled = False, href = Nothing, count = Nothing }


{-| Makes the step a real link (`<a href>`), for a chain of documents where every
step is a page of its own (Order, Delivery, Invoice). The link can be opened in a
new tab and followed with the keyboard, and the current step is the link with
`aria-current="step"`.

A step with an `href` is always a link, whatever `current`, `nonLinear` and
`onSelect` say: if both are given, the link wins and `onSelect` is not called for
that step (the other steps still use `onSelect`). A step marked with `disabledStep`
is never a link. In a `Browser.application` the click arrives as a `UrlRequest`. A target that
opens a new tab (a page on another site, from `Link.external`) gets the text
"(opens in a new tab)" for screen readers, as `Klar.Link` does (it follows `settings`).

A link step is a document, not a stage: before the current step it is not marked
completed (no check mark, no "completed" read out).

    Stepper.step "Delivery"
        |> Stepper.withHref (Link.internal "/orders/17/delivery")

-}
withHref : Link.Target -> Step -> Step
withHref target (Step config) =
    Step { config | href = Just target }


{-| A count shown after the label (documents in the step, open items). It is part
of the accessible name: "Delivery, 2". The number is written in the language of
`settings` (as in `Klar.Accordion` and `Klar.Tree`), 0 is shown, and the count
sits outside the part of the label that is cut with an ellipsis. Put the unit in
the label when it matters.

    Stepper.step "Delivery"
        |> Stepper.withCount 2

-}
withCount : Int -> Step -> Step
withCount n (Step config) =
    Step { config | count = Just n }


{-| A line of small gray text under the label, for a hint about what the step
holds.
-}
withDescription : String -> Step -> Step
withDescription text (Step config) =
    Step { config | description = Just text }


{-| Marks the step as having a problem: a red marker with an exclamation mark, and
"has errors" read out for screen readers. The step keeps its red marker whether
it is before, at or after the current step, and the current step keeps
`aria-current="step"` even when it has failed.
-}
failed : Step -> Step
failed (Step config) =
    Step { config | failed = True }


{-| A step that cannot be opened (yet): drawn muted, with "unavailable" read out
for screen readers, and a disabled button when `onSelect` is used. It takes
precedence over `failed` and over the position of the step.
-}
disabledStep : Step -> Step
disabledStep (Step config) =
    Step { config | disabled = True }



-- ATTRIBUTES


{-| A setting of the stepper. Make them with the functions below and pass a list
to `view` or `progress`; later attributes win over earlier ones. The `msg` is
your message type, used by `onSelect`.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { current : Int
    , vertical : Bool
    , small : Bool
    , onSelect : Maybe (Int -> msg)
    , nonLinear : Bool
    , ariaLabel : Maybe String
    , locale : Locale
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { current = 0
        , vertical = False
        , small = False
        , onSelect = Nothing
        , nonLinear = False
        , ariaLabel = Nothing
        , locale = Locale.default
        }
        attributes


{-| The index of the current step, counting from 0 (default 0). The steps before
it are complete and the steps after it are upcoming. An index outside the list is
moved to the nearest step, in `view` and in `progress` alike, so an index past the
end makes the last step the current one.
-}
current : Int -> Attribute msg
current value =
    Attribute (\config -> { config | current = value })


{-| Stacks the steps from top to bottom, for sidebars and steps with long
descriptions. The default is a horizontal row.
-}
vertical : Attribute msg
vertical =
    Attribute (\config -> { config | vertical = True })


{-| Smaller markers, 20px instead of 26px, for tight spaces.
-}
small : Attribute msg
small =
    Attribute (\config -> { config | small = True })


{-| Turns the steps up to the current one into buttons that send their index
(counting from 0) when they are clicked or activated with the keyboard: the user can
go back to a step that is done. The steps after the current one are not buttons unless
`nonLinear` is given. Steps marked with `disabledStep` stay disabled; without
`onSelect` no step is clickable.

    Stepper.onSelect GoToStep

-}
onSelect : (Int -> msg) -> Attribute msg
onSelect toMsg =
    Attribute (\config -> { config | onSelect = Just toMsg })


{-| With `onSelect`, every step that is not disabled is a button, also the ones after
the current step, for a wizard whose steps can be filled in any order (or one whose
`update` checks the steps on the way, like the steps of [Klar.Form](Klar-Form)). The
default lets the user go back only.
-}
nonLinear : Attribute msg
nonLinear =
    Attribute (\config -> { config | nonLinear = True })


{-| The accessible name of the list of steps. Default "Progress" (in the language
of `settings`).
-}
ariaLabel : String -> Attribute msg
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Just value })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text: the name of the list, the status read out
for a step ("completed", "has errors", "unavailable") and the "Step 2 of 5"
summary of `progress`. English by default.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


type Status
    = Complete
    | Current
    | Upcoming
    | Failed
    | Disabled


statusOf : Int -> Int -> Step -> Status
statusOf currentIndex index (Step config) =
    if config.disabled then
        Disabled

    else if config.failed then
        Failed

    else if index < currentIndex then
        -- a document chain is not progress: link steps are never "completed"
        if config.href /= Nothing then
            Upcoming

        else
            Complete

    else if index == currentIndex then
        Current

    else
        Upcoming


statusSuffix : Status -> String
statusSuffix status =
    case status of
        Complete ->
            "complete"

        Current ->
            "current"

        Upcoming ->
            "upcoming"

        Failed ->
            "failed"

        Disabled ->
            "disabled"


{-| The steps, connected by thin lines, as an ordered list. A horizontal row follows
the width of its container: when there is not about 126px for each step (a wizard on a
phone, in a drawer or a narrow card), only the current step shows its label and its
description and the others are their markers, with the label in the tooltip and for
screen readers. No attribute is needed for it. A label that does not fit is cut with an
ellipsis, and a row with more markers than fit scrolls sideways (without `onSelect` the row can take the keyboard focus, so that it
can be scrolled with the arrow keys; with it, the step buttons scroll into view as they
get focus); a vertical list wraps long labels and descriptions instead.
-}
view : List (Attribute msg) -> List Step -> Html msg
view attributes steps =
    let
        config =
            configure attributes

        total =
            List.length steps

        inList =
            { config | current = clampStep total config.current }
    in
    Html.ol
        [ Internal.cls
            [ "klar-stepper"
            , if config.vertical then
                "klar-stepper--vertical"

              else
                "klar-stepper--horizontal"
            , if config.small then
                "klar-stepper--sm"

              else
                ""
            ]

        -- how many steps share the row: the stylesheet finds from it whether every label fits
        , Internal.styleVars [ ( "--klar-steps", String.fromInt total ) ]
        , Attr.attribute "aria-label"
            (Maybe.withDefault (Locale.pick config.locale { nb = "Fremdrift", en = "Progress" }) config.ariaLabel)

        -- a row with very many steps scrolls sideways: without buttons in it, it takes
        -- the focus, so that the arrow keys can scroll it
        , case ( config.onSelect, List.any (\(Step data) -> data.href /= Nothing && not data.disabled) steps ) of
            ( Nothing, False ) ->
                Internal.attrIf (not config.vertical) (Attr.tabindex 0)

            _ ->
                Internal.noAttr
        ]
        (List.indexedMap (viewStep inList total) steps)


{-| The index of the current step, moved into the list of `total` steps.
-}
clampStep : Int -> Int -> Int
clampStep total index =
    clamp 0 (max 0 (total - 1)) index


viewStep : Config msg -> Int -> Int -> Step -> Html msg
viewStep config total index ((Step data) as theStep) =
    let
        status =
            statusOf config.current index theStep

        isCurrent =
            index == config.current

        isLast =
            index == total - 1

        marker =
            Html.span [ Internal.cls [ "klar-stepper__marker" ], Attr.attribute "aria-hidden" "true" ]
                [ case status of
                    Complete ->
                        Icon.sized Icon.Small Icon.check

                    Failed ->
                        Html.text "!"

                    _ ->
                        Html.text (String.fromInt (index + 1))
                ]

        statusText =
            case status of
                Complete ->
                    Just (Locale.pick config.locale { nb = "fullført", en = "completed" })

                Failed ->
                    Just (Locale.pick config.locale { nb = "har feil", en = "has errors" })

                Disabled ->
                    Just (Locale.pick config.locale { nb = "utilgjengelig", en = "unavailable" })

                _ ->
                    Nothing

        text =
            Html.span [ Internal.cls [ "klar-stepper__text" ] ]
                [ Html.span [ Internal.cls [ "klar-stepper__title" ] ]
                    [ Html.span [ Internal.cls [ "klar-stepper__label" ] ]
                        [ Html.text data.label
                        , case statusText of
                            Just hidden ->
                                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" (" ++ hidden ++ ")") ]

                            Nothing ->
                                Html.text ""
                        ]
                    , case data.count of
                        Just n ->
                            Html.span [ Internal.cls [ "klar-stepper__count", "klar-tabular" ] ]
                                [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text ", " ]
                                , Html.text (Format.int config.locale n)
                                ]

                        Nothing ->
                            Html.text ""
                    ]
                , Internal.viewMaybe
                    (\description -> Html.span [ Internal.cls [ "klar-stepper__description" ] ] [ Html.text description ])
                    data.description
                ]

        headClasses =
            Internal.cls [ "klar-stepper__head" ]

        -- linear by default: back to a step that is done, not ahead past one that is not
        reachable =
            config.nonLinear || index <= config.current

        selectWith =
            if reachable then
                config.onSelect

            else
                Nothing

        -- a link wins over onSelect; a disabled step is never a link
        linkHref =
            if status == Disabled then
                Nothing

            else
                data.href

        isButton =
            case ( linkHref, selectWith ) of
                ( Nothing, Nothing ) ->
                    False

                _ ->
                    True

        head =
            case ( linkHref, selectWith ) of
                ( Just target, _ ) ->
                    Html.a
                        [ headClasses
                        , Destination.hrefAttribute target
                        , Internal.attrMaybe (Attr.attribute "download") (Destination.fileName target)
                        , Internal.attrIf (Destination.opensInNewTab target) (Attr.attribute "target" "_blank")
                        , Internal.attrIf (Destination.opensInNewTab target) (Attr.attribute "rel" "noopener noreferrer")
                        , Attr.title data.label
                        , Internal.attrIf isCurrent (Attr.attribute "aria-current" "step")
                        ]
                        [ marker
                        , text
                        , Internal.viewIf (Destination.opensInNewTab target)
                            (Html.span [ Internal.cls [ "klar-sr-only" ] ]
                                [ Html.text (" " ++ Locale.pick config.locale { nb = "(åpnes i en ny fane)", en = "(opens in a new tab)" }) ]
                            )
                        ]

                ( Nothing, Just toMsg ) ->
                    clickable toMsg index isCurrent headClasses data.label marker text (status == Disabled)

                ( Nothing, Nothing ) ->
                    -- a plain element carries no state: `aria-current` is on the item,
                    -- and "unavailable" is in the hidden status text
                    Html.div [ headClasses, Attr.title data.label ] [ marker, text ]
    in
    Html.li
        [ Internal.cls
            [ "klar-stepper__step"
            , "klar-stepper__step--" ++ statusSuffix status
            , if isLast then
                "klar-stepper__step--last"

              else
                ""
            , if index < config.current && status /= Upcoming then
                "klar-stepper__step--passed"

              else
                ""
            ]
        , Internal.attrIf (isCurrent && not isButton) (Attr.attribute "aria-current" "step")
        ]
        [ head
        , Internal.viewIf (not isLast) (Html.span [ Internal.cls [ "klar-stepper__line" ], Attr.attribute "aria-hidden" "true" ] [])
        ]


clickable : (Int -> msg) -> Int -> Bool -> Html.Attribute msg -> String -> Html msg -> Html msg -> Bool -> Html msg
clickable toMsg index isCurrent headClasses label marker text isDisabled =
    Html.button
        [ headClasses
        , Attr.title label
        , Attr.type_ "button"
        , Attr.disabled isDisabled
        , Internal.attrIf isCurrent (Attr.attribute "aria-current" "step")
        , Events.onClick (toMsg index)
        ]
        [ marker, text ]


{-| A one-line summary such as "Step 2 of 5", followed by the label of the current
step, as a polite live region so that screen readers announce the change. Takes
the same attributes and steps as `view`, but only `current` and `settings` matter;
a `current` outside the list is moved to the nearest step.

    Stepper.progress [ Stepper.current model.step ] steps

-}
progress : List (Attribute msg) -> List Step -> Html msg
progress attributes steps =
    let
        config =
            configure attributes

        total =
            List.length steps

        position =
            clampStep total config.current

        label =
            steps
                |> List.drop position
                |> List.head
                |> Maybe.map (\(Step data) -> data.label)
    in
    Html.p
        [ Internal.cls [ "klar-stepper-progress" ]
        , Attr.attribute "role" "status"
        , Attr.attribute "aria-live" "polite"
        ]
        [ Html.span [ Internal.cls [ "klar-stepper-progress__count", "klar-tabular" ] ]
            [ Html.text
                (Locale.pick config.locale { nb = "Steg ", en = "Step " }
                    ++ String.fromInt
                        (if total == 0 then
                            0

                         else
                            position + 1
                        )
                    ++ Locale.pick config.locale { nb = " av ", en = " of " }
                    ++ String.fromInt total
                )
            ]
        , Internal.viewMaybe
            (\text -> Html.span [ Internal.cls [ "klar-stepper-progress__label" ] ] [ Html.text text ])
            label
        ]
