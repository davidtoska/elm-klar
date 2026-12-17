module Klar.Chart.Shared exposing (..)

{-| Shared chart state shells, category interaction, legends, accessible data tables and plot pieces.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Chart.Buckets as Buckets
import Klar.Chart.Config exposing (area, ariaLabel, categories, centerCaption, centerLabel, configure, dates, description, emptyText, height, heightOf, hideLegend, horizontal, id, includeZero, legend, locale, maxLabels, onRetry, onSelect, pointsOnHover, range, selectable, settings, showLegend, stacked, thresholds, title, tone, unit, valueFormat, valueLabels, width, yMax, yMin, zoneToneFor)
import Klar.Chart.Data exposing (byCategory, byDate, dashed, noData, segment, segmentSlot, segmentTone, series, seriesMaybe, withSlot, withTone)
import Klar.Chart.Keys as Keys exposing (Keys)
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Texts exposing (referenceName, referenceSentence, summaryLine, texts)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Reference, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Skeleton as Skeleton


{-| A category button: its click, and its values as the accessible name and the
tooltip. Without `onSelect` the category is a plain element with a native tooltip.
The tooltip of a category in the first or last third of the plot is aligned with
its start or its end, so it stays over the chart instead of sticking out past it.
-}
categoryElement : Config msg -> Keys -> Int -> Int -> String -> List (Html.Attribute msg) -> List (Html msg) -> Html msg
categoryElement config k count index tip attributes children =
    categoryElementAt config k count index index tip attributes children


{-| A category button whose place along the axis is not its index: `place` is its place from the
left (the tooltip alignment), `index` is what `onSelect` sends (the position in the application's
list). Used when dates are placed in time order. With keys (two categories or more) the
category comes after its radio (`Klar.Chart.Keys`) and leaves the Tab order.
-}
categoryElementAt : Config msg -> Keys -> Int -> Int -> Int -> String -> List (Html.Attribute msg) -> List (Html msg) -> Html msg
categoryElementAt config k count place index tip attributes children =
    Keys.keyed k tip (Maybe.map (\toMsg -> toMsg index) config.onSelect) <|
        categorySlot config k count place index tip attributes children


categorySlot : Config msg -> Keys -> Int -> Int -> Int -> String -> List (Html.Attribute msg) -> List (Html msg) -> Html msg
categorySlot config k count place index tip attributes children =
    let
        align =
            if 3 * place < count - 1 then
                "klar-chart__slot--tip-start"

            else if 3 * place > 2 * (count - 1) then
                "klar-chart__slot--tip-end"

            else
                ""
    in
    case config.onSelect of
        Just toMsg ->
            Html.button
                ([ Attr.type_ "button"
                 , Internal.cls [ "klar-chart__slot", "klar-chart__slot--button", align ]
                 , Events.onClick (toMsg index)
                 , Attr.attribute "aria-label" (String.join ". " (String.lines tip))
                 , Attr.attribute "data-tip" tip
                 ]
                    ++ Keys.slotAttributes k
                    ++ attributes
                )
                children

        Nothing ->
            if k.on then
                Html.div
                    ([ Internal.cls [ "klar-chart__slot", align ]
                     , Attr.title tip
                     , Attr.attribute "data-keytip" tip
                     , Attr.attribute "aria-hidden" "true"
                     ]
                        ++ attributes
                    )
                    children

            else
                Html.div (Internal.cls [ "klar-chart__slot" ] :: Attr.title tip :: attributes) children


stateOf : Config msg -> State
stateOf config =
    case config.failure of
        Just problem ->
            Failed problem

        Nothing ->
            if config.busy then
                Busy

            else
                Ready


withState : Config msg -> String -> Int -> Bool -> (() -> Html msg) -> Html msg
withState config kind placeholderHeight hasData body =
    let
        t =
            texts config.locale

        -- the one status region of the chart, drawn in every state: it says the
        -- loading or the failure title and is empty otherwise (AGENTS.md rule 4)
        live =
            case stateOf config of
                Busy ->
                    t.loading

                Failed problem ->
                    Remote.title config.locale problem

                Ready ->
                    ""
    in
    -- the same root in every state, with the status region as its first child
    Html.div
        [ Internal.cls [ "klar-chart-state" ]
        , Internal.idMaybe config.id
        , Internal.attrIf (config.id /= Nothing) (Attr.tabindex -1)
        ]
        [ Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text live ]
        , withStateInside config kind placeholderHeight hasData body
        ]


