module Klar.Stat exposing
    ( view, row
    , Attribute, label, value, int, decimal, abbreviated, money, unit, caption, icon
    , delta, deltaBy, deltaPoints, change, moneyChange, deltaText, deltaLabel, lowerIsBetter, deltaTone
    , trend, trendTone
    , size, flat, onClick, href, id, settings
    , remote, onRetry
    )

{-| A KPI tile: one number with its label, the change since last time, a short
note and optionally a trend line.

Use when: a headline number is read at a glance on a dashboard or at the top of a page.
Do not use when: there are several label and value pairs, use `Klar.DescriptionList`, or one value against a scale, use `gauge` or `meter` from `Klar.Chart`.
Quick path: `view` with `label` and a number (`int`, `decimal`, `abbreviated`, `money`); data from the backend goes in through `remote` with `onRetry`.

    import Klar.Stat as Stat

    Stat.view
        [ Stat.label "Open orders"
        , Stat.int 1284
        , Stat.delta 4.2
        , Stat.deltaLabel "vs. last week"
        , Stat.trend [ 12, 14, 13, 17, 16, 19, 21 ]
        ]

    -- delivery time: down is good
    Stat.view
        [ Stat.label "Delivery time"
        , Stat.value "14"
        , Stat.unit "days"
        , Stat.delta -8.5
        , Stat.lowerIsBetter
        ]

    -- from the backend: model.shipments is a Remote { count : Int, change : Float }
    Stat.view
        [ Stat.label "Shipments"
        , Stat.onRetry Reload
        , Stat.remote model.shipments (\s -> [ Stat.int s.count, Stat.delta s.change ])
        ]

    -- tiles side by side
    Stat.row
        [ Stat.view [ Stat.label "Orders", Stat.int 1284 ]
        , Stat.view [ Stat.label "Revenue", Stat.abbreviated 4200000, Stat.unit "USD" ]
        ]

Give the number as `int`, `decimal`, `abbreviated` or `money` and the tile writes it with the
separators of the language of its `settings` (English by default: `1,284`, `4.2M`), or pass a
string you have formatted yourself to `value`. With `change` or `moneyChange` the tile already
has its number (`current`) and needs no other. A long number is set in a smaller type so that
it is always written out in full.

The change is a percentage (`delta`: `4.2` is shown as "+4.2%"), a difference
in the tile's own units (`deltaBy`: "+12") or, for a number that is itself a
rate, percentage points (`deltaPoints`: "+0.3 pp"). Its color follows
direction and meaning: up is good unless the tile says `lowerIsBetter`. The arrow
and a visually hidden word ("increase" or "decrease") carry the direction, so
color is never the only signal.

A tile from the backend (`remote`) can be loading (a skeleton in place of the
number) or failed (a short message with a retry link); both keep the label so the
layout does not jump. A tile with no number at all shows a dash, and screen
readers hear "No data".
With `href` the whole tile is a link to the page behind the number (a drill-down
that opens in a new tab with a middle click); with `onClick` it is a button, for an
action on the same page. Either way it can be reached and activated from the
keyboard, except while it shows a failure: then it is a plain block, and only its
retry button is a control.

    Stat.view
        [ Stat.label "Late orders"
        , Stat.int 12
        , Stat.href (Link.internal "/orders?status=late")
        ]


# Views

@docs view, row


# Content

@docs Attribute, label, value, int, decimal, abbreviated, money, unit, caption, icon


# Change since last time

@docs delta, deltaBy, deltaPoints, change, moneyChange, deltaText, deltaLabel, lowerIsBetter, deltaTone


# Trend

@docs trend, trendTone


# Look and behavior

@docs size, flat, onClick, href, id, settings


# Data from the backend

@docs remote, onRetry

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Link as Link
import Klar.Link.Destination as Destination
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Theme as Theme exposing (Size(..), Tone(..))


{-| A setting of a tile. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type Number
    = Raw String
    | Whole Int
    | Fixed Int Float
    | UpTo Int Float
    | Compact Float
    | Amount Money


{-| What the number of a change is: a percentage of the old value, a difference
in the tile's units, or percentage points.
-}
type DeltaKind
    = Relative
    | Absolute
    | Points


{-| What activating the tile does: send a message (a button) or follow a link.
-}
type Action msg
    = Send msg
    | Follow Link.Target


type State
    = Ready
    | Busy
    | Failed Problem


type alias Config msg =
    { label : String
    , value : Maybe Number

    -- the `current` of `change` or `moneyChange`, drawn when no number is given
    , current : Maybe Number
    , unit : Maybe String
    , delta : Maybe Float
    , deltaKind : DeltaKind
    , deltaText : Maybe String
    , deltaLabel : Maybe String
    , deltaTone : Maybe Tone
    , lowerIsBetter : Bool
    , caption : Maybe String
    , trend : List Float
    , trendTone : Tone
    , icon : Maybe Icon
    , size : Size
    , flat : Bool
    , action : Maybe (Action msg)
    , onRetry : Maybe msg
    , id : Maybe String
    , busy : Bool
    , failure : Maybe Problem
    , freshness : Freshness
    , locale : Locale
    , settings : Settings
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute apply) config -> apply config)
        { label = ""
        , value = Nothing
        , current = Nothing
        , unit = Nothing
        , delta = Nothing
        , deltaKind = Relative
        , deltaText = Nothing
        , deltaLabel = Nothing
        , deltaTone = Nothing
        , lowerIsBetter = False
        , caption = Nothing
        , trend = []
        , trendTone = Primary
        , icon = Nothing
        , size = Medium
        , flat = False
        , action = Nothing
        , onRetry = Nothing
        , id = Nothing
        , busy = False
        , failure = Nothing
        , freshness = Freshness.Fresh
        , locale = Locale.default
        , settings = Settings.default
        }
        attributes



-- ATTRIBUTES


{-| What the number is, in sentence case and without a colon: "Open orders". It
is the heading of the tile and stays on one line; a long label is cut with an
ellipsis and its full text is the tooltip. Default: empty.
-}
label : String -> Attribute msg
label text =
    Attribute (\config -> { config | label = text })


{-| The number as text that you have formatted yourself: `"1,284"`, `"87%"`,
`"14.5"`. To let the tile format it with the language of its `settings`, use `int`, `decimal`,
`abbreviated` or `money` instead. Without any of them the tile shows the `current` of its
`change` or `moneyChange`, and without that a dash.
-}
value : String -> Attribute msg
value text =
    Attribute (\config -> { config | value = Just (Raw text) })


{-| A whole number, written with the thousands separator of the language of the tile's `settings`:
`1284` is "1,284" in English.
-}
int : Int -> Attribute msg
int n =
    Attribute (\config -> { config | value = Just (Whole n) })


{-| A number with a fixed count of decimals, in the decimal and thousands
separators of the language of the tile's `settings`: `decimal 1 14.53` is "14.5" in English. The
number is rounded, not cut. A number that is not finite (NaN or infinity) is
shown as an en dash.
-}
decimal : Int -> Float -> Attribute msg
decimal decimals n =
    Attribute (\config -> { config | value = Just (Fixed decimals n) })


{-| An amount of money, written with the code of its currency in the conventions of the
language of the tile's `settings` (`NOK 1,234.50` in English, `1 234,50 NOK` in
Norwegian), exactly as `Money.toString` and `Table.money` write it, so one amount reads the
same in a tile and in the table below it. Use it instead of formatting the amount
yourself, so that money stays `Klar.Money` all the way to the screen. For the symbol of the
currency (`$1,234.50`), when the page has only one currency, use
`value (Money.toSymbolString locale amount)`.
-}
money : Money -> Attribute msg
money amount =
    Attribute (\config -> { config | value = Just (Amount amount) })


