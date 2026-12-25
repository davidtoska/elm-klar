module Klar.Chart exposing
    ( line, bar, donut, gauge, meter, sparkline
    , lineRemote, barRemote, Data, byCategory, byDate, byTime, donutRemote, gaugeRemote, meterRemote, sparklineRemote
    , Series, series, seriesMaybe, withSlot, withTone, dashed
    , Segment, segment, segmentSlot, segmentTone
    , Attribute, title, description, ariaLabel, id, width, height, tone, settings, unit, valueFormat, showTable
    , categories, dates, times, area, pointsOnHover, stacked, horizontal, valueLabels, legend, hideLegend, yMin, yMax, includeZero, referenceLine, maxLabels
    , Annotation, annotations, annotationAt, annotationOn
    , combo, comboRemote, asBars, asLine, secondaryAxis
    , secondaryUnit, secondaryValueFormat, secondaryYMin, secondaryYMax
    , scatter, scatterRemote
    , Point, point, pointSize, pointLabel, PointSeries, pointSeries, pointSlot, pointTone, joined, labelled
    , xAxisLabel, yAxisLabel, xMin, xMax, xValueFormat, sizeLabel
    , Grid, grid, heatmap, heatmapRemote
    , onSelect
    , centerLabel, centerCaption, range, thresholds
    , onRetry, emptyText
    )

