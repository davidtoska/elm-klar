module Klar.Chart.Texts exposing (..)

{-| Localized chart vocabulary and accessible chart summary text.
-}

import Klar.Chart.Data exposing (byCategory, byDate, dashed, noData, segment, segmentSlot, segmentTone, series, seriesMaybe, withSlot, withTone)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        plural n one other =
            Format.plural loc n { one = one, other = other }
    in
    { noData = pick "Ingen data å vise" "No data to show"
    , loading = pick "Laster diagram" "Loading chart"
    , line = pick "Linjediagram" "Line chart"
    , bar = pick "Stolpediagram" "Bar chart"
    , donut = pick "Smultringdiagram" "Donut chart"
    , gauge = pick "Måler" "Gauge"
    , meter = pick "Måler" "Meter"
    , sparkline = pick "Trend" "Trend"
    , combo = pick "Kombinert diagram" "Combo chart"
    , scatter = pick "Punktdiagram" "Scatter chart"
    , heatmap = pick "Varmekart" "Heat map"
    , x = pick "X" "X"
    , y = pick "Y" "Y"
    , label = pick "Navn" "Label"
    , size = pick "Størrelse" "Size"
    , series = pick "Serie" "Series"
    , row = pick "Rad" "Row"
    , column = pick "Kolonne" "Column"
    , cell = pick "Celle" "Cell"
    , category = pick "Kategori" "Category"
    , value = pick "Verdi" "Value"
    , share = pick "Andel" "Share"
    , total = pick "Totalt" "Total"
    , other = pick "Andre" "Other"
    , tableTruncated = \n -> pick ("... og " ++ Format.int loc n ++ " rader til") ("... and " ++ Format.int loc n ++ " more rows")
    , tableShowMore =
        \n ->
            pick
                ("Vis " ++ Format.int loc n ++ " " ++ plural n "rad" "rader" ++ " til")
                ("Show " ++ Format.int loc n ++ " more " ++ plural n "row" "rows")
    , tableRowsFrom = \a b -> pick ("Rad " ++ Format.int loc a ++ " til " ++ Format.int loc b) ("Rows " ++ Format.int loc a ++ " to " ++ Format.int loc b)
    , seriesCount = \n -> Format.int loc n ++ " " ++ plural n (pick "serie" "series") (pick "serier" "series")
    , pointCount = \n -> Format.int loc n ++ " " ++ plural n (pick "punkt" "point") (pick "punkter" "points")
    , segmentCount = \n -> Format.int loc n ++ " " ++ plural n (pick "del" "segment") (pick "deler" "segments")
    , of_ = pick "av" "of"
    , low = pick "lavest" "low"
    , high = pick "høyest" "high"
    , last = pick "siste" "last"
    , from_ = pick "fra" "from"
    , to_ = pick "til" "to"
    , noValue = pick "Ingen verdi" "No value"
    , keysHint = pick "Piltastene flytter, Enter velger" "Arrow keys move, Enter selects"
    }


chartName : Config msg -> String
chartName config =
    case ( config.ariaLabel, config.title ) of
        ( Just label, _ ) ->
            label

        ( Nothing, Just text ) ->
            text

        _ ->
            ""


{-| The text alternative of a heat map: its kind, its name, and the size of the
grid in rows and columns.
-}
gridSummaryLine : Config msg -> Int -> Int -> String
gridSummaryLine config rowCount columnCount =
    let
        t =
            texts config.locale

        pick nb en =
            Locale.pick config.locale { nb = nb, en = en }

        plural n one other =
            Format.plural config.locale n { one = one, other = other }

        rows =
            Format.int config.locale rowCount ++ " " ++ plural rowCount (pick "rad" "row") (pick "rader" "rows")

        columns =
            Format.int config.locale columnCount ++ " " ++ plural columnCount (pick "kolonne" "column") (pick "kolonner" "columns")
    in
    String.join ". "
        (List.filter (\s -> s /= "")
            [ t.heatmap
            , chartName config
            , rows ++ ", " ++ columns
            ]
        )


{-| One sentence of the trend note (see `Klar.Chart.Shared.trendNote`): a value
and its category are written as `12 (Jan)`. `name` is the series name (left out
when empty); `ends` gives the first and the last value of a series read in order
(a line), `Nothing` for categories that are not a sequence; `low` and `high` are
the extremes. A series with a single value is only that value.

    "Revenue: from 12 (Jan) to 25 (Apr), low 9 (Mar), high 25 (Apr)."

-}
trendSentence :
    Locale
    ->
        { name : String
        , ends : Maybe { first : String, last : String }
        , low : String
        , high : String
        , single : Bool
        }
    -> String
trendSentence loc parts =
    let
        t =
            texts loc

        body =
            if parts.single then
                parts.low

            else
                String.join ", "
                    (List.filterMap identity
                        [ Maybe.map (\e -> t.from_ ++ " " ++ e.first ++ " " ++ t.to_ ++ " " ++ e.last) parts.ends
                        , Just (t.low ++ " " ++ parts.low)
                        , Just (t.high ++ " " ++ parts.high)
                        ]
                    )

        sentence =
            if parts.name == "" then
                capitalize body

            else
                parts.name ++ ": " ++ body
    in
    sentence ++ "."


