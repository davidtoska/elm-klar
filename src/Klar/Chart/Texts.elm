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
    , seriesCount = \n -> Format.int loc n ++ " " ++ plural n (pick "serie" "series") (pick "serier" "series")
    , pointCount = \n -> Format.int loc n ++ " " ++ plural n (pick "punkt" "point") (pick "punkter" "points")
    , segmentCount = \n -> Format.int loc n ++ " " ++ plural n (pick "del" "segment") (pick "deler" "segments")
    , of_ = pick "av" "of"
    , low = pick "lavest" "low"
    , high = pick "høyest" "high"
    , last = pick "siste" "last"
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
