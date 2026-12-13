module Klar.Chart.Combo exposing (combo, comboBody)

{-| Combo chart: bars and lines in one plot, with an optional secondary axis.

This is the scaffold (slice S1): the states, the text alternative and the hidden
data table are drawn, the plot itself is an empty placeholder until the drawing is
built.

-}

import Html exposing (Html)
import Klar.Chart.Config exposing (configure, heightOf)
import Klar.Chart.Preparation exposing (hasAnyValue, prepare, tableRows)
import Klar.Chart.Shared exposing (dataTable, header, plotFrame, shell, withState)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute, Config, Prepared, Series)
import Klar.Internal as Internal


combo : List (Attribute msg) -> List Series -> Html msg
combo attributes seriesList =
    let
        config =
            configure attributes

        prepared =
            prepare config seriesList
    in
    withState config "combo" (heightOf config 220) (prepared.n > 0 && hasAnyValue prepared) (\() -> comboBody config prepared)


comboBody : Config msg -> Prepared -> Html msg
comboBody config prepared =
    let
        t =
            texts config.locale
    in
    shell config
        "combo"
        []
        [ header config
        , plotFrame config
            (heightOf config 220)
            40
            (summaryLine config t.combo (List.length prepared.series) prepared.n)
            (Html.div [ Internal.cls [ "klar-chart__plot" ] ] [])
            []
            []
        , dataTable config
            (t.category :: List.map .name prepared.series)
            (tableRows config prepared)
        ]