withStateInside : Config msg -> String -> Int -> Bool -> (() -> Html msg) -> Html msg
withStateInside config kind placeholderHeight hasData body =
    let
        t =
            texts config.locale
    in
    case stateOf config of
        Busy ->
            shell config
                kind
                [ ( "aria-busy", "true" ) ]
                [ header config
                , Skeleton.block placeholderHeight
                ]

        Failed problem ->
            shell config
                kind
                []
                [ header config
                , ErrorState.view
                    (List.filterMap identity
                        [ Just ErrorState.compact
                        , Just ErrorStateSetup.silent
                        , Just (ErrorState.settings (Settings.default |> Settings.withLocale config.locale))
                        , Maybe.map ErrorState.onRetry config.onRetry
                        ]
                    )
                    problem
                ]

        Ready ->
            if hasData then
                if config.fromRemote then
                    -- The same elements around the chart whether the data is
                    -- fresh, refreshing or old, so that focus on a category
                    -- button survives a refresh.
                    Html.div
                        [ Internal.cls [ "klar-chart-fresh", Freshness.className config.freshness ]
                        , Freshness.busyAttr config.freshness
                        ]
                        [ -- klar-rules: verified the chart frame is the same element fresh, refreshing and old
                          Freshness.notice
                            { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
                            config.freshness
                        , body ()
                        ]

                else
                    body ()

            else
                shell config
                    kind
                    []
                    [ header config
                    , EmptyState.view
                        [ EmptyState.compact
                        , EmptyState.icon Icon.barChart
                        , EmptyState.title (Maybe.withDefault t.noData config.emptyText)
                        ]
                    ]


shell : Config msg -> String -> List ( String, String ) -> List (Html msg) -> Html msg
shell config kind extra children =
    Html.figure
        ([ Internal.cls [ "klar-chart", "klar-chart--" ++ kind ]
         , case config.width of
            Just pixels ->
                Internal.styleVars [ ( "--klar-chart-w", Internal.px pixels ) ]

            Nothing ->
                Internal.noAttr
         ]
            ++ List.map (\( k, v ) -> Attr.attribute k v) extra
        )
        children


header : Config msg -> Html msg
header config =
    case ( config.title, config.description ) of
        ( Nothing, Nothing ) ->
            Html.text ""

        _ ->
            Html.figcaption [ Internal.cls [ "klar-chart__caption" ] ]
                [ Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-chart__title" ] ] [ Html.text text ]) config.title
                , Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-chart__description" ] ] [ Html.text text ]) config.description
                ]


maskLayer : List String -> String -> Html msg
maskLayer classNames url =
    Html.span
        [ Internal.cls classNames
        , Internal.styleVars [ ( "--klar-mask", url ) ]
        , Attr.attribute "aria-hidden" "true"
        ]
        []


{-| A gridline across the plot at `position` percent.
-}
gridLine : Bool -> String -> Float -> Html msg
gridLine vertical className position =
    Html.div
        [ Internal.cls
            [ className
            , if vertical then
                className ++ "--v"

              else
                ""
            ]
        , Internal.styleVars
            [ ( if vertical then
                    "left"

                else
                    "top"
              , pct position
              )
            ]
        , Attr.attribute "aria-hidden" "true"
        ]
        []


{-| The legend. Entries with a message are buttons; two or more of them share one
Tab stop through radios (`Klar.Chart.Keys`), the buttons themselves stay clickable.
-}
legendView : Maybe String -> String -> List (LegendItem msg) -> Html msg
legendView id shape items =
    let
        k =
            Keys.legendKeys id
                (List.map (\item -> item.label ++ " " ++ item.detail) items)
                (List.length (List.filter (\item -> item.select /= Nothing) items))

        spokenOf item =
            if item.detail == "" then
                item.label

            else
                item.label ++ "\n" ++ item.detail
    in
    Html.ul [ Internal.cls [ "klar-chart__legend" ] ]
        (List.map
            (\item ->
                let
                    content =
                        [ Html.span
                            [ Internal.cls
                                [ "klar-chart__swatch"
                                , "klar-chart__swatch--" ++ shape
                                , item.cls
                                , item.shape
                                , if item.dashed then
                                    "klar-chart__swatch--dashed"

                                  else
                                    ""
                                ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            []
                        , Html.span [ Internal.cls [ "klar-chart__legend-label" ], Attr.title item.label ] [ Html.text item.label ]
                        , if item.detail == "" then
                            Html.text ""

                          else
                            Html.span [ Internal.cls [ "klar-chart__legend-detail", "klar-tabular" ] ] [ Html.text item.detail ]
                        ]
                in
                case item.select of
                    Just msg ->
                        -- A selectable slice: the legend item is its button, so
                        -- the keyboard reaches every slice.
                        Html.li [ Internal.cls [ "klar-chart__legend-entry" ] ]
                            [ Keys.keyed k (spokenOf item) (Just msg) <|
                                Html.button
                                    ([ Attr.type_ "button"
                                     , Internal.cls [ "klar-chart__legend-item", "klar-chart__legend-item--button" ]
                                     , Events.onClick msg
                                     ]
                                        ++ Keys.slotAttributes k
                                    )
                                    content
                            ]

                    Nothing ->
                        Html.li [ Internal.cls [ "klar-chart__legend-item" ] ] content
            )
            items
        )


{-| The most rows the hidden data table holds: the size above which a line stops
having a slot per category (`Klar.Chart.Buckets.threshold`). Past it the table ends
in a note of how many rows are left out.
-}
tableAllRows : Int
tableAllRows =
    Buckets.threshold


{-| The same numbers as a visually hidden table, for screen readers: one table with
every row, up to `tableAllRows`, so a reader's table keys walk all of them and the
reader announces the real row count (as the Highcharts accessibility module, whose
data table lists every point).

Why one table and no paging: the rows are built and diffed by Elm on every view
whatever is shown of them, so hiding some (an earlier version put the rows past 120
behind a native `<details>`) saved no Elm work, only the browser's layout of rows in
a clipped 1px box. Measured in Chromium (Dec 2026, inserting the table and forcing
layout, best of 15): 168 rows of 4 series 3.4 ms as one table, 3.5 ms split; 1,000
rows of 4 series 24 ms as one table, 5 ms split, and 1.4 ms to lay out again when a
cell changes (a data refresh, when Elm diffs every row anyway). What the split cost
was real: table navigation stopped at row 120 and the rest needed a hidden
disclosure found in browse mode. The bound is there for render cost: a line longer
than it is drawn from buckets anyway, and its table would be thousands of rows
built and diffed on every view.

-}
dataTable : Config msg -> List String -> List (List String) -> Html msg
dataTable config headers rows =
    let
        t =
            texts config.locale

        total =
            List.length rows

        shown =
            List.take tableAllRows rows

        left =
            total - List.length shown

        name =
            Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ])

        head =
            Html.thead []
                [ Html.tr [] (List.map (\h -> Html.th [ Attr.attribute "scope" "col" ] [ Html.text h ]) headers) ]

        body part =
            Html.tbody []
                (List.map
                    (\cells ->
                        case cells of
                            firstCell :: rest ->
                                Html.tr []
                                    (Html.th [ Attr.attribute "scope" "row" ] [ Html.text firstCell ]
                                        :: List.map (\c -> Html.td [] [ Html.text c ]) rest
                                    )

                            [] ->
                                Html.tr [] []
                    )
                    part
                )

        foot =
            if left > 0 then
                Html.tfoot [] [ Html.tr [] [ Html.td [ Attr.attribute "colspan" (String.fromInt (List.length headers)) ] [ Html.text (t.tableTruncated left) ] ] ]

            else
                Html.text ""
    in
    -- The hiding class goes on a wrapper: a table ignores `width` and
    -- `overflow`, so a hidden table itself would be as wide as its text and
    -- push the page sideways on a phone. `showTable` swaps the wrapper's class
    -- for a visible one: the same single table, so it is read once.
    -- Visible: the wrapper scrolls sideways, so it is a focusable labelled
    -- region (keyboard users can scroll it; Safari does not make a scroller
    -- focusable on its own), named by the chart or, without a name, by the
    -- localized "Data table", so it is never an unnamed keyboard stop. The
    -- caption stays for screen readers only when the chart already shows its title.
    Html.div
        (if config.showTable then
            [ Internal.cls [ "klar-chart__table" ]
            , Attr.tabindex 0
            , Attr.attribute "role" "region"
            , Attr.attribute "aria-label"
                (if String.trim name == "" then
                    Locale.pick config.locale { en = "Data table", nb = "Datatabell" }

                 else
                    name
                )
            ]

         else
            [ Internal.cls [ "klar-sr-only" ] ]
        )
        [ Html.table []
            [ if String.trim name == "" then
                Html.text ""

              else
                Html.caption
                    (if config.showTable && config.title /= Nothing then
                        [ Internal.cls [ "klar-sr-only" ] ]

                     else
                        []
                    )
                    [ Html.text name ]
            , head
            , body shown
            , foot
            ]
        ]


{-| What the numbers do, in words: a visually hidden paragraph between the plot and
the data table, so a screen reader hears the shape of the data (where each series
starts and ends, its lowest and highest value) before it walks the table row by row.
Nothing when there are no sentences.
-}
trendNote : Config msg -> Keys -> List String -> Html msg
trendNote config k sentences =
    if List.isEmpty sentences then
        Html.text ""

    else
        Html.p
            [ Internal.cls [ "klar-sr-only" ]
            , Internal.idMaybe (trendId config k)
            ]
            [ Html.text (String.join " " sentences) ]


{-| The id of the trend note, so the plot can point at it with `aria-describedby`:
`<id>-trend` with a chart `id`. Nothing without one: a derived id would repeat when
the same chart is drawn twice on a page, and an id must be unique.
-}
trendId : Config msg -> Keys -> Maybe String
trendId config _ =
    Maybe.map (\domId -> domId ++ "-trend") config.id


{-| `aria-describedby` for the plot frame: the trend note, when there is one.
-}
describedByTrend : Config msg -> Keys -> List String -> Html.Attribute msg
describedByTrend config k sentences =
    Internal.attrIf (not (List.isEmpty sentences))
        (Internal.attrMaybe (Attr.attribute "aria-describedby") (trendId config k))


{-| The plot with its axes. It is a picture (`role="img"`) unless it holds something
to reach: keys (`Klar.Chart.Keys`, two categories or more) or buttons (`onSelect`).
Then it is a group, so that they are reachable.
-}
plotFrame : Config msg -> Keys -> Int -> Int -> String -> Html msg -> List (Html msg) -> List (Html msg) -> Html msg
plotFrame config k =
    plotFrameWithTrend config k []


{-| `plotFrame` for a chart with a trend note: with sentences, the frame is described
by the note (`aria-describedby`), so focus mode reads it too.
-}
plotFrameWithTrend : Config msg -> Keys -> List String -> Int -> Int -> String -> Html msg -> List (Html msg) -> List (Html msg) -> Html msg
plotFrameWithTrend config k sentences heightPx gutterPx label plot yLabels xLabels =
    Html.div
        [ Internal.cls [ "klar-chart__frame" ]
        , Internal.styleVars [ ( "--klar-chart-h", Internal.px heightPx ), ( "--klar-chart-gutter", Internal.px gutterPx ) ]
        , Attr.attribute "role"
            (if k.on || selectable config then
                "group"

             else
                "img"
            )
        , Attr.attribute "aria-label" (Keys.frameLabel config k label)
        , describedByTrend config k sentences
        ]
        [ Html.div [ Internal.cls [ "klar-chart__y" ], Attr.attribute "aria-hidden" "true" ] yLabels
        , plot
        , Html.div [ Internal.cls [ "klar-chart__x" ], Attr.attribute "aria-hidden" "true" ] xLabels
        ]


{-| A label on the vertical axis, positioned by its y percentage.
-}
yLabel : Float -> String -> Html msg
yLabel y text =
    Html.span
        [ Internal.cls [ "klar-chart__tick", "klar-tabular" ]
        , Internal.styleVars [ ( "top", pct y ) ]
        ]
        [ Html.text text ]


{-| A label on the horizontal axis, centered at an x percentage and as wide
as the room it may use.
-}
xLabel : Float -> Float -> String -> String -> Html msg
xLabel center room full text =
    Html.span
        [ Internal.cls [ "klar-chart__xlabel", "klar-tabular" ]
        , Internal.styleVars [ ( "left", pct center ), ( "width", pct room ) ]
        , Attr.title full
        ]
        [ Html.text text ]


{-| The category labels under a line, bar or combo chart, thinned to the width of the plot
without any measuring: a chart has no state and no JavaScript, so Elm cannot know the width.

Elm estimates how wide the longest label is (7px a character and 8px between labels, at
the 11px axis text) and works out, for each of `plotBuckets` (the widths of the plot from
which a bucket starts), how many categories one label must cover there so that no two
labels meet: `every` (the `maxLabels` thinning) or more. A label is drawn when it is shown
in at least one bucket, and carries `klar-chart__xlabel--off-<b>` for each bucket that
leaves it out; the container queries in `css/Display.css` (on `.klar-chart__x`, the plot's
width) hide those and give the shown ones the room `--klar-room-<b>` of their bucket. So a
year of months under a 240px plot names every third month instead of cutting each to
"20...". The labels are `aria-hidden`; the data table keeps every category.

-}
categoryAxis : Int -> Int -> (Int -> String) -> (Int -> String) -> List (Html msg)
categoryAxis n every fullAt shortAt =
    if n < 1 then
        []

    else
        categoryAxisOf n every fullAt shortAt


{-| `categoryAxis` for one category or more. Each label gets its centre as `--klar-x`;
the stylesheet places it there but keeps its box (the room of its bucket) inside the
plot (`left: clamp(...)`), so the first and last labels neither run into the value axis
nor stick out on the right and make the page scroll: near an edge a label moves inward
instead of being cut.
-}
categoryAxisOf : Int -> Int -> (Int -> String) -> (Int -> String) -> List (Html msg)
categoryAxisOf n every fullAt shortAt =
    let
        slot =
            100 / toFloat n

        steps =
            axisSteps n every (List.foldl (\i most -> max most (String.length (shortAt i))) 1 (List.range 0 (n - 1)))

        shownAt k i =
            labelShown n k i

        offClasses i =
            List.indexedMap
                (\b k ->
                    if shownAt k i then
                        ""

                    else
                        "klar-chart__xlabel--off-" ++ String.fromInt b
                )
                steps
    in
    [ Html.div
        [ Internal.cls [ "klar-chart__xlabels" ]
        , Internal.styleVars (List.indexedMap (\b k -> ( "--klar-room-" ++ String.fromInt b, pct (slot * toFloat (min n k)) )) steps)
        ]
        (List.range 0 (n - 1)
            |> List.filter (\i -> List.any (\k -> shownAt k i) steps)
            |> List.map
                (\i ->
                    Html.span
                        [ Internal.cls ("klar-chart__xlabel" :: "klar-tabular" :: offClasses i)
                        , Internal.styleVars [ ( "--klar-x", pct ((toFloat i + 0.5) * slot) ) ]
                        , Attr.title (fullAt i)
                        ]
                        [ Html.text (shortAt i) ]
                )
        )
    ]


{-| The plot widths (px) at which the buckets of `categoryAxis` start; the first bucket
(under 240px) is counted as 160px wide. Keep in step with the container queries of
`.klar-chart__xlabels` in `css/Display.css`.
-}
plotBuckets : List Float
plotBuckets =
    [ 160, 240, 360, 480, 640, 900 ]


{-| For each of `plotBuckets`, how many categories one label covers: `every` or more, so
that `n` labels of `widest` characters do not meet.
-}
axisSteps : Int -> Int -> Int -> List Int
axisSteps n every widest =
    let
        labelPx =
            clamp 16 160 (toFloat widest * 7 + 8)
    in
    List.map (\plotPx -> max (max 1 every) (ceiling (toFloat n * labelPx / plotPx))) plotBuckets


{-| Whether category `i` of `n` has a label when one label covers `k` categories: the
first, every `k`-th after it and always the last (as `Preparation.labelledIndexes`).
-}
labelShown : Int -> Int -> Int -> Bool
labelShown n k i =
    i == n - 1 || (modBy (max 1 k) i == 0 && n - 1 - i >= k)


{-| A tick on the horizontal value axis: as wide as its text.
-}
xTick : Float -> String -> Html msg
xTick center text =
    Html.span
        [ Internal.cls [ "klar-chart__xtick", "klar-tabular" ]
        , Internal.styleVars [ ( "left", pct center ) ]
        ]
        [ Html.text text ]


{-| The legend of a line or bar chart. A line swatch carries the marker shape of its
series (the same shape as the points), so the legend matches without color.
-}
legendIfWanted : Config msg -> String -> Prepared -> Html msg
legendIfWanted config shape prepared =
    let
        markOf s =
            if shape == "line" then
                s.shape

            else
                ""
    in
    if showLegend config (List.length prepared.series) then
        legendView config.id
            shape
            (List.map (\s -> { label = s.name, cls = s.cls, shape = markOf s, detail = "", dashed = s.dashed, select = Nothing }) prepared.series
                ++ referenceLegend config (formatValue config)
            )

    else
        Html.text ""


{-| The label of the reference line as drawn and in the legend: its own label, or
its value when it has none.
-}
referenceLabel : (Float -> String) -> Reference -> String
referenceLabel format ref =
    if ref.label == "" then
        format ref.value

    else
        ref.label


{-| The legend entry of the reference line: a dashed swatch in the reference color
(never a series color), named by its label or, without one, "Reference line" and its
value written by `format` ("Reference line (50 kg)"), so it matches the plot.
-}
referenceLegend : Config msg -> (Float -> String) -> List (LegendItem msg)
referenceLegend config format =
    case config.reference of
        Just ref ->
            [ { label =
                    if ref.label == "" then
                        referenceName config.locale ++ " (" ++ format ref.value ++ ")"

                    else
                        ref.label
              , cls = "klar-chart__swatch--reference"
              , shape = ""
              , detail = ""
              , dashed = False
              , select = Nothing
              }
            ]

        Nothing ->
            []


{-| The reference line in words, for the trend note before the data table, with the
value written by `format` (the tooltip format of the axis it is drawn against).
-}
referenceTrend : Config msg -> (Float -> String) -> List String
referenceTrend config format =
    case config.reference of
        Just ref ->
            [ referenceSentence config.locale ref.label (format ref.value) ]

        Nothing ->
            []


{-| The reference line of the plot, `heightPx` high: a dashed line at
`position ref.value` percent from the top, with its label beside it. The label sits
at the start (left) end of the line, where the data is oldest, so it never covers the
newest values; it has no box, only a halo, so the data under it still shows. It goes
below the line when the line is within 24 pixels of the top of the plot.

`vertical` is the upright line of a horizontal bar chart, at `position ref.value`
percent from the left. It spans the plot (the line is its `::before`, at `--_at`), so
its label, at the bottom just above the value axis, is bounded by the plot: on the
right of the line, or on its left when the line is past the middle (`--flip`).

It is drawn only inside the plot: a value outside a fixed `yMin` or `yMax` has no
line, only its sentence in the trend note. Hidden from screen readers, which hear
`referenceTrend`.

-}
referenceView : Config msg -> (Float -> String) -> Int -> Bool -> (Float -> Float) -> Html msg
referenceView config format heightPx vertical position =
    case config.reference of
        Just ref ->
            let
                at =
                    position ref.value

                flip =
                    if vertical then
                        at > 50

                    else
                        at * toFloat heightPx / 100 < 24
            in
            if at < -0.001 || at > 100.001 then
                Html.text ""

            else
                Html.div
                    [ Internal.cls
                        [ "klar-chart__reference"
                        , if vertical then
                            "klar-chart__reference--v"

                          else
                            ""
                        , if flip then
                            "klar-chart__reference--flip"

                          else
                            ""
                        ]
                    , Internal.styleVars
                        [ ( if vertical then
                                "--_at"

                            else
                                "top"
                          , pct (clamp 0 100 at)
                          )
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    [ Html.span [ Internal.cls [ "klar-chart__reference-label", "klar-tabular" ] ]
                        [ Html.text (referenceLabel format ref) ]
                    ]

        Nothing ->
            Html.text ""


{-| The style that puts a category slot at `x` percent of the plot, `width` percent wide (a time axis).
-}
slotAt : Float -> Float -> Html.Attribute msg
slotAt x width =
    Internal.styleVars
        [ ( "position", "absolute" )
        , ( "top", "0" )
        , ( "bottom", "0" )
        , ( "left", pct (x - width / 2) )
        , ( "width", pct width )
        ]


{-| The style of a line slot on a time axis that runs from `left` to `right` percent of the
plot, for a moment at `x`: the slot reaches halfway to each neighbour, so with uneven
moments `x` is not its centre. `--_at` carries where `x` falls inside the slot, and the
point and the hover line sit there (CSS falls back to the centre without it).
-}
slotSpanAt : ( Float, Float ) -> Float -> Html.Attribute msg
slotSpanAt ( left, right ) x =
    let
        width =
            right - left

        at =
            if width > 0 then
                clamp 0 100 ((x - left) / width * 100)

            else
                50
    in
    Internal.styleVars
        ([ ( "position", "absolute" )
         , ( "top", "0" )
         , ( "bottom", "0" )
         , ( "left", pct left )
         , ( "width", pct width )
         ]
            ++ (if abs (at - 50) < 0.01 then
                    []

                else
                    [ ( "--_at", pct at ) ]
               )
        )