{-| A number that shortens itself when it is large: `12900` stays "12,900", but
`4200000` becomes "4.2M". Millions are written "M", billions "B" and trillions
"T" (English). Below a million the number is written in full, with at most one
decimal. A number that is not finite (NaN or infinity) is shown as an en dash.
-}
abbreviated : Float -> Attribute msg
abbreviated n =
    Attribute (\config -> { config | value = Just (Compact n) })


{-| A unit written after the number, smaller and muted: "days", "USD", "%".
-}
unit : String -> Attribute msg
unit text =
    Attribute (\config -> { config | unit = Just text })


{-| The change since last time, as a percentage: `4.2` is shown as "+4.2%" and
`-8` as "−8%" (with a true minus sign), rounded to one decimal. The sign picks the arrow and, together
with `lowerIsBetter`, the color. A change smaller than 0.05 counts as unchanged
and gets a dash. A value that is not a number (NaN or infinity) shows no change.
-}
delta : Float -> Attribute msg
delta percent =
    changeOf Relative percent


{-| The change since last time as a difference in the tile's own units: `12` is
shown as "+12" and `-3.5` as "−3.5", in the separators of the language of the `settings`. It is
written the way the tile writes its value: whole for `int`, with the same decimals
for `decimal` (`0.03` on a `decimal 2` tile is "+0.03"), abbreviated for
`abbreviated` ("+1.5M" next to "4.2M"), and otherwise rounded to one decimal. It
counts as unchanged (a dash) only when that writing rounds it to zero. Use it
when a percentage would mislead: "+12 orders" on a small count. The sign picks the
arrow and the color, as with `delta`; `delta`, `deltaBy` and `deltaPoints`
replace each other.

    Stat.view [ Stat.label "Open orders", Stat.int 112, Stat.deltaBy 12, Stat.deltaLabel "since Monday" ]

-}
deltaBy : Float -> Attribute msg
deltaBy difference =
    changeOf Absolute difference


