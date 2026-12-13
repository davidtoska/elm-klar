module Klar.Chart.Keys exposing (Keys, frameLabel, keyed, keys, legendKeys, slotAttributes)

{-| The keyboard path through a chart: one Tab stop per plot, the arrow keys walk its
categories, points or cells.

**How.** `Chart` is stateless, so it can neither move focus (a `Cmd`) nor remember a
cursor. Each category gets a visually hidden native radio button (`klar-chart__key`)
right before its slot; all of a plot's radios share one `name`. The browser then does
the work with no state in Elm: the group is one Tab stop, the arrow keys move focus
and the checked state from radio to radio, and the checked radio is where Tab comes
back to. Elm never writes `checked`, so a new view never resets the browser's cursor.

  - What a screen reader hears is the radio's `aria-label`: the category's tooltip
    in words ("Mar. Revenue: 12. Cost: 8"), then "radio button, 3 of 12".
  - What a sighted keyboard user sees comes from the stylesheet:
    `.klar-chart__key:focus-visible + .klar-chart__slot` draws the slot as a hovered
    one, with its tooltip and a focus ring. A button slot's tooltip is its `data-tip`;
    a slot that is not a button carries it as `data-keytip`, because a `data-tip` would
    also show the library's generic hover tooltip beside its native `title`.
  - Enter and Space send the chart's `onSelect` message for that category; the arrow
    keys never do (a range input or a radio's own `change` would fire on every arrow).
    A held key sends it once: repeated keydowns (`repeat`) are ignored.
  - "Checked" is the browser's keyboard cursor, not the application's selection. With
    `onSelect` the plot's group label ends in a short hint ("Arrow keys move, Enter
    selects") so a screen reader user knows that moving is not selecting.
  - The slots leave the Tab order (`tabindex="-1"`). A slot that is a button stays in
    the accessibility tree: a screen reader in browse mode, VoiceOver and touch
    readers activate with a synthetic click, which never reaches the radio's keydown,
    so they need the button itself. A slot that is not a button is `aria-hidden`: the
    radio says the same.
  - The radios have a `form` attribute naming an id that no element has (the group
    name plus `-no-form`). A form-associated element whose `form` attribute names no
    form has no form owner at all, so a chart inside a form never submits it on Enter
    and adds nothing to its data. There is no other markup that keeps an input out of
    an enclosing form: forms cannot nest.
  - One category has no radios: its slot stays an ordinary button (or nothing).

The arrow keys move in the browser's radio order: Right and Down go to the next radio
in document order, Left and Up to the previous one, and in a right-to-left page the
browser swaps Left and Right as it does for any radio group. They wrap from the last
category to the first, and Home, End, Page Up and Page Down do not move (a radio
group has no such keys). Giving them a meaning would need focus on another radio,
which only a `Cmd` (`Browser.Dom.focus`) can do: a keydown decoder can read the
event but never call `focus()`, `autofocus` works once per page, and a fragment link
that focuses its target needs a click. With no state and no message of its own the
chart cannot send that `Cmd`, and it cannot even cancel the page scroll those keys
make, because `preventDefault` from Elm needs a message to send. Chart libraries
with a keyboard cursor (the accessibility modules of Highcharts and AG Charts) keep
it in JavaScript and move focus themselves on every key. A bucketed line
(`Klar.Chart.Buckets`) is no different: one radio per bucket, walked in order.
A heat map's cells are one line too, row by row: Up and Down move one cell, not one
row. Moving by a row (the WAI-ARIA grid pattern) needs a focus `Cmd` on each arrow key,
which a stateless view cannot send, and the library has no JavaScript to do it in the
page; a keydown decoder can only read the event, never focus another radio.

The `name` of a plot's group is the chart's `id` when it has one, otherwise a hash of
its title, label, kind, count and all of its tooltips: two charts with exactly the
same data and no id would share one group.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar.Chart.Texts exposing (texts)
import Klar.Chart.Types exposing (Config)
import Klar.Internal as Internal
import Klar.Internal.Event as Event


{-| The keys of one plot: whether it has them (two categories or more) and the
`name` its radios share.
-}
type alias Keys =
    { on : Bool
    , group : String
    }


{-| The keys of a plot of `count` categories. `tips` gives every string that tells
this plot from another with the same title (all its tooltips, say); it is only
called when the chart has no `id` and two categories or more.
-}
keys : Config msg -> String -> Int -> (() -> List String) -> Keys
keys config kind count tips =
    { on = count >= 2
    , group =
        case config.id of
            Just id ->
                id ++ "-keys"

            Nothing ->
                if count >= 2 then
                    "chart-keys-"
                        ++ String.fromInt
                            (hash
                                (String.join "\n"
                                    (kind
                                        :: Maybe.withDefault "" config.title
                                        :: Maybe.withDefault "" config.ariaLabel
                                        :: String.fromInt count
                                        :: tips ()
                                    )
                                )
                            )

                else
                    ""
    }


{-| The keys of a legend whose entries are buttons: on with two buttons or more.
The group is the chart's `id` plus `-legend-keys` when it has one.
-}
legendKeys : Maybe String -> List String -> Int -> Keys
legendKeys id labels buttons =
    { on = buttons >= 2
    , group =
        case id of
            Just given ->
                given ++ "-legend-keys"

            Nothing ->
                "chart-keys-" ++ String.fromInt (hash (String.join "\n" ("legend" :: labels)))
    }


{-| The plot's group label: with keys and `onSelect`, the summary ends in a hint
that the arrow keys move and Enter selects.
-}
frameLabel : Config msg -> Keys -> String -> String
frameLabel config k label =
    if k.on && config.onSelect /= Nothing then
        label ++ ". " ++ (texts config.locale).keysHint

    else
        label


{-| A slot with its radio before it, in a wrapper with `display: contents` (so the
slot keeps its place in the grid of slots). Without keys, the slot alone.
-}
keyed : Keys -> String -> Maybe msg -> Html msg -> Html msg
keyed k tip select slot =
    if k.on then
        Html.div [ Internal.cls [ "klar-chart__keyed" ] ]
            [ Html.input
                [ Attr.type_ "radio"
                , Internal.cls [ "klar-chart__key" ]
                , Attr.name k.group
                , Attr.attribute "form" (k.group ++ "-no-form")
                , Attr.attribute "aria-label" (spoken tip)
                , case select of
                    Just msg ->
                        Event.preventDefaultOn "keydown"
                            (Decode.map2 Tuple.pair
                                (Decode.field "key" Decode.string)
                                (Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ])
                                |> Decode.andThen
                                    (\( key, repeat ) ->
                                        if (key == "Enter" || key == " ") && not repeat then
                                            Decode.succeed ( msg, True )

                                        else
                                            Decode.fail "not a selecting key"
                                    )
                            )

                    Nothing ->
                        Internal.noAttr
                ]
                []
            , slot
            ]

    else
        slot


{-| The attributes a button slot takes when the radios speak for it: out of the Tab
order, but still in the accessibility tree, so that a screen reader's or a touch
reader's synthetic click reaches it.
-}
slotAttributes : Keys -> List (Html.Attribute msg)
slotAttributes k =
    if k.on then
        [ Attr.tabindex -1 ]

    else
        []


{-| A tooltip as one line of speech: its lines become sentences.
-}
spoken : String -> String
spoken tip =
    String.join ". " (String.lines tip)


{-| A small string hash (djb2), kept under 2^31.
-}
hash : String -> Int
hash text =
    String.foldl (\c h -> modBy 2147483647 (h * 33 + Char.toCode c)) 5381 text
