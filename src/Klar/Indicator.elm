module Klar.Indicator exposing
    ( count, dot
    , Attribute, tone, max, showZero, bottom, start, round, pulse, ariaLabel, id, settings
    )

{-| A small count or dot pinned to a corner of another element: unread messages on a
bell, new items on a navigation entry, a change on an avatar.

Use when: a count or a "something new" mark belongs to an element and sits on its corner, such as unread notifications on an icon button.
Do not use when: the count or state stands on its own in a row of text or a table cell (use `Klar.Badge.count` or `Klar.Badge.status`), or the dot is a person's presence (use `Klar.Avatar.status`).

    import Html.Attributes
    import Klar.AppShell as AppShell
    import Klar.Avatar as Avatar
    import Klar.Button as Button
    import Klar.Icon as Icon
    import Klar.Indicator as Indicator

    -- the bell in the top bar
    AppShell.actions
        [ Indicator.count
            [ Indicator.round, Indicator.id "bell-unread", Indicator.settings model.settings ]
            model.unread
            (Button.iconOnly
                [ Button.ghost
                , Button.onClick OpenNotifications
                , Button.htmlAttrs [ Html.Attributes.attribute "aria-describedby" "bell-unread" ]
                ]
                Icon.bell
                "Notifications"
            )
        ]

    Indicator.dot [ Indicator.round ] model.hasChanges (Avatar.view [] "Ada Lovelace")

`count` draws a round number (in the look of [Klar.Badge](Klar-Badge)`.count`, so the two
match), `dot` a plain dot. The mark sits on the top end corner of the element (top right in
a left-to-right page); `bottom` and `start` move it to the other corners, and `round`
pulls it in onto the edge of a round element such as an avatar. Use `round` for a ghost
icon button too: it has no visible box, so on its corner the mark floats beside the icon.

Always draw the indicator, also when there is nothing to show (a count of zero, a dot
that is off): the wrapped element then stays the same element in the page, so it keeps
its focus when the count changes. A count of zero or less shows no mark unless you add
`showZero`.

Screen readers: the mark itself is hidden from them (`aria-hidden`), and a text says the
same in words: "3 new" by default, in the language of `settings`, or your own
`ariaLabel` ("3 unread messages"). It comes right after the element, so a screen reader that reads
the page meets it. When the element is a button or a link, the text after it is not part
of its name, and someone who moves with Tab would not hear it: give the indicator an
`id` and put `aria-describedby` with the same id on the element, as above. The text is
then a hidden description of the element ("Notifications, button, 3 new") instead of a
text of its own. Without that `aria-describedby` nobody who moves with Tab hears the
count, so do not forget it. When the element also has a tooltip that uses
`aria-describedby` ([Klar.Tooltip](Klar-Tooltip) `attrs` or `wrap`), an element has
only one such attribute and the last one wins: put both ids in it, separated by a space,
on the element itself:

    Html.button
        [ Html.Attributes.attribute "aria-describedby" "bell-tip bell-unread" ]
        [ Icon.view Icon.bell ]

A change of the count is not announced; for news the user must hear about at once, use
a [Klar.Toast](Klar-Toast).

Layout: the wrapper is `inline-flex` and as wide as the element. A row that should fill
its container (a full-width navigation entry) becomes as wide as its content inside it,
so give the wrapper's parent the layout, or put the indicator on an icon in the row
instead. The mark sticks out of the element by half its size, so a container with
`overflow: hidden` (a scrolling tab strip, a table cell) cuts it: leave room around it
or use `round`, which keeps it further in.


# Views

@docs count, dot


# Attributes

@docs Attribute, tone, max, showZero, bottom, start, round, pulse, ariaLabel, id, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))


{-| A setting of an indicator. Make them with the functions below and pass a list to
`count` or `dot`; later attributes win over earlier ones. Indicators never send
messages, so `Attribute` has no `msg` parameter.
-}
type Attribute
    = Attribute (Config -> Config)


type alias Config =
    { tone : Tone
    , max : Int
    , showZero : Bool
    , bottom : Bool
    , start : Bool
    , round : Bool
    , pulse : Bool
    , ariaLabel : Maybe String
    , id : Maybe String
    , locale : Locale
    }


defaults : Config
defaults =
    { tone = Danger
    , max = 99
    , showZero = False
    , bottom = False
    , start = False
    , round = False
    , pulse = False
    , ariaLabel = Nothing
    , id = Nothing
    , locale = Locale.default
    }


configure : List Attribute -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config) defaults attributes


{-| The color of the mark: `Danger` (red) by default, which is what people expect on
an unread count; `Primary`, `Info`, `Success`, `Warning` or `Neutral` otherwise. The
count is filled like a `solid` [Klar.Badge](Klar-Badge) of the same tone.
-}
tone : Tone -> Attribute
tone value =
    Attribute (\config -> { config | tone = value })


{-| The largest number a `count` writes out. A larger number shows as this number with
a plus ("99+"), while screen readers get the exact number. The default is 99, and the
smallest value is 1. It has no effect on `dot`. The mark takes no pointer (clicks go to
the element under it), so it has no tooltip of its own: to show the exact number to the
eye too, put it in the element's own tooltip or text.
-}
max : Int -> Attribute
max value =
    Attribute (\config -> { config | max = Basics.max 1 value })


{-| Show a count of zero as "0" instead of no mark. Use it when zero is news in
itself, such as "0 left" on a stock figure. A negative count still shows no mark. The
default text says "new" ("0 new"), which only fits new things: for a count of something
else (items in stock, errors), give an `ariaLabel` that says what is counted.
-}
showZero : Attribute
showZero =
    Attribute (\config -> { config | showZero = True })