{-| The change of a number that is itself a rate, in percentage points: a
conversion rate from 3.2% to 3.5% is `deltaPoints 0.3`, shown as "+0.3 pp"
("+0,3 p.p." in Norwegian). A relative change of a rate ("+9.4%") is almost never
what the reader thinks it is. The sign picks the arrow and the color, as with
`delta`.

    Stat.view [ Stat.label "Conversion", Stat.decimal 1 3.5, Stat.unit "%", Stat.deltaPoints 0.3 ]

-}
deltaPoints : Float -> Attribute msg
deltaPoints points =
    changeOf Points points


changeOf : DeltaKind -> Float -> Attribute msg
changeOf kind amount =
    Attribute
        (\config ->
            { config
                | delta =
                    if isNaN amount || isInfinite amount then
                        Nothing

                    else
                        Just amount
                , deltaKind = kind
            }
        )


{-| The change from a previous value to the current one, worked out for you: the
same as `delta` with the percentage `(current - previous) / |previous| * 100`. When
the previous value is 0 there is no percentage: two zeros are unchanged (a dash),
and from 0 to anything else no change is shown (use `deltaText "new"` to say so),
never `NaN` or infinity.

The tile shows `current` as its number when it is given no other (up to two decimals, in the
separators of the language), so this is a whole tile. A number of your own (`int`,
`decimal`, `abbreviated`, `money`, `value`) wins, whatever the order of the attributes.

    -- "150", +25%
    Stat.view [ Stat.label "Orders", Stat.change { current = 150, previous = 120 } ]

    -- "4.2M", +5%
    Stat.view
        [ Stat.label "Visits"
        , Stat.abbreviated 4200000
        , Stat.change { current = 4200000, previous = 4000000 }
        ]

    -- "3" and no change
    Stat.view [ Stat.label "Returns", Stat.change { current = 3, previous = 0 } ]

-}
change : { current : Float, previous : Float } -> Attribute msg
change values =
    withCurrent (UpTo 2 values.current) (percentBetween values)


{-| The percentage of a change, or no change at all from 0.
-}
percentBetween : { current : Float, previous : Float } -> Attribute msg
percentBetween values =
    if values.previous == 0 then
        if values.current == 0 then
            delta 0

        else
            Attribute identity

    else
        delta ((values.current - values.previous) / abs values.previous * 100)


withCurrent : Number -> Attribute msg -> Attribute msg
withCurrent number (Attribute apply) =
    Attribute (\config -> apply { config | current = Just number })


{-| The change between two amounts of money, as a percentage, worked out in minor
units: the same as `change`, and nothing is shown when the two are in different
currencies (a percentage of two currencies means nothing) or the previous amount
is zero.

As with `change`, the tile shows `current` as its number, written as `money` writes it,
unless it is given another, so no `money` is needed beside it:

    Stat.view
        [ Stat.label "Stock value"
        , Stat.moneyChange { current = stockValueNow, previous = stockValueLastWeek }
        , Stat.deltaLabel "vs. last week"
        ]

-}
moneyChange : { current : Money, previous : Money } -> Attribute msg
moneyChange values =
    withCurrent (Amount values.current)
        (if Money.currencyOf values.current == Money.currencyOf values.previous then
            percentBetween
                { current = toFloat (Money.toMinor values.current)
                , previous = toFloat (Money.toMinor values.previous)
                }

         else
            Attribute identity
        )


{-| The change as text of your own: "+12 orders". Pair it with `delta` to set
the arrow and the color; on its own the text is shown in neutral gray, without an
arrow.
-}
deltaText : String -> Attribute msg
deltaText text =
    Attribute (\config -> { config | deltaText = Just text })


