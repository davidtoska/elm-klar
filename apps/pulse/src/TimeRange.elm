module TimeRange exposing
    ( Compare(..)
    , Preset(..)
    , Range
    , Refresh(..)
    , bounds
    , compareCode
    , default
    , fromQuery
    , pointCount
    , presetCode
    , presetSeconds
    , presets
    , refreshCode
    , refreshMillis
    , stepSeconds
    , toParams
    , toQuery
    )

{-| The one time range of a page (plan 5.1): a preset, a comparison and a refresh period, all kept in the
address (`range=6h&compare=week&refresh=30s`). Pure: the clock comes in as an argument, and it is the
server's clock (Main keeps the offset), never the browser's. Custom ranges and narrowing by a click on a
chart are not built yet.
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


type alias Range =
    { preset : Preset, compare : Compare, refresh : Refresh }


default : Range
default =
    { preset = H1, compare = NoCompare, refresh = Every30 }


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
    case preset of
        M15 ->
            60

        H1 ->
            60

        H6 ->
            120

        H24 ->
            600

        D7 ->
            3600

        D30 ->
            86400

        D90 ->
            86400


{-| How many points a chart of the span holds: never more than 200.
-}
pointCount : Preset -> Int
pointCount preset =
    presetSeconds preset // stepSeconds preset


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
bounds : Time.Posix -> Range -> { since : Int, until : Int }
bounds now range =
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
        [ if range.preset == default.preset then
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
    in
    { preset =
        find "range"
            |> Maybe.andThen (\code -> presets |> List.filter (\p -> presetCode p == code) |> List.head)
            |> Maybe.withDefault default.preset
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