{-| Pin the mark to a bottom corner instead of a top one.
-}
bottom : Attribute
bottom =
    Attribute (\config -> { config | bottom = True })


{-| Pin the mark to a start corner (left in a left-to-right page) instead of an end
one. With `bottom`, it goes to the bottom start corner.
-}
start : Attribute
start =
    Attribute (\config -> { config | start = True })


{-| For a round element such as an avatar, and for an icon button without a frame
(`Button.ghost`), such as the bell in `AppShell.actions`: the mark sits on the circle's edge, at
the place of the corner, instead of on the corner of its square box, where it would
float beside the circle.
-}
round : Attribute
round =
    Attribute (\config -> { config | round = True })


{-| A ring that grows out of the mark and fades, again and again, for something that
is going on right now (a running job, a call that is live). Use it sparingly: it draws
the eye on every page it is on. It does not move when the user asks for reduced motion
(`prefers-reduced-motion`), and it is not drawn while there is no mark.
-}
pulse : Attribute
pulse =
    Attribute (\config -> { config | pulse = True })


{-| The text screen readers hear instead of the default ("3 new" for a count, "New
activity" for a dot). It is never shown. Write the number yourself, in full:

    Indicator.count [ Indicator.ariaLabel (String.fromInt n ++ " unread messages") ] n bell

It is not used while there is no mark.

-}
ariaLabel : String -> Attribute
ariaLabel value =
    Attribute (\config -> { config | ariaLabel = Just value })


{-| The DOM id of the text screen readers hear. Set it when the wrapped element is a
button or a link, and put `aria-describedby` with the same id on that element, so the
text is read with it when it gets the focus. The text is then hidden from the page and
only read as that description. The element with this id is always in the page, also
when there is no mark (it is empty then), so the reference never points at nothing.
-}
id : String -> Attribute
id value =
    Attribute (\config -> { config | id = Just value })


{-| The settings of the application (`Klar.Settings`): the language of the default
text for screen readers ("3 new", "3 nye") and of the number, which is written with the
thousands separator of the language. English by default, see
[Klar.Locale](Klar-Locale).
-}
settings : Settings -> Attribute
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })


{-| A number on the corner of an element, such as unread messages on a bell. A count
above `max` (99 by default) shows as "99+". A count of zero or less shows no mark
(unless `showZero`), but the element is drawn the same way, so it keeps its focus.

    Indicator.count [ Indicator.settings model.settings ] model.unread bellButton

-}
count : List Attribute -> Int -> Html msg -> Html msg
count attributes n child =
    let
        config =
            configure attributes

        shown =
            n > 0 || (n == 0 && config.showZero)

        text =
            if n > config.max then
                Format.int config.locale config.max ++ "+"

            else
                Format.int config.locale n

        defaultLabel =
            Locale.pick config.locale
                { en = Format.int config.locale n ++ " new"
                , nb =
                    Format.int config.locale n
                        ++ (if n == 1 then
                                " ny"

                            else
                                " nye"
                           )
                }
    in
    wrap config
        child
        (if shown then
            Just
                { mark =
                    Html.span
                        [ Internal.cls
                            [ "klar-indicator__mark"
                            , "klar-indicator__count"
                            , "klar-badge"
                            , "klar-badge--count"
                            , "klar-badge--" ++ Internal.toneSuffix config.tone
                            , "klar-badge--solid"
                            , "klar-badge--sm"
                            ]
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        [ Html.text text ]
                , label = Maybe.withDefault defaultLabel config.ariaLabel
                }

         else
            Nothing
        )


{-| A dot on the corner of an element, for "something new here" without a number. The
`Bool` says whether it is shown; draw the indicator also when it is `False`, so the
element stays the same element in the page.

    Indicator.dot [ Indicator.tone Primary ] model.hasNewOrders ordersLink

-}
dot : List Attribute -> Bool -> Html msg -> Html msg
dot attributes shown child =
    let
        config =
            configure attributes
    in
    wrap config
        child
        (if shown then
            Just
                { mark =
                    Html.span
                        [ Internal.cls
                            [ "klar-indicator__mark"
                            , "klar-indicator__dot"
                            , "klar-indicator__dot--" ++ Internal.toneSuffix config.tone
                            ]
                        , Attr.attribute "aria-hidden" "true"
                        ]
                        []
                , label =
                    Maybe.withDefault (Locale.pick config.locale { en = "New activity", nb = "Ny aktivitet" })
                        config.ariaLabel
                }

         else
            Nothing
        )


{-| The wrapper: the element, the mark on its corner and the text for screen readers.
The element is always the first child, so it is never rebuilt when the mark comes or
goes.
-}
wrap : Config -> Html msg -> Maybe { mark : Html msg, label : String } -> Html msg
wrap config child content =
    let
        { mark, text, hasMark } =
            case content of
                Just given ->
                    { mark = given.mark, text = given.label, hasMark = True }

                Nothing ->
                    { mark = Html.text "", text = "", hasMark = False }
    in
    Html.span
        [ Internal.cls
            [ "klar-indicator"
            , if config.bottom then
                "klar-indicator--bottom"

              else
                "klar-indicator--top"
            , if config.start then
                "klar-indicator--start"

              else
                "klar-indicator--end"
            ]
        , Internal.attrIf config.round (Internal.cls [ "klar-indicator--round" ])
        , Internal.attrIf (config.pulse && hasMark) (Internal.cls [ "klar-indicator--pulse" ])
        ]
        [ child
        , mark
        , case config.id of
            Just value ->
                Html.span [ Attr.id value, Attr.hidden True ] [ Html.text text ]

            Nothing ->
                if text == "" then
                    Html.text ""

                else
                    Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text text ]
        ]