{-| What the change is measured against: "vs. last week". It follows the change
and is only shown when there is one (`delta` or `deltaText`).
-}
deltaLabel : String -> Attribute msg
deltaLabel text =
    Attribute (\config -> { config | deltaLabel = Just text })


{-| Says that a decrease is the good direction, as with delivery times, error
rates and costs: a falling number is then green and a rising one red.
-}
lowerIsBetter : Attribute msg
lowerIsBetter =
    Attribute (\config -> { config | lowerIsBetter = True })


{-| Overrides the color of the change, whatever its direction. `Neutral` is gray,
`Success`, `Warning` and `Danger` are green, amber and red. The `Tone` type is
in [Klar.Theme](Klar-Theme).
-}
deltaTone : Tone -> Attribute msg
deltaTone value_ =
    Attribute (\config -> { config | deltaTone = Just value_ })


{-| A line of explanation under the number and its change: "Excluding returns".
-}
caption : String -> Attribute msg
caption text =
    Attribute (\config -> { config | caption = Just text })


{-| A small trend line under the tile, with the last values oldest first; about
12 is plenty. Nothing is drawn for fewer than two values. The line is a
`sparkline` from [Klar.Chart](Klar-Chart), and its accessible name is the label
followed by "trend".
-}
trend : List Float -> Attribute msg
trend values =
    Attribute (\config -> { config | trend = values })


{-| The color of the trend line. The default is `Primary` (blue).
-}
trendTone : Tone -> Attribute msg
trendTone value_ =
    Attribute (\config -> { config | trendTone = value_ })


{-| A small icon at the right end of the label line.
-}
icon : Icon -> Attribute msg
icon value_ =
    Attribute (\config -> { config | icon = Just value_ })


{-| The size of the number: `Small` (20px), `Medium` (26px, the default) or
`Large` (34px). The `Size` type is in [Klar.Theme](Klar-Theme). Without it the
size follows the density of the application (`Klar.Settings`): 20px when compact, 26px
when normal, 30px when comfortable.
-}
size : Size -> Attribute msg
size value_ =
    Attribute (\config -> { config | size = value_ })


{-| No border and no background, for a tile that sits inside a card or another
bordered container. Tiles in a `row` are already drawn without a border of their
own.
-}
flat : Attribute msg
flat =
    Attribute (\config -> { config | flat = True })


{-| Makes the whole tile a button that sends this message when it is clicked or
activated with the keyboard: for an action on the same page (filter the table
below, open a drawer). To go to another page use `href`, which can be opened in a
new tab. Without either the tile is a plain block; with both the last one wins.

A tile that shows a failure is a plain block too, whatever `onClick` says: its
"Try again" button must not sit inside another button, and there is nothing to
drill down into. The tile is a button again when the data is back.

-}
onClick : msg -> Attribute msg
onClick msg =
    Attribute (\config -> { config | action = Just (Send msg) })


{-| Makes the whole tile a link (`<a href>`) to the target: the page behind the
number, made with [Klar.Link](Klar-Link) (`Link.internal` for a page of the
application). It can be opened in a new tab with a middle click, and its name for
a screen reader is what the tile says (label, number, change).

    Stat.view
        [ Stat.label "Late orders"
        , Stat.int 12
        , Stat.href (Link.internal "/orders?status=late")
        ]

A tile that shows a failure, or old data with its own "Try again", is a plain block
like one with `onClick`: no control inside another. A link to another site
(`Link.external`) opens in a new tab and says so: a small external-link mark in
the corner, and "(opens in a new tab)" for screen readers. With both
`href` and `onClick` the last one wins.

-}
href : Link.Target -> Attribute msg
href target =
    Attribute (\config -> { config | action = Just (Follow target) })


{-| The message sent by the "Try again" link in the failure state. The link is
only shown when the problem is worth retrying (see `Klar.Remote.isRetryable` in
[Klar.Remote](Klar-Remote)).
-}
onRetry : msg -> Attribute msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The DOM id of the tile. A tile that is not a button can then take focus from a
command in every state (loading, failed, old data, drawn): the "Try again" link is
replaced when the request starts again and focus would fall back to the page, so
call [`Klar.focus`](Klar#focus) with this id in the same `update`
branch. The id must be unique on the page.
-}
id : String -> Attribute msg
id domId =
    Attribute (\config -> { config | id = Just domId })