{-| Line, bar, combo, scatter, heat map, donut, gauge, meter and sparkline charts, drawn without any chart
or SVG package.

Use when: numbers are shown as a trend (over categories, days with `dates`, or moments such as 5-minute samples with `times`), a comparison of categories, parts of a whole or one value against a scale.
Do not use when: the progress of a task is shown, use `Klar.Progress`; or the reader must look up exact values row by row, use `Klar.Table`.
Quick path: `line` or `bar` with `categories` and a list of `series`; for a time axis to scale use `dates` (a value per day) or `times` (moments: a sample every 5 minutes, a count per hour); data from the backend goes to `lineRemote` (and its sisters) with `onRetry`, its categories and series together in `byCategory`, `byDate` or `byTime`.

    import Klar.Chart as Chart
    import Klar.Theme exposing (Tone(..))

    Chart.line [ Chart.title "Orders per month", Chart.categories months ]
        [ Chart.series "2025" [ 12, 18, 9, 22 ]
        , Chart.series "2026" [ 14, 20, 15, 25 ] |> Chart.dashed
        ]

    Chart.bar [ Chart.categories warehouses, Chart.horizontal, Chart.valueLabels ]
        [ Chart.series "Utilization" [ 82, 61, 94 ] ]

    Chart.donut [ Chart.centerCaption "orders" ]
        [ Chart.segment "Shipped" 420, Chart.segment "Pending" 310 ]

    Chart.sparkline [ Chart.area ] [ 3, 5, 4, 8, 7, 9 ]

    Chart.gauge
        [ Chart.range 0 100
        , Chart.thresholds
            [ { upTo = 70, label = "Normal", tone = Success }
            , { upTo = 90, label = "High", tone = Warning }
            , { upTo = 100, label = "Critical", tone = Danger }
            ]
        ]
        82

    -- from the backend: model.sales is a Remote (List { month : String, amount : Float })
    Chart.lineRemote [ Chart.title "Revenue", Chart.onRetry ReloadSales ]
        (Remote.map
            (\sales -> Chart.byCategory (List.map .month sales) [ Chart.series "Revenue" (List.map .amount sales) ])
            model.sales
        )

Here `months` and `warehouses` are lists of strings with one name per value.

    -- a sample every 5 minutes: model.samples is a List { at : Time.Posix, count : Float }
    Chart.line [ Chart.times (List.map .at model.samples), Chart.settings model.settings ]
        [ Chart.series "Requests" (List.map .count model.samples) ]

Use `line` for a trend over categories, usually time, `bar` to compare categories
(side by side, or `stacked` to show a total; `area` with `stacked` on a line chart stacks a trend), `combo` for bars and lines in one
plot (revenue as bars and margin as a line on a second axis), `scatter` for the
relation between two numbers (with `pointSize` it is a bubble chart), `heatmap`
for a number in every cell of a grid of rows and columns, `donut` for the parts of one whole,
`gauge` and `meter` for one value against a scale, and `sparkline` for a tiny
trend without axes inside a table cell or a [Klar.Stat](Klar-Stat) tile. For the
progress of a task use [Klar.Progress](Klar-Progress) instead. Every chart takes
a list of attributes first. The charts share their attributes, and an attribute
that a chart has no use for is ignored.

How it is built: bars, markers, gridlines, tick labels and donut slices are
plain HTML elements positioned with percentages, so a chart fills the width of
its container and its text stays 11px at any width. The only SVG is the line
and the area under it: Elm writes a small SVG document (numbers only, with
non-scaling strokes, so a line is 2px at any stretch) as a data URI and the
element uses it as a CSS mask, exactly like the icons in [Klar.Icon](Klar-Icon).
The element's background is the series color, so the stylesheet owns every color
(the custom properties `--klar-chart-1` to `--klar-chart-8`). Nothing here needs
`innerHTML` (Elm 0.19.1 and later refuse to set it), and no data string is ever
written as markup: Elm escapes it.

A line, bar or donut chart is a `role="img"` with a text alternative ("Line
chart. Orders per month. 2 series, 4 points"), followed by a visually hidden
data table (visible with `showTable`), so the numbers are never only in the picture. The table is one table
with a row per category (a scatter: per point; a heat map: per row), up to 1,000 rows: a week of hourly
points is 168 rows, and a screen reader's table keys reach every one and hear the
real count. Past 1,000 rows (where a line is drawn from buckets, see `line`) the
table holds the first 1,000 and ends with how many it leaves out ("... and 2,000
more rows"): the rows are built on every view, so the bound keeps a long series
cheap. For a series that long, give people the numbers yourself in a
[Klar.Table](Klar-Table), which can page, sort and export them.
Before the table, a line, bar, combo or heat map chart says in words what its
numbers do, for the first eight series: "Revenue: from 12 (Jan) to 25 (Apr), low
9 (Mar), high 25 (Apr)." (a bar chart of categories that are not dates gives only
the low and the high; a heat map its lowest and highest cell). A
gauge and a meter are a `role="meter"` with their value, minimum and maximum. A
sparkline is an image labelled with its `ariaLabel` and a summary of its numbers
("7 points, low 3, high 12, from 3 to 12"). Native tooltips (`title`) show the values
on hover. Tooltips enhance, they never gate. With `onSelect` every category (and
every legend item of a donut) is also a button that can be clicked.

**Keyboard.** A line, bar, combo, scatter or heat map chart with two categories
(points, cells) or more is one Tab stop. The arrow keys walk its categories from
left to right (a scatter's points in the order given, series by series; a heat
map's cells row by row) and wrap from the last to the first. In a heat map Up and
Down also move one cell, not one row: the keys are the browser's own, which walk a
line, and a stateless chart cannot move focus by a row. A screen reader user who
wants to go up and down a column has the hidden data table, which their table keys
walk in two dimensions. The category under
the keyboard is drawn as on hover, with its tooltip, and a screen reader reads its
values ("Mar. Revenue: 12. Cost: 8, 3 of 12"). Enter or Space sends `onSelect` for
it; the arrow keys never do. The legend buttons of a donut with `onSelect` work the
same way. This needs no state in your model: each category has a hidden native
radio button, and the browser keeps the cursor. That cursor (the radio a screen
reader calls "checked") is only where the keyboard is, not your application's
selection: show a selection yourself, from the message `onSelect` sends. With
`onSelect` the plot's label ends in a hint ("Arrow keys move, Enter selects"); a
held Enter sends the message once. Each button stays reachable for a screen
reader's browse mode and touch, which click it. The arrow keys follow the
browser's radio order, so a right-to-left page gets the browser's own direction.
Home, End, Page Up and Page Down do not move the cursor, on any chart and however
long the series (the browser's radio group has no such keys, and a stateless chart
cannot move focus itself; the page scrolls as it would anywhere). Because the keys
wrap, Left on the first category reaches the last one. On a long series the trend
note before the table already names the first, last, lowest and highest point, and
a line of more than 1,000 points walks 500 slots (one per bucket, see `line`), not
every point. A chart with one category has no keyboard stop of its
own. Give a chart an `id`
when another chart on the page shows exactly the same data, so that their keys
stay apart. A chart is interactive content: do not put it inside a clickable card
(a radio fires a click on each arrow key, and that click bubbles).

Series get the colors of an eight-color palette in the order you give them, and
the palette starts over after eight. Use `withSlot` to pin a series to a slot,
so that its color does not change when other series come and go. A series that
means good or bad should say so with `withTone`: the status colors are reserved
for that. Color is never the only cue: each slot also has a marker shape (circle,
square, triangle, diamond, triangle pointing down, plus, cross, star, in that
order), drawn on the points of a line or combo chart, on the points of a scatter
chart and in their legend swatches, so series stay apart for a reader who cannot
tell the colors apart and in Windows high contrast. A series pinned with `withSlot`
or `pointSlot` takes the shape of its slot; one with a tone, the shape of its place
in the list. The last point of every line always shows its marker. The same eight
colors are the categories of `Klar.TimeGrid`, which count 1 to 8 as the slots do:
`TimeGrid.category 3` is slot 3.

The modifiers of a `Series` use `with` (`withSlot`, `withTone`), like the other
modules with one kind of item (`Select.withTone`, `Timeline.withTone`). A `Segment`
and a `PointSeries` share this module with it, so their modifiers carry their
builder's name (`segmentSlot`, `segmentTone`; `pointSlot`, `pointTone`, and for one
point `pointSize`, `pointLabel`). A flag is a bare word (`dashed`, `joined`, `labelled`).

Data from the backend goes to the sister of the chart that takes a `Remote`
(`lineRemote`, `barRemote`, `donutRemote`, `sparklineRemote`, `gaugeRemote`,
`meterRemote`): it draws the skeleton, the failure with "Try again" (`onRetry`),
the empty state, the data, a refresh (dimmed) and old data ("Old data from 14:05").
Shape the data with `Remote.map`. A line or bar chart from a `Remote` takes its
categories in the same value as its series (`byCategory`, `byDate`, `byTime`), so the names
under the axis always belong to the values above them. The built-in text ("No data to show", the names
of the chart kinds and so on) is English unless the `settings` give a language. Numbers on the
axes and in the tooltips follow the language too, or your own `valueFormat`.


# Charts

@docs line, bar, donut, gauge, meter, sparkline


# Charts from a Remote

@docs lineRemote, barRemote, Data, byCategory, byDate, byTime, donutRemote, gaugeRemote, meterRemote, sparklineRemote


# Series

@docs Series, series, seriesMaybe, withSlot, withTone, dashed


# Segments

@docs Segment, segment, segmentSlot, segmentTone


# Attributes

@docs Attribute, title, description, ariaLabel, id, width, height, tone, settings, unit, valueFormat, showTable


# Line and bar charts

@docs categories, dates, times, area, pointsOnHover, stacked, horizontal, valueLabels, legend, hideLegend, yMin, yMax, includeZero, referenceLine, maxLabels


# Annotations

@docs Annotation, annotations, annotationAt, annotationOn


# Combo charts

@docs combo, comboRemote, asBars, asLine, secondaryAxis
@docs secondaryUnit, secondaryValueFormat, secondaryYMin, secondaryYMax


# Scatter and bubble charts

@docs scatter, scatterRemote
@docs Point, point, pointSize, pointLabel, PointSeries, pointSeries, pointSlot, pointTone, joined, labelled
@docs xAxisLabel, yAxisLabel, xMin, xMax, xValueFormat, sizeLabel


# Heat maps

@docs Grid, grid, heatmap, heatmapRemote


# Selecting a category or segment

@docs onSelect


# Donut, gauge and meter

@docs centerLabel, centerCaption, range, thresholds


# Failure and empty

@docs onRetry, emptyText

-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Chart.Bar as Bar
import Klar.Chart.Combo as Combo
import Klar.Chart.Config as Config
import Klar.Chart.Data as Data
import Klar.Chart.Donut as Donut
import Klar.Chart.Heatmap as Heatmap
import Klar.Chart.Line as Line
import Klar.Chart.RemoteView as RemoteView
import Klar.Chart.Scalar as Scalar
import Klar.Chart.Scatter as Scatter
import Klar.Chart.Sparkline as Sparkline
import Klar.Chart.Types as Types
import Klar.Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Theme as Theme exposing (Tone(..))
import Time


{-| A named row of values, one per category: the data of a line or bar chart.
Make one with `series` or `seriesMaybe`, adjust it with `withSlot`, `withTone`
and `dashed`, and pass a list of them to `line` or `bar`.
-}
type Series
    = Series
        { name : String
        , values : List (Maybe Float)
        , color : Maybe Int
        , tone : Maybe Tone
        , dashed : Bool
        , kind : Types.SeriesKind
        , secondary : Bool
        }


{-| One slice of a donut. Make one with `segment`, adjust it with
`segmentSlot` and `segmentTone`, and pass a list of them to `donut`.
-}
type Segment
    = Segment
        { label : String
        , value : Float
        , color : Maybe Int
        , tone : Maybe Tone
        }


{-| A series with a name and its values, in the order of the categories. The
name is shown in the legend, in the tooltips and in the data table.

    Chart.series "2026" [ 14, 20, 15, 25 ]

Values that are not numbers (NaN, infinity) become gaps in the line; use
`seriesMaybe` to leave gaps on purpose.

-}
series : String -> List Float -> Series
series arg1 arg2 =
    fromCoreSeries (Data.series arg1 arg2)


{-| Like `series`, with explicit gaps for missing measurements: a `Nothing`
breaks the line (or leaves out the bar), and the data table shows a dash.

    Chart.seriesMaybe "Temperature" [ Just 4, Just 6, Nothing, Just 9 ]

-}
seriesMaybe : String -> List (Maybe Float) -> Series
seriesMaybe arg1 arg2 =
    fromCoreSeries (Data.seriesMaybe arg1 arg2)


{-| Gives the series palette slot 1 to 8 instead of the slot that matches its
position in the list. A slot is a place in the chart palette of the theme, not a
[Klar.Color](Klar-Color): a chart has no colors of your own, so it keeps its contrast. Use it to keep a color stable when series come and go.

    Chart.series "Returns" [ 2, 3, 1 ] |> Chart.withSlot 4

The palette is the one of `TimeGrid.category`, which counts 1 to 8 the same way:
slot 4 here is `TimeGrid.category 4` there, so a calendar and its chart can share a
color.

-}
withSlot : Int -> Series -> Series
withSlot arg1 arg2 =
    fromCoreSeries (Data.withSlot arg1 (unwrapSeries arg2))


{-| Colors the series by meaning (`Success`, `Warning`, `Danger` ...) instead of
by position. Reserve this for series that really are good or bad, such as "On
time" and "Late". The `Tone` type is in [Klar.Theme](Klar-Theme).
-}
withTone : Tone -> Series -> Series
withTone arg1 arg2 =
    fromCoreSeries (Data.withTone arg1 (unwrapSeries arg2))


{-| Draws the series as a dashed line: for forecasts, targets, last year. It is
meant for line charts, where a dashed series also shows its markers only while
the pointer is over a category (and on its last point).
-}
dashed : Series -> Series
dashed arg1 =
    fromCoreSeries (Data.dashed (unwrapSeries arg1))


{-| A slice of a donut, with a label and a value. The size of a slice is its
value relative to the total of all slices.

    Chart.segment "Shipped" 420

Negative and non-numeric values count as 0, and a slice of 0 is left out.

-}
segment : String -> Float -> Segment
segment arg1 arg2 =
    fromCoreSegment (Data.segment arg1 arg2)


{-| Gives this slice palette slot 1 to 8 instead of the slot that matches its
position in the list (see `withSlot`).
-}
segmentSlot : Int -> Segment -> Segment
segmentSlot arg1 arg2 =
    fromCoreSegment (Data.segmentSlot arg1 (unwrapSegment arg2))


{-| Colors this slice by meaning (`Success`, `Warning`, `Danger` ...) instead of
by position. Reserve it for slices that really are good or bad.
-}
segmentTone : Tone -> Segment -> Segment
segmentTone arg1 arg2 =
    fromCoreSegment (Data.segmentTone arg1 (unwrapSegment arg2))


{-| A setting of a chart. Make them with the functions below and pass a list to a
chart function (`line`, `bar` and so on); later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Types.Config msg -> Types.Config msg)


{-| The DOM id of the chart, which then sits in an element that can take focus
in every state (loading, failed, old data, drawn). The "Try again" button is
replaced when the request starts again and focus would fall back to the page: call
[`Klar.focus`](Klar#focus) with this id in the same `update`
branch. The id must be unique on the page.
-}
id : String -> Attribute msg
id arg1 =
    fromCoreAttribute (Config.id arg1)


{-| A visible heading above the chart. It is also the accessible name of the
chart (and the caption of its hidden data table), unless `ariaLabel` is set. A
meter shows it at the left above the scale. A sparkline has no room for a
heading: give it an `ariaLabel` instead.
-}
title : String -> Attribute msg
title arg1 =
    fromCoreAttribute (Config.title arg1)


{-| A line of explanation under the title, for example the period or the source
of the numbers. A meter and a sparkline do not show it.
-}
description : String -> Attribute msg
description arg1 =
    fromCoreAttribute (Config.description arg1)


{-| The accessible name of the chart, for screen readers. Use it when there is no
visible `title`; when both are set, the `ariaLabel` is the accessible name (and
the caption of the hidden data table) and the title is only shown. A sparkline
has no title, so give it an `ariaLabel` that says what it shows: "Orders, last 7
days".
-}
ariaLabel : String -> Attribute msg
ariaLabel arg1 =
    fromCoreAttribute (Config.ariaLabel arg1)


{-| The names of the categories of a line or bar chart, one per value, in the
order of the values. They label the x axis (the left side of a horizontal bar
chart). A missing name is replaced by its position (1, 2, 3 ...), and names
beyond the longest series add empty categories.

    Chart.categories [ "Jan", "Feb", "Mar", "Apr" ]

Periods that the server counts by (a month "2026-11", an ISO week "2026-W48", a quarter)
are categories too: one value per period, evenly spaced, named as the reader says them.
Use the server's key (or a name made from it) as the category; do not turn a month into
its first day for `dates`:

    Chart.bar [ Chart.categories (List.map .month model.revenue) ]
        [ Chart.series "Revenue" (List.map .amount model.revenue) ]

A period with no data is left out of the axis; send it from the server with a zero (or
`seriesMaybe` with `Nothing`) when the gap must show.

Weeks are the one period that may also go on a time axis, because every week is seven
days: for totals per week, give each week its Monday with `dates` (or `byDate`). Each week
then has its own slot, and a missing week keeps its place on an axis to scale (ticks on
Mondays while the weeks fit the ticks; a year of weeks gets monthly ticks), bridged by a dashed line, instead of vanishing. The labels and the tooltip write the Monday's date,
so say "week starting" in the `title` or `description`. Use the ISO week key as a category
instead when the reader names weeks by number ("W48"). Either way, a week still in
progress has a partial total and draws as a drop: leave it out, or say so.

-}
categories : List String -> Attribute msg
categories arg1 =
    fromCoreAttribute (Config.categories arg1)


{-| The categories of a line or bar chart when they are days, one per value, in
the order of the values. The axis writes them as short as a label can be (`21 Sep`
in English, `21. sep.` in Norwegian, see `Format.dateShort`), so that eight of them
fit under a half page chart, and the tooltip and the text alternative write the
whole date. `categories`, `dates` and `times` replace each other.

A line, vertical bar or `combo` chart puts dates that are not evenly spaced at their
place in time, with ticks by day, week, month, quarter or year, and a dashed line over
a gap where no data is. The labels are short ("10 Jul"); when the dates span more than a
year, they have the year. The text alternative and the table still list every
value, in the order given.

    Chart.line [ Chart.dates (List.map .day model.sales) ]

For moments within a day (samples every 5 minutes, counts per hour) use `times`, not one
date per value.

An annotation on a `dates` chart is given as a moment (`annotationAt`), like on a
`times` chart: turn a `Date` into its first moment in the zone of the `settings`,
`Chart.annotationAt (Date.toPosix (Settings.zone model.settings) launchDate) "Launch"`.

-}
dates : List Date -> Attribute msg
dates arg1 =
    fromCoreAttribute (Config.dates arg1)


{-| The categories of a line or bar chart when they are moments, one per value, in the
order of the values: a sample every 5 minutes, a count per hour, the last few days by the
hour. It is the time axis of `dates` for anything finer than a day.

    Chart.line
        [ Chart.title "Requests per 5 minutes"
        , Chart.times (List.map .at model.samples)
        , Chart.settings model.settings
        ]
        [ Chart.series "Requests" (List.map .count model.samples) ]

Each value sits at its moment, so the axis is to scale: a missing sample leaves a hole
of its true width, bridged by a dashed line (a step longer than 1.5 times the typical
step), and moments in the wrong order are drawn in time order. The ticks fall on the
clock, at the smallest step of 1, 5, 15 or 30 minutes or 1, 2, 3, 6 or 12 hours that has
room in the width of the plot and stays within `maxLabels` (12 by default): `14:00`, `14:15`,
`14:30`. A tick at
midnight is written as its date (`15 Dec`), so a series over several days shows where
each day starts; a span too long for 12-hour steps gets the ticks of `dates` (days,
weeks, months ...). Vertical bars are placed the same way, each as wide as the smallest
step, so bars never overlap; on a line the pointer's target of a moment reaches halfway
to its neighbours. A horizontal bar chart keeps a row per moment, named by its whole
date and time. A `combo` chart is placed in time like a vertical bar chart, its lines like
a line chart's.

The tooltip, the keyboard (the arrow keys walk the moments in time order), the trend note
(its "from ... to ..." in time order too) and the hidden data table write each moment
whole, to the minute: `2026-12-14 14:05` in English, `14.12.2026 14:05` in Norwegian.
The table lists every value in the order given. The finest resolution is a minute, and
each moment should be given once: samples less than a minute apart, or the same moment
twice, share a name and a place on the axis, so add them up (or average them) to one
value per minute first.
The times are on the wall clock of the zone of `settings` (`Settings.withZone`); without
a zone they are in UTC and the whole times end in "UTC", so a missing zone shows at once.
`categories`, `dates` and `times` replace each other. A timestamp from the server (RFC
3339, `2026-12-14T14:05:00Z`) is read with `Klar.Date.posixFromIso`; a value per day is
a `dates` chart, and a bucket the server names ("2026-11", an ISO week "2026-W48") is a
category (see `categories`, which also says when a week may be given as its Monday on
`dates`).

-}
times : List Time.Posix -> Attribute msg
times arg1 =
    fromCoreAttribute (Config.times arg1)


{-| The height of the plot in pixels, kept between 16 and 1200. The defaults are
220 for line and bar charts, a height that follows the number of categories for
horizontal bars, and 28 for a sparkline. Donut, gauge and meter have a fixed
shape (see `width`).
-}
height : Int -> Attribute msg
height arg1 =
    fromCoreAttribute (Config.height arg1)


{-| The width in pixels of a sparkline, donut or gauge, kept between 24 and 1200.
Without it they take what the container gives them (sparkline: 100%, donut:
168px, gauge: 200px), and never more than the container. Line charts, bar charts
and meters always fill their container.
-}
width : Int -> Attribute msg
width arg1 =
    fromCoreAttribute (Config.width arg1)


{-| Fills the area under the line, for every series of a line chart and for a
sparkline. A filled area reads as an amount counted from zero, so the value axis
of a line chart with `area` includes zero.
-}
area : Attribute msg
area =
    fromCoreAttribute Config.area


{-| Shows the markers of a line chart only while the pointer (or the keyboard,
see the module's **Keyboard** note) is on a category, for a calm line through many points. By
default every point has a marker for up to 40 categories, and beyond that markers
are shown on hover only. The markers of a `dashed` series are always on hover only.
The last measured point of each series keeps its marker in every case, so each
line shows its shape (the cue beside its color that matches the legend).
-}
pointsOnHover : Attribute msg
pointsOnHover =
    fromCoreAttribute Config.pointsOnHover


{-| Stacks the series on top of each other. The tooltip and the data table have each series'
own value and the total of the category.

On a **bar chart** positive values stack upward from zero and negative values downward.

On a **line chart** it stacks the areas, together with `area`: a cumulative flow diagram, or
requests by status code. The first series lies at the bottom, and the value axis reaches the
totals.

    Chart.line [ Chart.area, Chart.stacked, Chart.categories weeks ]
        [ Chart.series "Done" [ 2, 5, 9 ]
        , Chart.series "In progress" [ 4, 4, 3 ]
        , Chart.series "To do" [ 9, 6, 3 ]
        ]

A missing value counts as 0 in the stack (it is left out of the tooltip and is a dash in the
table); where no series has a value there is a gap. A negative value is subtracted, so its
area covers the ones under it: show such data as stacked bars. Without `area` a line chart
draws its lines as they are, and `combo` ignores `stacked`.

-}
stacked : Attribute msg
stacked =
    fromCoreAttribute Config.stacked


{-| Horizontal bars: good for long category names and many categories. The
height of the chart follows the number of categories, unless you set `height`.
-}
horizontal : Attribute msg
horizontal =
    fromCoreAttribute Config.horizontal


{-| Prints the value at the end of each bar (the total, for stacked bars), and in the cells
of a heat map. It is only shown when there is room: up to 24 bars in a vertical chart and up
to 60 in a horizontal one. On a vertical chart too narrow for the longest value to fit over
its bar, all of them are left out, so that they never overlap; the tooltips and the data table
keep the numbers. Use `horizontal` for long amounts ("NOK 57,939.93"): the chart keeps
room for its labels at the right, so they show at every width (one wider than 200px is cut
with "..."). There the label of a negative bar stands just right of the zero line, away from
the category names.
-}
valueLabels : Attribute msg
valueLabels =
    fromCoreAttribute Config.valueLabels


{-| Shows the chart's data table below the plot, for a plan or a report that wants
the numbers on the page next to the picture. It is the same single table that is
otherwise visually hidden (same caption, headers, rows and the 1,000 row bound), now
drawn with borders and a header row. It replaces the hidden table, it is not a
second one, so a screen reader reads the numbers once. Applies to every chart that
has a data table (line, bar, combo, donut, scatter, heat map). For rows to sort,
page or export, use [Klar.Table](Klar-Table) instead.

    Chart.line
        [ Chart.title "Orders per month"
        , Chart.categories [ "Jan", "Feb", "Mar" ]
        , Chart.showTable
        ]
        [ Chart.series "Orders" [ 12, 18, 15 ] ]

-}
showTable : Attribute msg
showTable =
    fromCoreAttribute Config.showTable


{-| Shows the legend of a line or bar chart even for a single series. By default a
line or bar chart shows it for two or more series, and a donut always shows it.
`legend` and `hideLegend` replace each other.
-}
legend : Attribute msg
legend =
    fromCoreAttribute Config.legend


{-| Leaves out the legend of a line, bar or donut chart, for a chart whose series
or slices are named in some other way (a title that says it, a table next to it).
Without the legend of a donut the slices are only named in the tooltips and in
the hidden data table. A donut with `onSelect` keeps its legend buttons, because
they are the keyboard path to the slices: out of sight until the keyboard is on
one of them.
-}
hideLegend : Attribute msg
hideLegend =
    fromCoreAttribute Config.hideLegend


{-| Fixes the lower end of the value axis (the horizontal axis of a horizontal bar
chart; the vertical axis of a scatter chart). Values below it are cut off at the edge of the plot. A limit that cannot
make an axis, such as a minimum above the maximum, is ignored and the axis
follows the data.
-}
yMin : Float -> Attribute msg
yMin arg1 =
    fromCoreAttribute (Config.yMin arg1)


{-| Fixes the upper end of the value axis (the horizontal axis of a horizontal bar
chart; the vertical axis of a scatter chart). Values above it are cut off at the edge of the plot. A limit that cannot
make an axis is ignored and the axis follows the data.
-}
yMax : Float -> Attribute msg
yMax arg1 =
    fromCoreAttribute (Config.yMax arg1)


{-| Starts the value axis of a line chart at zero (or ends it there, for values
below zero). By default the axis of a line chart follows the data, unless the chart
has an `area`. The axis of a bar chart always includes zero: a bar is read by its
length.
-}
includeZero : Attribute msg
includeZero =
    fromCoreAttribute Config.includeZero


{-| A dashed reference line across the plot at a value on the value axis, with a
short label beside it: a target, an alert threshold, a budget.

    Chart.line
        [ Chart.categories [ "Mon", "Tue", "Wed", "Thu" ]
        , Chart.unit "%"
        , Chart.referenceLine 95 "SLA 95 %"
        ]
        [ Chart.series "Uptime" [ 97, 94, 98, 99 ] ]

It is drawn by `line`, `bar`, `combo` (against the left-hand axis, in its format)
and `scatter` (against the vertical axis); in a `horizontal` bar chart it stands
upright, since the value axis is horizontal there. The other charts ignore it; for
the zones of a gauge, meter or heat map use `thresholds`. The axis always reaches the line's
value, so the line is never off the chart, unless a fixed `yMin` or `yMax` leaves
it out: then the limit wins and only the text below says where the line is.

One reference line per chart, by design; the last one given wins. A line that is
not level (the ideal line of a burndown), or a second line, is a series:
`Chart.series "Ideal" [ 40, 30, 20, 10, 0 ] |> Chart.dashed`.

The line has its own color, never a series color, and stays visible in Windows high
contrast. Its label is the text you give, at the start of the line, so it does not
cover the newest values; when the label is empty it is the value, written as the
tooltips write it (with `unit` or `valueFormat`). A chart with a legend lists the
line there. For screen readers the line is a sentence in the chart's text summary
before the data table: "Reference line: SLA 95 %, at 95 %." ("Referanselinje: SLA
95 %, ved 95 %." in Norwegian).

-}
referenceLine : Float -> String -> Attribute msg
referenceLine arg1 arg2 =
    fromCoreAttribute (Config.referenceLine arg1 arg2)


{-| A marker at one point of the category or time axis: a deploy at 14:05, a price
change in March. Make one with `annotationAt` or `annotationOn` and pass them to
`annotations`.
-}
type Annotation
    = Annotation Types.Annotation


{-| Upright dotted markers through the plot at points of the horizontal axis, each
with a short label at its top: deploys, releases, incidents, a price change. This is
the vertical sister of `referenceLine`, which marks a value.

    -- model.deploys : List { at : Time.Posix, version : String }
    Chart.line
        [ Chart.times (List.map .at model.samples)
        , Chart.settings model.settings
        , Chart.annotations
            (List.map (\d -> Chart.annotationAt d.at ("Deploy " ++ d.version)) model.deploys)
        ]
        [ Chart.series "Errors" (List.map .errors model.samples) ]

Drawn by `line`, `bar` and `combo`. A `horizontal` bar chart has its categories
on the vertical axis and draws no markers, but says them in words like the other
charts. The other charts ignore them. The last `annotations` given wins; by default
a chart has none.

The markers have their own color, never a series color, and stay visible in Windows
high contrast. A label sits right of its line, or left of it in the last third of the
plot; a label close to the one before it goes one row down (there is one extra row,
so a third close label comes back to the first row). Keep labels short (a version, a
word): they are not cut, and the full text is always in words below.

For screen readers and the keyboard the markers are words: each is a sentence in the
chart's text summary before the data table ("Annotation: Deploy 2.4, at 14 Dec 2026,
14:05." and in Norwegian "Merknad: Deploy 2.4, ved ..."), and a line ("Annotation:
Deploy 2.4") in the tooltip of the category nearest to it, which the arrow keys read.
An annotation that is not on the axis (a category name that is not there, a moment
on a chart with `categories`) is left out. A moment between two samples sits between
them in time. One a little before the first or after the last moment falls in the
plot's margin and is drawn; one outside the plot (well before the first or after the
last moment) is not drawn but is said in the summary.

-}
annotations : List Annotation -> Attribute msg
annotations list =
    fromCoreAttribute (Config.annotations (List.map (\(Annotation a) -> a) list))


{-| An annotation at a moment, for a chart with `times` or `dates`, with its label
(the empty string for none). On a `times` axis it sits at the moment itself, between
samples when it falls between them; on a `dates` axis it sits on the moment's day in
the zone of the `settings`. A chart with `categories` leaves it out; use
`annotationOn` there.

    Chart.annotationAt deploy.at "Deploy 2.4"

On a `dates` axis an annotation for a `Date` takes the date's first moment, in the
same zone as the `settings`:

    Chart.annotationAt (Date.toPosix (Settings.zone model.settings) launchDate) "Launch"

-}
annotationAt : Time.Posix -> String -> Annotation
annotationAt moment label =
    Annotation (Config.annotationAt moment label)


{-| An annotation at a category, by its name as given to `categories`, with its
label (the empty string for none). It sits in the middle of the category's slot; a
name that is not among the categories leaves it out. A chart with `times` or `dates`
leaves it out; use `annotationAt` there.

    Chart.annotationOn "Mar" "Price change"

-}
annotationOn : String -> String -> Annotation
annotationOn category label =
    Annotation (Config.annotationOn category label)


{-| How a value is written on the axis, in the tooltips, the value labels, the
data table and the `referenceLine`, and in the text of a donut, gauge or meter. Use it for currencies,
percentages and other units. When it is set, `unit` is not added.

    Chart.valueFormat (\amount -> "$" ++ String.fromFloat amount)

The default writes numbers with the separators of the language of `settings` and a real
minus sign (U+2212), with as many decimals as the number needs, and shortens large axis
values ("2.5M"): the ticks of an axis read "−10,000" and "30,000" in English.

When every value on an axis is a whole number, its ticks are whole numbers too: a chart of 0
and 1 incidents has the ticks 0 and 1, never 0.5, so a format without decimals never writes
the same number twice. One value with a fraction gives the axis the steps it needs; then
write the decimals (a rate, an average). A `referenceLine` does not count as a value.

A
`valueFormat` replaces that on the axis too, so give it a grouping format such as
`Format.int` from [Klar.Format](Klar-Format) for large numbers rather than a bare `String.fromFloat`.

-}
valueFormat : (Float -> String) -> Attribute msg
valueFormat arg1 =
    fromCoreAttribute (Config.valueFormat arg1)


{-| A unit written after the value, separated by a non-breaking space: "USD".
It is added in the tooltips, the data table, the legend of a donut, the value
text of a gauge or meter and the text of a `referenceLine`, but not on the axis. It is ignored when `valueFormat`
is set.
-}
unit : String -> Attribute msg
unit arg1 =
    fromCoreAttribute (Config.unit arg1)


{-| The settings of the application (`Klar.Settings`): the language of the built-in
text ("No data to show", "Line chart", "Loading chart" and so on) and of the number
format (English without it, see [Klar.Locale](Klar-Locale)), and the time zone of the time in
"Old data from 14:05". Without it the time is written in UTC and ends in "UTC".

    Chart.settings model.settings

-}
settings : Settings -> Attribute msg
settings arg1 =
    fromCoreAttribute (Config.settings arg1)


{-| Colors the chart by meaning instead of by palette: the first series of a line
or bar chart (the other series keep their palette colors), a sparkline, and a
gauge or meter that has no `thresholds`. The default is `Primary` (blue).
-}
tone : Tone -> Attribute msg
tone arg1 =
    fromCoreAttribute (Config.tone arg1)


{-| The message sent by the "Try again" button of a chart from a `Remote`
(`lineRemote` and its sisters) that failed, and by the marker of old data. The
button is only shown when the problem is worth retrying (see
`Klar.Remote.isRetryable` in [Klar.Remote](Klar-Remote)); a sparkline is too small
for a message and has none.
-}
onRetry : msg -> Attribute msg
onRetry arg1 =
    fromCoreAttribute (Config.onRetry arg1)


{-| Makes every category of a line or bar chart, and every slice of a donut, a
button that sends this message with its position in the lists you gave, counted
from 0: the category of `categories` (or `dates`, or `times`), or the segment of the list given
to `donut`. Use it to drill down: "click the bar of warehouse B to see its late
orders".

    Chart.bar [ Chart.categories warehouses, Chart.onSelect WarehousePicked ]
        [ Chart.series "Late orders" [ 12, 4, 9 ] ]

Each category is a button with a tooltip that shows its values on hover. The
keyboard reaches the categories through the chart's one Tab stop (see the module's
**Keyboard** note): the arrow keys move, Enter or Space sends this message. A
donut's slices take the click, and its legend items are what the keyboard walks.
The "Other" slice of a donut with more than eight slices sends nothing. A chart
with a single category keeps that category's button in the Tab order.

**The index is a position in your list, not an id.** It counts the category (or
date, time or segment) in the order you passed it. Keep that list in the model, and
draw and read the same list:

    type Msg
        = WarehousePicked Int

    chart warehouses =
        Chart.bar [ Chart.categories (List.map .name warehouses), Chart.onSelect WarehousePicked ]
            [ Chart.series "Late orders" (List.map .late warehouses) ]

    WarehousePicked index ->
        case model.warehouses |> List.drop index |> List.head of
            Just warehouse ->
                ( { model | selected = Just warehouse.id }, Cmd.none )

            Nothing ->
                ( model, Cmd.none )

If you sort or filter before drawing, keep the sorted list and index into that one: an
index read against a list in another order picks the wrong item. The `Maybe` is for a
list that changed since the click.

-}
onSelect : (Int -> msg) -> Attribute msg
onSelect arg1 =
    fromCoreAttribute (Config.onSelect arg1)


{-| The text of the empty state, shown when there is nothing to draw: no series,
no values, or a donut whose slices add up to 0. The default is "No data to show".
A sparkline uses it as its accessible label. A gauge or a meter with no value (see
`gauge`) shows it in place of its caption (gauge) or its value (meter) and says it to
screen readers; without it they show a dash and say "No value".
-}
emptyText : String -> Attribute msg
emptyText arg1 =
    fromCoreAttribute (Config.emptyText arg1)


{-| The big text in the middle of a donut or gauge. The default is the total of a
donut and the value of a gauge. A meter writes it as its value text above the
scale.
-}
centerLabel : String -> Attribute msg
centerLabel arg1 =
    fromCoreAttribute (Config.centerLabel arg1)


{-| A small text under the center value of a donut or gauge: "orders". On a gauge
it is also part of the accessible name (which says "Gauge" without it).
-}
centerCaption : String -> Attribute msg
centerCaption arg1 =
    fromCoreAttribute (Config.centerCaption arg1)


{-| The scale of a gauge, meter or heat map: its lowest and its highest value. The
default for a gauge and a meter is 0 to 100; for a heat map it is the lowest and the
highest value in the grid. If the first number is the larger, the two are swapped.

    Chart.range 0 5000

-}
range : Float -> Float -> Attribute msg
range arg1 arg2 =
    fromCoreAttribute (Config.range arg1 arg2)


{-| Zones by upper limit for a gauge, meter or heat map: each zone has an upper
limit, a name and a meaning. A value is in the first zone whose limit it does not
exceed; beyond the last limit, in the last zone.

    Chart.thresholds
        [ { upTo = 70, label = "Normal", tone = Success }
        , { upTo = 90, label = "High", tone = Warning }
        , { upTo = 100, label = "Critical", tone = Danger }
        ]

Here values up to 70 are normal, up to 90 high, and above that critical.

  - **gauge and meter**: the zone the value is in colors the gauge and the value of
    the meter, and screen readers hear its name after the value ("84 %, High"). A
    meter draws every zone on its track, a gauge a short tick across its ring at each limit. Let the last
    limit be the top of the `range`: a meter leaves the part of its track after the
    last limit uncolored. Without thresholds the whole scale has the `tone` of the
    chart.
  - **heatmap**: the cells are colored by their zone instead of the scale; use it when
    the reader acts on the state (ok, warning, critical), not on the size of the
    number. Color is never the only cue: every cell's tooltip, keyboard text and
    data table cell says the zone after the value ("Mon · 14:00: 93 %, Critical"),
    the legend lists the zones by name, and the summary before the data table counts
    the cells of each zone ("Critical: 3 cells."). For a map of states alone, give
    the cells the numbers of the zones (0, 1, 2) and `Chart.valueFormat (\_ -> "")`:
    the words are then the name alone.

An empty `label` gives the zone no name: nothing is said after the value and the
heat map legend leaves it out, so on a heat map name every zone. The zones are sorted
by limit; a limit that is not a finite number leaves its zone out. The last
`thresholds` given wins; the other charts ignore it. Write the names in the language
of the page: they are your text.

-}
thresholds : List { upTo : Float, label : String, tone : Tone } -> Attribute msg
thresholds arg1 =
    fromCoreAttribute (Config.thresholds arg1)


{-| At most this many labels on the horizontal axis of a line, vertical bar or combo chart or
a heat map, and on the category axis of a horizontal bar chart. The rest are left out evenly
(every second, third ... category is named), and the last category always has its label. The
default is 12; a horizontal bar chart names every bar that has a row of at least 14 pixels.
The value is kept between 2 and 60.

There is no need to set it for a narrow chart. Every axis under a plot thins out by itself
with the width of the plot, so that labels never touch, are never cut and stay under their own
place: twelve months ("2026-01") are all named on a wide plot and about every third one on a
phone. An axis of `dates` or `times` takes the next coarser step instead (every hour in
place of every half hour, every second month). Eight categories or fewer go on two lines
before any is left out. Only a name wider than 160 pixels (about 25 letters) ends in "...";
use `horizontal` for names that long. The chart does this with container queries, so it needs
no state. The data table and the tooltips keep every category.

-}
maxLabels : Int -> Attribute msg
maxLabels arg1 =
    fromCoreAttribute (Config.maxLabels arg1)


{-| A line chart with one or more series: a trend over categories, usually time.

    Chart.line [ Chart.title "Orders per month", Chart.categories months ]
        [ Chart.series "2025" [ 12, 18, 9, 22 ]
        , Chart.series "2026" [ 14, 20, 15, 25 ]
        ]

The value axis follows the data; add `includeZero` to start it at zero. A
missing value (see `seriesMaybe`) leaves a gap in the line. The legend shows for
two or more series, and each category has a tooltip with its values.

**Large series.** Above 1000 categories the line is drawn from 500 buckets of
neighbouring categories: each bucket keeps the lowest and the highest point of every
series, and every stretch of a line keeps its first and last point, so a peak or a
dip is never lost and a gap stays a gap. The pointer and the arrow keys then walk
500 slots, not every category. Each slot stands for one real category, whose
tooltip it shows and whose index `onSelect` sends: the first slot the first
category, the last slot the last, and any other the point of the bucket farthest
from the bucket's mean in the first series (its peak or dip). The value axis, the
trend note and the point count in the accessible name use every value; the data
table holds the first 1,000 rows and says how many it leaves out. Markers show on the last point and under the pointer or the keyboard, as
for any line of more than 40 categories. A sparkline of more than 1000 values is
drawn from the same buckets. Bar, combo and scatter charts are not bucketed: keep
them to a few hundred categories or points.

-}
line : List (Attribute msg) -> List Series -> Html msg
line arg1 arg2 =
    Line.line (List.map unwrapAttribute arg1) (List.map unwrapSeries arg2)


{-| Vertical or horizontal bars, grouped or stacked: one group of bars per
category, one bar per series.

    Chart.bar [ Chart.categories months, Chart.stacked ]
        [ Chart.series "Shipped" [ 40, 52, 47 ]
        , Chart.series "Returned" [ 3, 5, 2 ]
        ]

The value axis always includes zero, so a bar is read by its length. A value of 0
draws no bar.

-}
bar : List (Attribute msg) -> List Series -> Html msg
bar arg1 arg2 =
    Bar.bar (List.map unwrapAttribute arg1) (List.map unwrapSeries arg2)


{-| Parts of a whole. It is best with up to six slices: when there are more than
eight, the seven largest are kept and the rest are folded into one slice called
"Other".

    Chart.donut [ Chart.centerCaption "orders" ]
        [ Chart.segment "Shipped" 420, Chart.segment "Pending" 310 ]

The total is written in the middle unless `centerLabel` says otherwise, and the
legend lists every slice with its value and its share of the total. The legend is
shown unless you say `hideLegend`. Slices with a value of 0 are left out.

-}
donut : List (Attribute msg) -> List Segment -> Html msg
donut arg1 arg2 =
    Donut.donut (List.map unwrapAttribute arg1) (List.map unwrapSegment arg2)


{-| A half-circle gauge for one value against a scale (see `range`; the default
is 0 to 100). The zone the value falls in (see `thresholds`) decides the color.

    Chart.gauge [ Chart.centerCaption "of capacity", Chart.unit "%" ] 82

The value is written in the middle unless `centerLabel` says otherwise. A value
outside the scale fills the arc completely or not at all but is written as it is.
A value that is not a number (NaN, infinity) is a missing measurement: the ring is
the neutral track with no zone color, the middle shows a dash and screen readers hear
"No value", or the `emptyText` when it is given (shown under the dash in place of
the caption, so give a gauge that can be empty a `title` to say what it measures).
Screen readers then find an image named by its title, caption and that text, with no
`aria-valuenow`, so a missing value is never read as 0 %. A value the application
does not have is written as `0 / 0`, never 0:

    Chart.gauge [ Chart.title "On time", Chart.emptyText "No deliveries today", Chart.unit "%" ]
        (Maybe.withDefault (0 / 0) model.onTimeRate)

-}
gauge : List (Attribute msg) -> Float -> Html msg
gauge arg1 arg2 =
    Scalar.gauge (List.map unwrapAttribute arg1) arg2


{-| A horizontal meter: the value as a marker on a scale with zones.

    Chart.meter
        [ Chart.range 0 100
        , Chart.title "Warehouse fill"
        , Chart.thresholds
            [ { upTo = 70, label = "Normal", tone = Success }
            , { upTo = 90, label = "High", tone = Warning }
            , { upTo = 100, label = "Critical", tone = Danger }
            ]
        ]
        84

The title and the value are written above the track, and the two ends of the
scale below it. A meter is flat and as wide as its container, so it fits where
a gauge would take too much room. A value that is not a number is a missing
measurement: the value is a dash, the track has no marker and screen readers hear
"No value"; with `emptyText` that text replaces the dash and is what they hear.

-}
meter : List (Attribute msg) -> Float -> Html msg
meter arg1 arg2 =
    Scalar.meter (List.map unwrapAttribute arg1) arg2


{-| A tiny trend line without axes, for a table cell or a tile (see
[Klar.Stat](Klar-Stat)). The last value gets a dot. It needs no categories; give it
an `ariaLabel` that says what it shows, because a sparkline has no title.

    Chart.sparkline
        [ Chart.ariaLabel "Orders, last 7 days", Chart.area, Chart.height 32 ]
        [ 3, 5, 4, 8, 7, 9, 12 ]

Values that are not numbers are left out. With one value there is only the dot,
with none a dash. The default height is 28px and the width fills the container
(see `width`). Above 1000 values the line is drawn from 500 min-max buckets (see
`line`); the summary in its name still uses every value.

-}
sparkline : List (Attribute msg) -> List Float -> Html msg
sparkline arg1 arg2 =
    Sparkline.sparkline (List.map unwrapAttribute arg1) arg2


{-| A line chart from a `Remote`: the skeleton while it loads, the problem with
"Try again" (`onRetry`) when it failed, the empty state, the chart, and the
chart dimmed while it is refreshed or with "Old data from 14:05" when the last
refresh failed. Shape the data with `Remote.map` into a `Data`: the categories
(`byCategory`), days (`byDate`) or moments (`byTime`) and the series together, so they
come from the same response. `categories`, `dates` and `times` in the attributes are
replaced by those of the `Data`.

    Chart.lineRemote
        [ Chart.title "Orders per day"
        , Chart.onRetry ReloadOrders
        , Chart.settings model.settings
        ]
        (Remote.map
            (\days -> Chart.byDate (List.map .day days) [ Chart.series "Orders" (List.map .count days) ])
            model.orders
        )

The chart keeps the same elements around it in every state with data, so the
keyboard focus on a category survives a refresh. Give it an `id`
to move focus there with `Klar.focus` when "Try again" goes away.

-}
lineRemote : List (Attribute msg) -> Remote Data -> Html msg
lineRemote arg1 arg2 =
    RemoteView.lineRemote (List.map unwrapAttribute arg1) (Remote.map unwrapData arg2)


{-| A bar chart from a `Remote`, with every state of `lineRemote`.

    Chart.barRemote [ Chart.horizontal, Chart.onRetry ReloadWarehouses ]
        (Remote.map
            (\rows -> Chart.byCategory (List.map .name rows) [ Chart.series "Late orders" (List.map .late rows) ])
            model.warehouses
        )

-}
barRemote : List (Attribute msg) -> Remote Data -> Html msg
barRemote arg1 arg2 =
    RemoteView.barRemote (List.map unwrapAttribute arg1) (Remote.map unwrapData arg2)


{-| The data of a line or bar chart from a `Remote` (`lineRemote`, `barRemote`):
its categories and its series in one value, made in the `Remote.map` that shapes
the response, so the labels can never come from another request than the values.
-}
type Data
    = Data { categories : List String, dates : List Date, times : List Time.Posix, series : List Types.Series }


{-| Categories named by text, one per value, and the series: what `categories` and
the list of series are to `line` and `bar`.

    Remote.map
        (\rows -> Chart.byCategory (List.map .warehouse rows) [ Chart.series "Orders" (List.map .orders rows) ])
        model.warehouses

-}
byCategory : List String -> List Series -> Data
byCategory arg1 arg2 =
    fromCoreData (Data.byCategory arg1 (List.map unwrapSeries arg2))


{-| Categories that are days, one per value, and the series: what `dates` and the
list of series are to `line` and `bar`. The axis writes the days short and the
tooltips write them whole.

    Remote.map
        (\days -> Chart.byDate (List.map .day days) [ Chart.series "Orders" (List.map .count days) ])
        model.orders

-}
byDate : List Date -> List Series -> Data
byDate arg1 arg2 =
    fromCoreData (Data.byDate arg1 (List.map unwrapSeries arg2))


{-| Categories that are moments, one per value, and the series: what `times` and the
list of series are to `line` and `bar`, for samples finer than a day. The axis is to
scale with ticks on the clock, and the tooltips and the table write each moment whole in
the zone of `settings`.

    Remote.map
        (\samples -> Chart.byTime (List.map .at samples) [ Chart.series "Requests" (List.map .count samples) ])
        model.samples

-}
byTime : List Time.Posix -> List Series -> Data
byTime arg1 arg2 =
    fromCoreData (Data.byTime arg1 (List.map unwrapSeries arg2))


{-| A donut from a `Remote`, with every state of `lineRemote`.

    Chart.donutRemote [ Chart.centerCaption "orders", Chart.onRetry ReloadStatuses ]
        (Remote.map (List.map (\s -> Chart.segment s.name s.count)) model.statuses)

-}
donutRemote : List (Attribute msg) -> Remote (List Segment) -> Html msg
donutRemote arg1 arg2 =
    RemoteView.donutRemote (List.map unwrapAttribute arg1) (Remote.map (List.map unwrapSegment) arg2)


{-| A gauge from a `Remote`: the skeleton while it loads, the problem with "Try
again" when it failed, and the value (dimmed while it is refreshed, with "Old data
from 14:05" when the last refresh failed).

    Chart.gaugeRemote [ Chart.centerCaption "of capacity", Chart.onRetry Reload ]
        (Remote.map .utilization model.warehouse)

Data that arrived but has no value for today (a `Maybe Float`) is a missing
measurement, not 0, so it is never drawn in the lowest zone: map it to `0 / 0` and
give the text to show with `emptyText` (see `gauge`).

    Chart.gaugeRemote
        [ Chart.centerCaption "on time"
        , Chart.emptyText "No deliveries with a time window today"
        , Chart.onRetry Reload
        ]
        (Remote.map (.onTimeRate >> Maybe.withDefault (0 / 0)) model.dashboard)

-}
gaugeRemote : List (Attribute msg) -> Remote Float -> Html msg
gaugeRemote arg1 arg2 =
    RemoteView.gaugeRemote (List.map unwrapAttribute arg1) arg2


{-| A meter from a `Remote`, with every state of `gaugeRemote`.

    Chart.meterRemote [ Chart.title "Warehouse fill", Chart.onRetry Reload ]
        (Remote.map .fill model.warehouse)

A missing value is `0 / 0` with an `emptyText`, as for `gaugeRemote`.

-}
meterRemote : List (Attribute msg) -> Remote Float -> Html msg
meterRemote arg1 arg2 =
    RemoteView.meterRemote (List.map unwrapAttribute arg1) arg2


{-| A sparkline from a `Remote`: a skeleton line while it loads, a dash with the
problem as its name when it failed (there is no room for "Try again"), and the line,
dimmed while it is refreshed. Old data says so in its name.

    Chart.sparklineRemote [ Chart.ariaLabel "Orders, last 7 days" ]
        (Remote.map .lastWeek model.orders)

-}
sparklineRemote : List (Attribute msg) -> Remote (List Float) -> Html msg
sparklineRemote arg1 arg2 =
    RemoteView.sparklineRemote (List.map unwrapAttribute arg1) arg2


unwrapSeries : Series -> Types.Series
unwrapSeries (Series value) =
    Types.Series value


fromCoreSeries : Types.Series -> Series
fromCoreSeries (Types.Series value) =
    Series value


unwrapSegment : Segment -> Types.Segment
unwrapSegment (Segment value) =
    Types.Segment value


fromCoreSegment : Types.Segment -> Segment
fromCoreSegment (Types.Segment value) =
    Segment value


unwrapAttribute : Attribute msg -> Types.Attribute msg
unwrapAttribute (Attribute value) =
    Types.Attribute value


fromCoreAttribute : Types.Attribute msg -> Attribute msg
fromCoreAttribute (Types.Attribute value) =
    Attribute value


unwrapData : Data -> Types.Data
unwrapData (Data value) =
    Types.Data value


fromCoreData : Types.Data -> Data
fromCoreData (Types.Data value) =
    Data value


{-| One point of a scatter chart: where it is on the two axes, and optionally how
big it is and what it is called. Make one with `point`, adjust it with `pointSize`
and `pointLabel`, and collect points in a `pointSeries`.
-}
type Point
    = Point
        { x : Float
        , y : Float
        , size : Maybe Float
        , label : Maybe String
        }


{-| A named group of points that share a color and a legend entry: the data of a
scatter chart. Make one with `pointSeries`, adjust it with `pointSlot`,
`pointTone`, `joined` and `labelled`, and pass a list of them to `scatter`.
-}
type PointSeries
    = PointSeries
        { name : String
        , points : List Types.Point
        , color : Maybe Int
        , tone : Maybe Tone
        , joined : Bool
        , labelled : Bool
        }


{-| The values of a heat map: the names of the rows, the names of the columns and
one number (or a gap) in every cell. Make one with `grid`.
-}
type Grid
    = Grid
        { rows : List String
        , columns : List String
        , cells : List (List (Maybe Float))
        }


{-| Draws the series as bars in a `combo` chart. The bars of the series sit side
by side in each category and the axis they are read against always includes zero.
Without it a series in a `combo` chart is a line. `line` and `bar` ignore it.

    Chart.series "Revenue" [ 120, 140, 90 ] |> Chart.asBars

-}
asBars : Series -> Series
asBars arg1 =
    fromCoreSeries (Data.asBars (unwrapSeries arg1))


{-| Draws the series as a line in a `combo` chart. This is the default, so use it
only to say it on purpose. `line` and `bar` ignore it.
-}
asLine : Series -> Series
asLine arg1 =
    fromCoreSeries (Data.asLine (unwrapSeries arg1))


{-| Plots the series against a second value axis on the right-hand side of a
`combo` chart, for numbers of another size or unit than the others: revenue in
thousands next to a margin in percent. The axis has its own scale, built from the
series on it only, and it is described by `secondaryUnit`, `secondaryValueFormat`,
`secondaryYMin` and `secondaryYMax`. Without a series on it there is no right
axis, and `line` and `bar` ignore it. If every series of the chart is on it, there
is no right axis: the second axis (with its limits, format and unit) is the only
one and stands on the left. Bars on it start at its zero.

    Chart.series "Margin" [ 12, 15, 11 ] |> Chart.secondaryAxis

-}
secondaryAxis : Series -> Series
secondaryAxis arg1 =
    fromCoreSeries (Data.secondaryAxis (unwrapSeries arg1))


{-| Like `unit`, for the series on the second axis of a `combo` chart: written
after the tick labels of that axis and after the values in the tooltips and in the
data table, whose column header of such a series says it too ("Margin (%)"). In
the labels and values it is ignored when `secondaryValueFormat` is set.
-}
secondaryUnit : String -> Attribute msg
secondaryUnit arg1 =
    fromCoreAttribute (Config.secondaryUnit arg1)


{-| Like `valueFormat`, for the second axis of a `combo` chart: how its ticks, its
tooltip values and its table values are written.

    Chart.secondaryValueFormat (\share -> String.fromFloat share ++ " %")

-}
secondaryValueFormat : (Float -> String) -> Attribute msg
secondaryValueFormat arg1 =
    fromCoreAttribute (Config.secondaryValueFormat arg1)


{-| Fixes the lower end of the second axis of a `combo` chart, like `yMin` for the
first. A limit that cannot make an axis is ignored.
-}
secondaryYMin : Float -> Attribute msg
secondaryYMin arg1 =
    fromCoreAttribute (Config.secondaryYMin arg1)


{-| Fixes the upper end of the second axis of a `combo` chart, like `yMax` for the
first. A limit that cannot make an axis is ignored.
-}
secondaryYMax : Float -> Attribute msg
secondaryYMax arg1 =
    fromCoreAttribute (Config.secondaryYMax arg1)


{-| Bars and lines in one plot, over the same categories: revenue as bars with the
margin as a line. A series is a line unless it says `asBars`; one that says
`secondaryAxis` is read against a second value axis on the right.

    Chart.combo [ Chart.title "Revenue and margin", Chart.categories months, Chart.secondaryUnit "%" ]
        [ Chart.series "Revenue" [ 120, 140, 90, 160 ] |> Chart.asBars
        , Chart.series "Margin" [ 12, 15, 11, 18 ] |> Chart.secondaryAxis
        ]

The bars sit side by side (`stacked` is ignored), the first axis always includes
zero when it has bars, and the gridlines follow the first axis only. When every
series says `secondaryAxis` that axis is the only one, on the left. The legend
shows for two or more series, each category has a tooltip with the values of all
its series, and the hidden data table has a column per series. With `onSelect` every
category is a button.

On a time axis (`dates` or `times`) a combo chart is placed in time like a vertical bar
chart: dates that are not evenly spaced and all moments sit at their place, with the
ticks of the time axis, each bar as wide as the smallest step between two dates (so
bars never overlap), and a line is bridged by a dashed line over a hole in the dates.
The arrow keys walk the days in time order, and the hidden table lists them in the order
given. Daily revenue with the average of its last 7 points:

    import Klar.Chart as Chart
    import Klar.Date exposing (Date)

    dailyRevenue : List { day : Date, amount : Float } -> Html msg
    dailyRevenue days =
        let
            amounts =
                List.map .amount days

            -- the mean of a point and the six points before it, whatever the days between them
            average i =
                let
                    week =
                        List.drop (max 0 (i - 6)) (List.take (i + 1) amounts)
                in
                List.sum week / toFloat (max 1 (List.length week))
        in
        Chart.combo [ Chart.title "Daily revenue", Chart.dates (List.map .day days) ]
            [ Chart.series "Revenue" amounts |> Chart.asBars
            , Chart.series "Average of the last 7 points" (List.indexedMap (\i _ -> average i) amounts)
            ]

-}
combo : List (Attribute msg) -> List Series -> Html msg
combo arg1 arg2 =
    Combo.combo (List.map unwrapAttribute arg1) (List.map unwrapSeries arg2)


{-| A combo chart from a `Remote`, with every state of `lineRemote`: it takes the
same `Data`, with its categories (`byCategory`), days (`byDate`) or moments (`byTime`)
and its series together.

    Chart.comboRemote [ Chart.secondaryUnit "%", Chart.onRetry ReloadSales ]
        (Remote.map
            (\rows ->
                Chart.byCategory (List.map .month rows)
                    [ Chart.series "Revenue" (List.map .revenue rows) |> Chart.asBars
                    , Chart.series "Margin" (List.map .margin rows) |> Chart.secondaryAxis
                    ]
            )
            model.sales
        )

-}
comboRemote : List (Attribute msg) -> Remote Data -> Html msg
comboRemote arg1 arg2 =
    RemoteView.comboRemote (List.map unwrapAttribute arg1) (Remote.map unwrapData arg2)


{-| A point at `x` and `y` on the two axes of a scatter chart. A point whose `x` or
`y` is not a number (NaN, infinity) is not drawn (and not listed in the table), but it keeps its place in the index of `onSelect`.

    Chart.point 12.5 340

-}
point : Float -> Float -> Point
point arg1 arg2 =
    fromCorePoint (Data.point arg1 arg2)


{-| Gives a point a size, which turns the scatter chart into a bubble chart: the
area of the bubble follows the size, from 6 to 28 pixels across. A size that is not
a positive number is ignored. `sizeLabel` says what the size means.

    Chart.point 12.5 340 |> Chart.pointSize 58

-}
pointSize : Float -> Point -> Point
pointSize arg1 arg2 =
    fromCorePoint (Data.pointSize arg1 (unwrapPoint arg2))


{-| Names a point. The name is written in its tooltip, in the hidden data table and
in its text alternative.

    Chart.point 12.5 340 |> Chart.pointLabel "Oslo"

-}
pointLabel : String -> Point -> Point
pointLabel arg1 arg2 =
    fromCorePoint (Data.pointLabel arg1 (unwrapPoint arg2))


{-| A named list of points: one color and marker shape, one entry in the legend. Points that are not
finite numbers are not drawn, but they keep their place in the index of `onSelect`.

    Chart.pointSeries "Warehouses" [ Chart.point 12.5 340, Chart.point 20 410 ]

-}
pointSeries : String -> List Point -> PointSeries
pointSeries arg1 arg2 =
    fromCorePointSeries (Data.pointSeries arg1 (List.map unwrapPoint arg2))


{-| Gives the point series palette slot 1 to 8, like `withSlot` for a `Series`.
-}
pointSlot : Int -> PointSeries -> PointSeries
pointSlot arg1 arg2 =
    fromCorePointSeries (Data.pointSlot arg1 (unwrapPointSeries arg2))


{-| Colors the point series by meaning (`Success`, `Warning`, `Danger` ...), like
`withTone` for a `Series`. The `Tone` type is in [Klar.Theme](Klar-Theme).
-}
pointTone : Tone -> PointSeries -> PointSeries
pointTone arg1 arg2 =
    fromCorePointSeries (Data.pointTone arg1 (unwrapPointSeries arg2))


{-| Joins the points of the series with a line in the order given: a route through
its stops, a path over a floor plan, a trajectory. Without it (the default) the
points stand alone and their order does not matter.

    Chart.pointSeries "Truck 1" (List.map (\s -> Chart.point s.east s.north |> Chart.pointLabel s.name) route.stops)
        |> Chart.joined
        |> Chart.labelled

The line is 2 pixels in the series color and goes under the points; it skips a point
that is not a finite number (the line then goes straight to the next one). For
screen readers and the keyboard the order is words: the arrow keys walk the points in
the order given, each tooltip ends with its place ("Point 2 of 5"), and the summary
before the data table says "Truck 1: 5 points in order, from Depot to Kongsberg."
(named by `pointLabel`, or by their x and y). A series of one point has no line.

-}
joined : PointSeries -> PointSeries
joined arg1 =
    fromCorePointSeries (Data.joined (unwrapPointSeries arg1))


{-| Writes the `pointLabel` of each point of the series beside it, in the plot. By
default a label is only in the tooltip, the data table and the text alternative.
Use it for a few points (the stops of a route, the outliers); on a dense cloud the
labels cover each other. A point without a `pointLabel` gets none. The written labels
are hidden from screen readers, which already hear each label with its point.
-}
labelled : PointSeries -> PointSeries
labelled arg1 =
    fromCorePointSeries (Data.labelled (unwrapPointSeries arg1))


{-| A scatter chart: every point at its x and y on two numeric axes, to show how two
numbers relate. Add `pointSize` to the points for a bubble chart.

    Chart.scatter
        [ Chart.title "Orders against distance"
        , Chart.xAxisLabel "Distance (km)"
        , Chart.yAxisLabel "Orders"
        ]
        [ Chart.pointSeries "Warehouses"
            [ Chart.point 12.5 340 |> Chart.pointLabel "Oslo"
            , Chart.point 80 120 |> Chart.pointLabel "Bergen"
            ]
        ]

**Days on the x axis.** `x` is a number: give the day as `Date.toEpochDay` and write it back
with `xValueFormat`. Cycle time per closed issue:

    Chart.scatter
        [ Chart.title "Cycle time per closed issue"
        , Chart.xAxisLabel "Closed"
        , Chart.xValueFormat (\day -> Format.dateShort Locale.en (Date.fromEpochDay (round day)))
        , Chart.yAxisLabel "Days"
        ]
        [ Chart.pointSeries "Issues"
            (List.map
                (\issue ->
                    Chart.point (toFloat (Date.toEpochDay issue.closed)) issue.days
                        |> Chart.pointLabel issue.title
                )
                model.issues
            )
        ]

The ticks are then whole days at even steps (every 10 or 20 days), not the first of each month.

Both axes follow the data; `xMin`, `xMax`, `yMin` and `yMax` fix them. Points are
drawn a little transparent, so overlapping points can be told apart, but crowded
data is not thinned out. The legend shows for two or more series. With `onSelect`
every point is a button that sends its index in all the points of all the series,
counted in the order given. The index counts every point given, also those that are
not drawn because their x or y is not a finite number. The hidden data table has the columns series, label, x,
y and size.

-}
scatter : List (Attribute msg) -> List PointSeries -> Html msg
scatter arg1 arg2 =
    Scatter.scatter (List.map unwrapAttribute arg1) (List.map unwrapPointSeries arg2)


{-| A scatter chart from a `Remote`, with every state of `lineRemote`.

    Chart.scatterRemote [ Chart.onRetry ReloadWarehouses ]
        (Remote.map
            (\rows -> [ Chart.pointSeries "Warehouses" (List.map (\r -> Chart.point r.distance r.orders) rows) ])
            model.warehouses
        )

-}
scatterRemote : List (Attribute msg) -> Remote (List PointSeries) -> Html msg
scatterRemote arg1 arg2 =
    RemoteView.scatterRemote (List.map unwrapAttribute arg1) (Remote.map (List.map unwrapPointSeries) arg2)


{-| The title of the horizontal axis of a scatter chart ("Distance (km)"). It is
also the header of the x column of the hidden data table. Only `scatter` draws it;
the other charts ignore it.
-}
xAxisLabel : String -> Attribute msg
xAxisLabel arg1 =
    fromCoreAttribute (Config.xAxisLabel arg1)


{-| The title of the vertical axis of a scatter chart ("Orders"). It is also the
header of the y column of the hidden data table. Only `scatter` draws it; the other
charts ignore it.
-}
yAxisLabel : String -> Attribute msg
yAxisLabel arg1 =
    fromCoreAttribute (Config.yAxisLabel arg1)


{-| Fixes the lower end of the horizontal axis of a scatter chart; the vertical axis
uses `yMin`. A limit that cannot make an axis is ignored.
-}
xMin : Float -> Attribute msg
xMin arg1 =
    fromCoreAttribute (Config.xMin arg1)


{-| Fixes the upper end of the horizontal axis of a scatter chart; the vertical axis
uses `yMax`. A limit that cannot make an axis is ignored.
-}
xMax : Float -> Attribute msg
xMax arg1 =
    fromCoreAttribute (Config.xMax arg1)


{-| How an x value is written on the horizontal axis of a scatter chart, in the
tooltips and in the data table; the y values use `valueFormat`.

    Chart.xValueFormat (\km -> String.fromFloat km ++ " km")

-}
xValueFormat : (Float -> String) -> Attribute msg
xValueFormat arg1 =
    fromCoreAttribute (Config.xValueFormat arg1)


{-| What the size of a bubble means, for the tooltips and the data table: with
`sizeLabel "Orders"` they say "Size (Orders)".
-}
sizeLabel : String -> Attribute msg
sizeLabel arg1 =
    fromCoreAttribute (Config.sizeLabel arg1)


{-| The data of a heat map: the row names, the column names, and the cells row by
row, each row a list with one value per column. `Nothing` is a cell without a
measurement, drawn hatched and read as "No value". A row with fewer cells than there
are columns is padded with gaps, and cells beyond the columns are ignored.

    Chart.grid
        { rows = [ "Mon", "Tue" ]
        , columns = [ "Morning", "Noon", "Evening" ]
        , cells = [ [ Just 4, Just 9, Nothing ], [ Just 2, Just 7, Just 12 ] ]
        }

-}
grid : { rows : List String, columns : List String, cells : List (List (Maybe Float)) } -> Grid
grid arg1 =
    fromCoreGrid (Data.grid arg1)


{-| A heat map: a grid of rows and columns where the color of each cell shows its
value, darker for more. The scale runs from the smallest to the largest value, or
from `range` low to high, in seven steps of the first chart color, and a legend bar
with the lowest and the highest value is drawn unless you say `hideLegend`.
`valueLabels` writes the value in each cell (not on a grid of more than 24 columns
or 60 rows).

    Chart.heatmap [ Chart.title "Orders by weekday and time", Chart.valueLabels ]
        (Chart.grid
            { rows = [ "Mon", "Tue" ]
            , columns = [ "Morning", "Noon", "Evening" ]
            , cells = [ [ Just 4, Just 9, Nothing ], [ Just 2, Just 7, Just 12 ] ]
            }
        )

With `onSelect` every cell is a button that sends its index counted row by row
(`row * columnCount + column`). The hidden data table has a row per grid row. With
`thresholds` the cells are colored by named zones (ok, warning, critical) instead of
the scale.

-}
heatmap : List (Attribute msg) -> Grid -> Html msg
heatmap arg1 arg2 =
    Heatmap.heatmap (List.map unwrapAttribute arg1) (unwrapGrid arg2)


{-| A heat map from a `Remote`, with every state of `lineRemote`.

    Chart.heatmapRemote [ Chart.onRetry ReloadOrders ]
        (Remote.map toGrid model.orders)

-}
heatmapRemote : List (Attribute msg) -> Remote Grid -> Html msg
heatmapRemote arg1 arg2 =
    RemoteView.heatmapRemote (List.map unwrapAttribute arg1) (Remote.map unwrapGrid arg2)


unwrapPoint : Point -> Types.Point
unwrapPoint (Point value) =
    Types.Point value


fromCorePoint : Types.Point -> Point
fromCorePoint (Types.Point value) =
    Point value


unwrapPointSeries : PointSeries -> Types.PointSeries
unwrapPointSeries (PointSeries value) =
    Types.PointSeries value


fromCorePointSeries : Types.PointSeries -> PointSeries
fromCorePointSeries (Types.PointSeries value) =
    PointSeries value


unwrapGrid : Grid -> Types.Grid
unwrapGrid (Grid value) =
    Types.Grid value


fromCoreGrid : Types.Grid -> Grid
fromCoreGrid (Types.Grid value) =
    Grid value
