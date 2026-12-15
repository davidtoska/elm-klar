module Klar.Chart.Scalar exposing (..)

{-| Gauge and meter rendering against a configured measurement range.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Chart.Colors exposing (colorClass, toneClass, toneClassFor)
import Klar.Chart.Config exposing (area, ariaLabel, categories, centerCaption, centerLabel, configure, dates, description, emptyText, height, heightOf, hideLegend, horizontal, id, includeZero, legend, locale, maxLabels, onRetry, onSelect, pointsOnHover, range, selectable, settings, showLegend, stacked, thresholds, title, tone, unit, valueFormat, valueLabels, width, yMax, yMin, zoneFor, zoneToneFor)
import Klar.Chart.Numbers exposing (compact, dropTrailingZeros, firstJust, formatLabel, formatTick, formatValue, isWhole, missingOr, num, pct, percentText, roundTo, sanitize, smartFormat, stepDecimals, tickGutter, trimFraction)
import Klar.Chart.Shared exposing (categoryElement, dataTable, gridLine, header, legendIfWanted, legendView, maskLayer, plotFrame, shell, stateOf, withState, withStateInside, xLabel, xTick, yLabel)
import Klar.Chart.Texts exposing (summaryLine, texts)
import Klar.Chart.Types exposing (Attribute(..), Axis, Config, Data(..), LegendItem, PSeries, Piece, Prepared, Segment(..), Series(..), Slice, State(..), Texts)
import Klar.Internal as Internal
import Klar.Theme as Theme exposing (Tone(..))


gauge : List (Attribute msg) -> Float -> Html msg
gauge attributes rawValue =
    let
        config =
            configure attributes

        t =
            texts config.locale

        measured =
            sanitize rawValue

        scaleStart =
            Maybe.withDefault 0 config.rangeMin

        scaleEnd =
            Maybe.withDefault 100 config.rangeMax

        value =
            Maybe.withDefault scaleStart measured

        low =
            min scaleStart scaleEnd

        high =
            max scaleStart scaleEnd

        fractionOf v =
            if high - low <= 0 then
                0

            else
                clamp 0 1 ((v - low) / (high - low))

        cls =
            toneClassFor config (zoneToneFor config value)

        zoneMarks =
            config.thresholds
                |> List.map (\zone -> fractionOf zone.upTo)
                |> List.filter (\f -> f > 0.001 && f < 0.999)
                |> List.map
                    (\f ->
                        Html.span
                            [ Internal.cls [ "klar-chart__gauge-mark" ]
                            , Internal.styleVars [ ( "--klar-f", String.fromFloat (roundTo 3 f) ) ]
                            ]
                            []
                    )

        ( valueText, spokenValue ) =
            spoken config t measured

        label =
            String.join ". "
                (List.filter (\x -> x /= "")
                    [ Maybe.withDefault "" (firstJust [ config.ariaLabel, config.title ])
                    , Maybe.withDefault t.gauge config.centerCaption
                    ]
                )
    in
    withState config
        "gauge"
        110
        True
        (\() ->
            shell config
                "gauge"
                []
                [ header config
                , Html.div
                    [ Internal.cls [ "klar-chart__gauge" ]
                    , Attr.attribute "role" "meter"
                    , Attr.attribute "aria-label" label
                    , Attr.attribute "aria-valuemin" (String.fromFloat low)
                    , Attr.attribute "aria-valuemax" (String.fromFloat high)
                    , Attr.attribute "aria-valuenow" (String.fromFloat (clamp low high value))
                    , Attr.attribute "aria-valuetext" spokenValue
                    ]
                    ([ Html.div
                        [ Internal.cls [ "klar-chart__gauge-arc", cls ]
                        , Internal.styleVars
                            [ ( "--klar-f"
                              , case measured of
                                    Just _ ->
                                        String.fromFloat (roundTo 3 (fractionOf value))

                                    Nothing ->
                                        "0"
                              )
                            ]
                        , Attr.title spokenValue
                        ]
                        []
                     ]
                        ++ zoneMarks
                        ++ [ Html.div [ Internal.cls [ "klar-chart__center", "klar-chart__center--gauge" ] ]
                                [ Html.span [ Internal.cls [ "klar-chart__center-value" ] ] [ Html.text valueText ]
                                , Internal.viewMaybe (\text -> Html.span [ Internal.cls [ "klar-chart__center-caption" ] ] [ Html.text text ]) config.centerCaption
                                ]
                           , Html.div [ Internal.cls [ "klar-chart__gauge-scale", "klar-tabular" ], Attr.attribute "aria-hidden" "true" ]
                                [ Html.span [] [ Html.text (formatLabel config low) ]
                                , Html.span [] [ Html.text (formatLabel config high) ]
                                ]
                           ]
                    )
                ]
        )


meter : List (Attribute msg) -> Float -> Html msg
meter attributes rawValue =
    let
        config =
            configure attributes

        t =
            texts config.locale

        measured =
            sanitize rawValue

        scaleStart =
            Maybe.withDefault 0 config.rangeMin

        scaleEnd =
            Maybe.withDefault 100 config.rangeMax

        value =
            Maybe.withDefault scaleStart measured

        low =
            min scaleStart scaleEnd

        high =
            max scaleStart scaleEnd

        position v =
            if high - low <= 0 then
                0

            else
                clamp 0 100 (100 * (v - low) / (high - low))

        zones =
            case config.thresholds of
                [] ->
                    [ { upTo = high, label = "", tone = Maybe.withDefault Primary config.tone } ]

                list ->
                    list

        zoneStarts =
            low :: List.map .upTo zones

        zoneViews =
            List.map2
                (\start zone ->
                    Html.span
                        [ Internal.cls [ "klar-meter__zone", toneClass zone.tone ]
                        , Internal.styleVars [ ( "left", pct (position start) ), ( "width", pct (max 0 (position zone.upTo - position start)) ) ]
                        ]
                        []
                )
                zoneStarts
                zones

        current =
            zoneToneFor config value |> Maybe.withDefault Primary

        ( valueText, spokenValue ) =
            spoken config t measured

        name =
            Maybe.withDefault t.meter (firstJust [ config.ariaLabel, config.title ])
    in
    withState config
        "meter"
        40
        True
        (\() ->
            Html.figure
                [ Internal.cls [ "klar-chart", "klar-chart--meter" ]
                , Attr.attribute "role" "meter"
                , Attr.attribute "aria-label" name
                , Attr.attribute "aria-valuemin" (String.fromFloat low)
                , Attr.attribute "aria-valuemax" (String.fromFloat high)
                , Attr.attribute "aria-valuenow" (String.fromFloat (clamp low high value))
                , Attr.attribute "aria-valuetext" spokenValue
                ]
                [ Html.div [ Internal.cls [ "klar-meter__head" ] ]
                    [ Html.span [ Internal.cls [ "klar-meter__label" ] ] [ Html.text (Maybe.withDefault "" config.title) ]
                    , Html.span [ Internal.cls [ "klar-meter__value", "klar-tabular", toneClass current ] ] [ Html.text valueText ]
                    ]
                , Html.div [ Internal.cls [ "klar-meter__track" ], Attr.attribute "aria-hidden" "true" ]
                    (zoneViews
                        ++ (case measured of
                                Just _ ->
                                    [ Html.span
                                        [ Internal.cls [ "klar-meter__marker", toneClass current ]
                                        , Internal.styleVars [ ( "left", pct (position value) ) ]
                                        ]
                                        []
                                    ]

                                Nothing ->
                                    []
                           )
                    )
                , Html.div [ Internal.cls [ "klar-meter__scale", "klar-tabular" ], Attr.attribute "aria-hidden" "true" ]
                    [ Html.span [] [ Html.text (formatLabel config low) ]
                    , Html.span [] [ Html.text (formatLabel config high) ]
                    ]
                ]
        )


{-| The value as shown and as spoken: the spoken text adds the label of the zone the
value is in ("84 %, Warning"), so the zone is never only a color.
-}
spoken : Config msg -> Texts -> Maybe Float -> ( String, String )
spoken config t measured =
    let
        ( shown, words ) =
            missingOr t measured (\v -> Maybe.withDefault (formatValue config v) config.centerLabel)
    in
    case measured |> Maybe.andThen (zoneFor config) of
        Just zone ->
            if zone.label == "" then
                ( shown, words )

            else
                ( shown, words ++ ", " ++ zone.label )

        Nothing ->
            ( shown, words )