{-| Takes the content of the tile from a `Remote`. While the data is `NotAsked`
or `Loading` the tile shows a skeleton, on `Failed` it shows the problem, and
when the data has arrived it applies the attributes that the function returns
for it. Data that is `Kept` stays on the tile: dimmed and busy while it is
refreshed, and with "Old data from 14:05" and a retry (`onRetry`) when the last
refresh failed. A tile with that retry is a plain block, like a failed tile. The
marker on a tile is not announced to a screen reader (a dashboard of tiles would
speak once per tile): show `Alert.stale` once on the page when data is old.

    Stat.view
        [ Stat.label "Shipments"
        , Stat.onRetry ReloadShipments
        , Stat.remote model.shipments (\s -> [ Stat.int s.count, Stat.delta s.change ])
        ]

Attributes that do not depend on the data, such as `label`, belong next to
`remote` in the list. Several tiles can read the same `Remote`, each taking its
own numbers from it.

-}
remote : Remote a -> (a -> List (Attribute msg)) -> Attribute msg
remote data toAttributes =
    Attribute
        (\config ->
            let
                ( settled, freshness ) =
                    Freshness.settle data
            in
            case settled of
                Remote.Loaded payload ->
                    List.foldl (\(Attribute apply) c -> apply c) { config | freshness = freshness } (toAttributes payload)

                Remote.Failed problem ->
                    { config | failure = Just problem }

                _ ->
                    { config | busy = True }
        )


{-| The settings of the application (`Klar.Settings`): the time zone of the time in
"Old data from 14:05", and the language of the built-in text ("Loading", "Try again"
and the hidden "increase" and "decrease") and of the number format (English by
default, see [Klar.Locale](Klar-Locale)). Without it the time is written in UTC and
ends in "UTC".

    Stat.settings model.settings

-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })



-- VIEW