{-| A value with the category it belongs to, as the trend note writes it.
-}
valueIn : String -> String -> String
valueIn value category =
    if category == "" then
        value

    else
        value ++ " (" ++ category ++ ")"


{-| The Pearson correlation of points, or `Nothing` with fewer than two points or no
spread in x or in y. Computed once per chart, over all drawn points.
-}
correlation : List ( Float, Float ) -> Maybe Float
correlation points =
    let
        n =
            toFloat (List.length points)

        mean values =
            List.sum values / n

        mx =
            mean (List.map Tuple.first points)

        my =
            mean (List.map Tuple.second points)

        sxy =
            List.sum (List.map (\( x, y ) -> (x - mx) * (y - my)) points)

        sxx =
            List.sum (List.map (\( x, _ ) -> (x - mx) * (x - mx)) points)

        syy =
            List.sum (List.map (\( _, y ) -> (y - my) * (y - my)) points)
    in
    if n < 2 || sxx <= 0 || syy <= 0 then
        Nothing

    else
        Just (sxy / sqrt (sxx * syy))


{-| The relation of x and y in one word ("Relation: rising."): rising or falling when
the correlation is at least 0.3 either way, none between.
-}
relationSentence : Locale -> Float -> String
relationSentence loc r =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        word =
            if r >= 0.3 then
                pick "stigende" "rising"

            else if r <= -0.3 then
                pick "fallende" "falling"

            else
                pick "ingen" "none"
    in
    pick "Sammenheng" "Relation" ++ ": " ++ word ++ "."


{-| The name of a reference line without a label of its own (`Chart.referenceLine`).
-}
referenceName : Locale -> String
referenceName loc =
    Locale.pick loc { nb = "Referanselinje", en = "Reference line" }


{-| The reference line in words, for the trend note: its label (left out when
empty) and its value, formatted as the tooltips format values.

    "Reference line: SLA 95 %, at 95 %."

-}
referenceSentence : Locale -> String -> String -> String
referenceSentence loc label value =
    let
        at =
            Locale.pick loc { nb = "ved", en = "at" }
    in
    if label == "" then
        referenceName loc ++ " " ++ at ++ " " ++ value ++ "."

    else
        referenceName loc ++ ": " ++ label ++ ", " ++ at ++ " " ++ value ++ "."


annotationName : Locale -> String
annotationName loc =
    Locale.pick loc { nb = "Merknad", en = "Annotation" }


{-| An annotation in words, for the trend note: its label (left out when empty) and
where it sits on the axis, written as the axis writes it in the data table.

    "Annotation: Deploy 2.4, at 14 Dec 2026, 14:05."

-}
annotationSentence : Locale -> String -> String -> String
annotationSentence loc label place =
    let
        at =
            Locale.pick loc { nb = "ved", en = "at" }
    in
    if label == "" then
        annotationName loc ++ " " ++ at ++ " " ++ place ++ "."

    else
        annotationName loc ++ ": " ++ label ++ ", " ++ at ++ " " ++ place ++ "."


{-| An annotation as a line of the tooltip of the category it is nearest to.

    "Annotation: Deploy 2.4"

-}
annotationTip : Locale -> String -> String
annotationTip loc label =
    if label == "" then
        annotationName loc

    else
        annotationName loc ++ ": " ++ label


{-| A joined point series in words, for the trend note: how many points it joins
and its first and last point.

    "Truck 1: 5 points in order, from Depot to Kongsberg."

-}
joinedSentence : Locale -> String -> Int -> String -> String -> String
joinedSentence loc name count first last =
    let
        t =
            texts loc
    in
    name
        ++ ": "
        ++ t.pointCount count
        ++ Locale.pick loc { nb = " i rekkefølge, fra ", en = " in order, from " }
        ++ first
        ++ " "
        ++ t.to_
        ++ " "
        ++ last
        ++ "."


{-| How many cells of a heat map are in a state, for the trend note.

    "Critical: 3 cells."

-}
stateCountSentence : Locale -> String -> Int -> String
stateCountSentence loc label count =
    label
        ++ ": "
        ++ Format.int loc count
        ++ " "
        ++ Format.plural loc count { one = Locale.pick loc { nb = "celle", en = "cell" }, other = Locale.pick loc { nb = "celler", en = "cells" } }
        ++ "."


{-| The place of a point in a joined series, for its tooltip: "Point 2 of 5".
-}
orderTip : Locale -> Int -> Int -> String
orderTip loc place count =
    Locale.pick loc { nb = "Punkt", en = "Point" }
        ++ " "
        ++ Format.int loc place
        ++ " "
        ++ (texts loc).of_
        ++ " "
        ++ Format.int loc count


capitalize : String -> String
capitalize text =
    case String.uncons text of
        Just ( c, rest ) ->
            String.cons (Char.toUpper c) rest

        Nothing ->
            text


summaryLine : Config msg -> String -> Int -> Int -> String
summaryLine config kindLabel seriesCount pointCount =
    let
        t =
            texts config.locale

        name =
            chartName config
    in
    String.join ". "
        (List.filter (\s -> s /= "")
            [ kindLabel
            , name
            , t.seriesCount seriesCount ++ ", " ++ t.pointCount pointCount
            ]
        )
