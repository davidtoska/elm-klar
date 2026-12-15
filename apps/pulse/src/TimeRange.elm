module TimeRange exposing
    ( Compare(..)
    , Preset(..)
    , Range
    , Refresh(..)
    , Span
    , SpanProblem(..)
    , bounds
    , compareCode
    , custom
    , default
    , fromQuery
    , narrow
    , pointCount
    , presetCode
    , presetSeconds
    , presets
    , refreshCode
    , refreshMillis
    , spanPoints
    , spanSeconds
    , stepForSpan
    , stepSeconds
    , toParams
    , toQuery
    )

{-| The one time range of a page (plan 5.1): a preset or a custom span, a comparison and a refresh period,
all kept in the address (`range=6h&compare=week&refresh=30s`, or `since=<ms>&until=<ms>` for a custom span).
Pure: the clock comes in as an argument, and it is the server's clock (Main keeps the offset), never the
browser's. A click on a chart narrows the range one step down the preset ladder, centred on the point.
-}

import Time


type Preset
    = M15
    | H1
    | H6
    | H24
    | D7
    | D30
    | D90


type Compare
    = NoCompare
    | PreviousDay
    | PreviousWeek


type Refresh
    = RefreshOff
    | Every10
    | Every30
    | Every60


{-| A custom span in Unix milliseconds. When a range has one, its preset is the default and means nothing.
-}
type alias Span =
    { since : Int, until : Int }


type alias Range =
    { preset : Preset, compare : Compare, refresh : Refresh, span : Maybe Span }


default : Range
default =
    { preset = H1, compare = NoCompare, refresh = Every30, span = Nothing }


type SpanProblem
    = Backwards
    | TooLong


{-| A custom range of the person's own: at least a minute, at most the 90 days the server keeps.
-}
custom : Span -> Range -> Result SpanProblem Range
custom span range =
    if span.until - span.since < 60000 then
        Err Backwards

    else if span.until - span.since > 90 * 86400 * 1000 then
        Err TooLong

    else
        Ok { range | preset = default.preset, span = Just span }


{-| One step down the preset ladder, centred on the point (Unix ms) a click named and never later than `now`;
`Nothing` when the range is already the smallest preset or less.
-}
narrow : Time.Posix -> Int -> Range -> Maybe Range
narrow now centre range =
    case presets |> List.filter (\p -> presetSeconds p < spanSeconds range) |> List.reverse |> List.head of
        Nothing ->
            Nothing

        Just smaller ->
            let
                width =
                    presetSeconds smaller * 1000

                until =
                    min (Time.posixToMillis now) (centre + width // 2)
            in
            Just { range | preset = default.preset, span = Just { since = until - width, until = until } }


presets : List Preset
presets =
    [ M15, H1, H6, H24, D7, D30, D90 ]


presetCode : Preset -> String
presetCode preset =
    case preset of
        M15 ->
            "15m"

        H1 ->
            "1h"

        H6 ->
            "6h"

        H24 ->
            "24h"

        D7 ->
            "7d"

        D30 ->
            "30d"

        D90 ->
            "90d"


presetSeconds : Preset -> Int
presetSeconds preset =
    case preset of
        M15 ->
            15 * 60

        H1 ->
            3600

        H6 ->
            6 * 3600

        H24 ->
            24 * 3600

        D7 ->
            7 * 86400

        D30 ->
            30 * 86400

        D90 ->
            90 * 86400


{-| The bucket the server chooses for a span (the table of plan 5.1).
-}
stepSeconds : Preset -> Int
stepSeconds preset =
    stepForSpan (presetSeconds preset)


{-| The same table for any span in seconds, as the server reads it.
-}
stepForSpan : Int -> Int
stepForSpan seconds =
    if seconds <= 3600 then
        60

    else if seconds <= 6 * 3600 then
        120

    else if seconds <= 24 * 3600 then
        600

    else if seconds <= 7 * 86400 then
        3600

    else
        86400


{-| How many points a chart of the span holds: never more than 200.
-}
pointCount : Preset -> Int
pointCount preset =
    spanPoints (presetSeconds preset)


spanPoints : Int -> Int
spanPoints seconds =
    (seconds + stepForSpan seconds - 1) // stepForSpan seconds


{-| The length of the range in seconds, a preset's or a custom span's.
-}
spanSeconds : Range -> Int
spanSeconds range =
    case range.span of
        Just s ->
            (s.until - s.since) // 1000

        Nothing ->
            presetSeconds range.preset


compareCode : Compare -> String
compareCode compare =
    case compare of
        NoCompare ->
            "off"

        PreviousDay ->
            "day"

        PreviousWeek ->
            "week"


refreshCode : Refresh -> String
refreshCode refresh =
    case refresh of
        RefreshOff ->
            "off"

        Every10 ->
            "10s"

        Every30 ->
            "30s"

        Every60 ->
            "1m"


refreshMillis : Refresh -> Maybe Float
refreshMillis refresh =
    case refresh of
        RefreshOff ->
            Nothing

        Every10 ->
            Just 10000

        Every30 ->
            Just 30000

        Every60 ->
            Just 60000


{-| The span that ends at `now` (the server's clock), in Unix milliseconds.
-}
bounds : Time.Posix -> Range -> Span
bounds now range =
    case range.span of
        Just s ->
            s

        Nothing ->
            let
                until =
                    Time.posixToMillis now
            in
            { since = until - presetSeconds range.preset * 1000, until = until }


{-| Every parameter that differs from the default, as name and value, in a fixed order.
-}
toParams : Range -> List ( String, String )
toParams range =
    List.concat
        [ case range.span of
            Just s ->
                [ ( "since", String.fromInt s.since ), ( "until", String.fromInt s.until ) ]

            Nothing ->
                if range.preset == default.preset then
                    []

                else
                    [ ( "range", presetCode range.preset ) ]
        , if range.compare == default.compare then
            []

          else
            [ ( "compare", compareCode range.compare ) ]
        , if range.refresh == default.refresh then
            []

          else
            [ ( "refresh", refreshCode range.refresh ) ]
        ]


toQuery : Range -> String
toQuery range =
    toParams range |> List.map (\( name, value ) -> name ++ "=" ++ value) |> String.join "&"


withoutQuestion : String -> String
withoutQuestion query =
    if String.startsWith "?" query then
        String.dropLeft 1 query

    else
        query


{-| Reads a query string (with or without the `?`); what it does not say, or says wrongly, is the default.
-}
fromQuery : String -> Range
fromQuery query =
    let
        pairs =
            String.split "&" (withoutQuestion query)
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Just ( name, value )

                            _ ->
                                Nothing
                    )

        find name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second

        span =
            Maybe.map2 Span (find "since" |> Maybe.andThen String.toInt) (find "until" |> Maybe.andThen String.toInt)
                |> Maybe.andThen (\s -> custom s default |> Result.toMaybe |> Maybe.andThen .span)
    in
    { preset =
        if span /= Nothing then
            default.preset

        else
            find "range"
                |> Maybe.andThen (\code -> presets |> List.filter (\p -> presetCode p == code) |> List.head)
                |> Maybe.withDefault default.preset
    , span = span
    , compare =
        case find "compare" of
            Just "day" ->
                PreviousDay

            Just "week" ->
                PreviousWeek

            _ ->
                default.compare
    , refresh =
        case find "refresh" of
            Just "off" ->
                RefreshOff

            Just "10s" ->
                Every10

            Just "30s" ->
                Every30

            Just "1m" ->
                Every60

            _ ->
                default.refresh
    }