{-| One tile. It is a plain block, a button when `onClick` is set or a link when
`href` is set (a tile that shows a failure is always a plain block).

    Stat.view [ Stat.label "Open orders", Stat.int 1284 ]

-}
view : List (Attribute msg) -> Html msg
view attributes =
    let
        config =
            configure attributes

        -- A tile that has failed is a plain block, not a button: its retry
        -- button must not sit inside another button (nested controls are
        -- invalid, and a click on retry would also send the tile's message),
        -- and a failure has nothing to drill down into.
        state =
            case config.failure of
                Just problem ->
                    Failed problem

                Nothing ->
                    if config.busy then
                        Busy

                    else
                        Ready

        -- Old data with its own retry button is a plain block for the same reason.
        retryInside =
            case ( config.freshness, config.onRetry ) of
                ( Freshness.Stale old, Just _ ) ->
                    Remote.isRetryable old.problem

                _ ->
                    False

        action =
            case state of
                Failed _ ->
                    Nothing

                _ ->
                    if retryInside then
                        Nothing

                    else
                        config.action

        -- A link to another site opens a new tab; a file to save never does.
        opensTab =
            case action of
                Just (Follow target) ->
                    Destination.fileName target == Nothing && Destination.opensInNewTab target

                _ ->
                    False

        classNames =
            Internal.cls
                [ "klar-stat"
                , "klar-stat--" ++ Internal.sizeSuffix config.size
                , if config.flat then
                    "klar-stat--flat"

                  else
                    ""
                , if action /= Nothing then
                    "klar-stat--interactive"

                  else
                    ""
                ]

        content =
            [ Html.span [ Internal.cls [ "klar-stat__head" ] ]
                [ Html.span [ Internal.cls [ "klar-stat__label" ], Attr.title config.label ] [ Html.text config.label ]
                , if config.icon == Nothing && not opensTab then
                    Html.text ""

                  else
                    -- The tile's own icon, then the mark of a link that opens a new
                    -- tab (as `Klar.Link` draws one): sighted users see what the
                    -- hidden "(opens in a new tab)" says.
                    Html.span [ Internal.cls [ "klar-stat__icon" ] ]
                        [ Internal.viewMaybe Icon.view config.icon
                        , Internal.viewIf opensTab
                            (Html.span [ Internal.cls [ "klar-stat__external" ], Attr.attribute "aria-hidden" "true" ]
                                [ Icon.sized Icon.Small Icon.externalLink ]
                            )
                        ]
                ]
            , case state of
                Busy ->
                    Html.span [ Internal.cls [ "klar-stat__body" ], Attr.attribute "aria-busy" "true" ]
                        [ Html.span [ Internal.cls [ "klar-stat__skeleton" ] ] [ Skeleton.block (skeletonHeight config.size) ]
                        , Html.span [ Internal.cls [ "klar-stat__skeleton", "klar-stat__skeleton--short" ] ] [ Skeleton.line 100 ]
                        ]

                Failed problem ->
                    Html.span [ Internal.cls [ "klar-stat__body" ] ] [ viewFailure config problem ]

                Ready ->
                    Html.span [ Internal.cls [ "klar-stat__body", Freshness.className config.freshness ], Freshness.busyAttr config.freshness ]
                        [ viewValue config
                        , viewDelta config
                        , Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-stat__caption" ] ] [ Html.text text ]) config.caption
                        , viewTrend config
                        , -- klar-rules: verified inside the tile body, the same element in every freshness
                          Freshness.notice
                            { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = True }
                            config.freshness
                        ]
            , -- One polite live region in every state, there before its text
              -- changes, so that "Loading" and a failure are announced (a region
              -- that appears with its text already in it often is not).
              Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                [ Html.text
                    (case state of
                        Busy ->
                            Locale.pick config.locale { nb = "Laster", en = "Loading" }

                        Failed problem ->
                            Remote.title config.locale problem

                        Ready ->
                            ""
                    )
                ]
            ]
    in
    case action of
        Just (Send msg) ->
            Html.button
                [ classNames
                , Attr.type_ "button"
                , Events.onClick msg
                , Internal.idMaybe config.id
                ]
                content

        Just (Follow target) ->
            Html.a
                [ classNames
                , Destination.hrefAttribute target
                , Internal.attrMaybe (Attr.attribute "download") (Destination.fileName target)
                , Internal.attrIf opensTab (Attr.attribute "target" "_blank")
                , Internal.attrIf opensTab (Attr.attribute "rel" "noopener noreferrer")
                , Internal.idMaybe config.id
                ]
                (content
                    ++ [ Internal.viewIf opensTab
                            (Html.span [ Internal.cls [ "klar-sr-only" ] ]
                                [ Html.text (" " ++ Locale.pick config.locale Destination.opensInNewTabText) ]
                            )
                       ]
                )

        Nothing ->
            Html.div
                [ classNames
                , Internal.idMaybe config.id
                , Internal.attrIf (config.id /= Nothing) (Attr.tabindex -1)
                ]
                content


skeletonHeight : Size -> Int
skeletonHeight value_ =
    case value_ of
        Small ->
            20

        Medium ->
            26

        Large ->
            34


viewValue : Config msg -> Html msg
viewValue config =
    case numberOf config of
        Nothing ->
            -- No number is a state of its own, never an empty tile.
            Html.span [ Internal.cls [ "klar-stat__figure" ] ]
                [ Html.span [ Internal.cls [ "klar-stat__value", "klar-stat__value--missing" ], Attr.attribute "aria-hidden" "true" ] [ Html.text missingNumber ]
                , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Locale.pick config.locale { nb = "Ingen data", en = "No data" }) ]
                ]

        Just number ->
            let
                shown =
                    numberText config.locale number

                -- A long number gets a smaller type size, so that it is always
                -- written out in full: a cut-off number is a wrong number.
                lengthClass =
                    if String.length shown > 15 then
                        "klar-stat__value--xlong"

                    else if String.length shown > 11 then
                        "klar-stat__value--long"

                    else
                        ""
            in
            Html.span [ Internal.cls [ "klar-stat__figure" ] ]
                [ Html.span [ Internal.cls [ "klar-stat__value", lengthClass ], Attr.title shown ] [ Html.text shown ]
                , Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-stat__unit" ] ] [ Html.text text ]) config.unit
                ]


{-| The number of the tile: the one given, whatever the order of the attributes, or else the
`current` of a change.
-}
numberOf : Config msg -> Maybe Number
numberOf config =
    case config.value of
        Just number ->
            Just number

        Nothing ->
            config.current


numberText : Locale -> Number -> String
numberText loc number =
    case number of
        Raw text ->
            text

        Whole n ->
            Format.int loc n

        Fixed decimals n ->
            if isFinite n then
                Format.decimal loc decimals n

            else
                missingNumber

        UpTo decimals n ->
            if isFinite n then
                Format.decimalUpTo loc decimals n

            else
                missingNumber

        Compact n ->
            if isFinite n then
                compactText loc n

            else
                missingNumber

        Amount amount ->
            Money.toString loc amount


{-| An en dash: what a number is shown as when it is not finite (NaN or
infinity), instead of text such as "NaN.NaN".
-}
missingNumber : String
missingNumber =
    "–"


isFinite : Float -> Bool
isFinite n =
    not (isNaN n || isInfinite n)


compactText : Locale -> Float -> String
compactText loc n =
    let
        a =
            abs n

        scaled divisor suffix =
            trimZeros loc (Format.decimal loc 1 (n / divisor)) ++ suffix

        -- 999 960 000 would be written "1,000M": it rounds up to the next unit.
        roundsUp divisor =
            toFloat (round (a / divisor * 10)) / 10 >= 1000

        billions =
            scaled 1.0e12 (Locale.pick loc { nb = " bill.", en = "T" })

        milliards =
            scaled 1.0e9 (Locale.pick loc { nb = " mrd.", en = "B" })

        millions =
            scaled 1.0e6 (Locale.pick loc { nb = " mill.", en = "M" })
    in
    if a >= 1.0e15 then
        -- Beyond what the unit names and the number formatting can carry.
        String.fromFloat n

    else if a >= 1.0e12 then
        billions

    else if a >= 1.0e9 then
        if roundsUp 1.0e9 then
            billions

        else
            milliards

    else if a >= 1.0e6 then
        if roundsUp 1.0e6 then
            milliards

        else
            millions

    else if abs (a - toFloat (round a)) < 1.0e-9 then
        Format.int loc (round n)

    else
        trimZeros loc (Format.decimal loc 1 n)


trimZeros : Locale -> String -> String
trimZeros loc text =
    let
        separator =
            Locale.decimalSeparator loc

        dropZeros s =
            if String.endsWith "0" s then
                dropZeros (String.dropRight 1 s)

            else
                s
    in
    case String.split separator text of
        [ whole, fraction ] ->
            let
                kept =
                    dropZeros fraction
            in
            if kept == "" then
                whole

            else
                whole ++ separator ++ kept

        _ ->
            text


type Direction
    = Up
    | Down
    | Level


viewDelta : Config msg -> Html msg
viewDelta config =
    case ( config.delta, config.deltaText ) of
        ( Nothing, Nothing ) ->
            Html.text ""

        ( maybeDelta, maybeText ) ->
            let
                direction =
                    case maybeDelta of
                        Just d ->
                            if isUnchanged config d then
                                Level

                            else if d > 0 then
                                Up

                            else
                                Down

                        Nothing ->
                            Level

                good =
                    case direction of
                        Up ->
                            not config.lowerIsBetter

                        Down ->
                            config.lowerIsBetter

                        Level ->
                            True

                tone =
                    case config.deltaTone of
                        Just t ->
                            t

                        Nothing ->
                            case direction of
                                Level ->
                                    Neutral

                                _ ->
                                    if good then
                                        Success

                                    else
                                        Danger

                text =
                    case ( maybeText, maybeDelta ) of
                        ( Just custom, _ ) ->
                            custom

                        ( Nothing, Just d ) ->
                            case config.deltaKind of
                                Relative ->
                                    signedPercent config.locale d

                                Absolute ->
                                    signedLikeValue config d

                                Points ->
                                    signedNumber config.locale d ++ Locale.pick config.locale { nb = "\u{00A0}p.p.", en = "\u{00A0}pp" }

                        ( Nothing, Nothing ) ->
                            ""

                directionWord =
                    case ( maybeDelta, direction ) of
                        ( Nothing, _ ) ->
                            ""

                        ( _, Up ) ->
                            Locale.pick config.locale { nb = "økning", en = "increase" }

                        ( _, Down ) ->
                            Locale.pick config.locale { nb = "nedgang", en = "decrease" }

                        ( _, Level ) ->
                            Locale.pick config.locale { nb = "uendret", en = "unchanged" }
            in
            Html.span [ Internal.cls [ "klar-stat__change" ] ]
                [ Html.span
                    [ Internal.cls [ "klar-stat__delta", "klar-stat__delta--" ++ Internal.toneSuffix tone ] ]
                    [ case ( maybeDelta, direction ) of
                        ( Nothing, _ ) ->
                            Html.text ""

                        ( _, Up ) ->
                            Icon.sized Icon.ExtraSmall Icon.arrowUp

                        ( _, Down ) ->
                            Icon.sized Icon.ExtraSmall Icon.arrowDown

                        ( _, Level ) ->
                            Icon.sized Icon.ExtraSmall Icon.minus
                    , Html.span [ Internal.cls [ "klar-tabular" ] ] [ Html.text text ]
                    , Internal.viewIf (directionWord /= "") (Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (", " ++ directionWord) ])
                    ]
                , Internal.viewMaybe (\t -> Html.span [ Internal.cls [ "klar-stat__delta-label" ] ] [ Html.text t ]) config.deltaLabel
                ]


{-| Whether a change is shown as no change. A percentage or percentage points is
written with one decimal, so below 0.05 it is 0. A difference (`deltaBy`) is
written the way the tile writes its value, and is no change only when that
writing rounds it to zero: 0.03 on a tile of `decimal 2` is a change.
-}
isUnchanged : Config msg -> Float -> Bool
isUnchanged config d =
    case ( config.deltaKind, config.value ) of
        ( Absolute, Just (Whole _) ) ->
            round (abs d) == 0

        ( Absolute, Just (Fixed decimals _) ) ->
            round (abs d * 10 ^ toFloat (clamp 0 10 decimals)) == 0

        ( Absolute, Just (Compact _) ) ->
            d == 0

        _ ->
            abs d < 0.05


{-| A `deltaBy` difference, written the way the tile writes its value: whole for
`int`, with the same decimals for `decimal`, abbreviated for `abbreviated`, and
otherwise rounded to one decimal. "+12", "−0.03", "+1.5M".
-}
signedLikeValue : Config msg -> Float -> String
signedLikeValue config d =
    let
        signed body =
            if isUnchanged config d then
                body

            else if d > 0 then
                "+" ++ body

            else
                "−" ++ body
    in
    case config.value of
        Just (Whole _) ->
            signed (Format.int config.locale (round (abs d)))

        Just (Fixed decimals _) ->
            signed (Format.decimal config.locale decimals (abs d))

        Just (Compact _) ->
            signed (compactText config.locale (abs d))

        _ ->
            signedNumber config.locale d


{-| "+4,2 %", "−8 %", "0 %".
-}
signedPercent : Locale -> Float -> String
signedPercent loc d =
    signedNumber loc d ++ Locale.pick loc { nb = "\u{00A0}%", en = "%" }


{-| "+12", "−3.5", "0": rounded to one decimal, with a true minus sign.
-}
signedNumber : Locale -> Float -> String
signedNumber loc d =
    let
        rounded =
            toFloat (round (abs d * 10)) / 10

        body =
            trimZeros loc (Format.decimal loc 1 rounded)
    in
    if rounded == 0 then
        body

    else if d > 0 then
        "+" ++ body

    else
        "−" ++ body


viewTrend : Config msg -> Html msg
viewTrend config =
    if List.length config.trend < 2 then
        Html.text ""

    else
        Html.span [ Internal.cls [ "klar-stat__trend" ] ]
            [ Chart.sparkline
                [ Chart.area
                , Chart.height 32
                , Chart.tone config.trendTone
                , Chart.settings (Settings.withLocale config.locale config.settings)
                , Chart.ariaLabel
                    (config.label ++ ": " ++ Locale.pick config.locale { nb = "utvikling", en = "trend" })
                ]
                config.trend
            ]


viewFailure : Config msg -> Problem -> Html msg
viewFailure config problem =
    Html.span [ Internal.cls [ "klar-stat__failure" ] ]
        [ Html.span [ Internal.cls [ "klar-stat__failure-text" ] ]
            [ Icon.view Icon.errorCircle
            , Html.span [ Attr.title (Maybe.withDefault (Remote.title config.locale problem) (Remote.detail config.locale problem)) ] [ Html.text (Remote.title config.locale problem) ]
            ]
        , case ( config.onRetry, Remote.isRetryable problem ) of
            ( Just msg, True ) ->
                Button.view
                    [ Button.link
                    , Button.small
                    , Button.onClick msg
                    , Button.icon Icon.refresh
                    , Button.loading (Remote.isRefreshing (Remote.Failed problem))
                    ]
                    (Locale.pick config.locale { nb = "Prøv igjen", en = "Try again" })

            _ ->
                Html.text ""
        ]


{-| Tiles side by side in one bordered strip, divided by hairlines. Each tile is
at least 200px wide, so they wrap onto new lines in narrow containers. When one of the numbers
is long enough to be set smaller, all numbers of the row take that size.

    Stat.row
        [ Stat.view [ Stat.label "Orders", Stat.int 1284 ]
        , Stat.view [ Stat.label "Customers", Stat.int 312 ]
        ]

-}
row : List (Html msg) -> Html msg
row tiles =
    Html.div [ Internal.cls [ "klar-stat-row" ] ] tiles
