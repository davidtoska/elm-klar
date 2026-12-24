module Explore exposing (Query, aggregations, chosen, default, fromParams, groupOf, groups, kinds, known, latest, limit, mean, metrics, params, readParams, toParams)

{-| One metric query with a way to draw it: what `/explore` holds in its address and what a dashboard's panel
stores. Pure: the codes the server knows, the address and what a chart shows of an answer.
-}

import Api.Telemetry as Telemetry
import Json.Decode as D
import Json.Encode as E
import Klar.Rule as Rule exposing (Rule)
import Url


type alias Query =
    { kind : String, metric : String, agg : String, groupBy : String, scope : Rule }


default : Query
default =
    { kind = "line", metric = "latency_p95", agg = "avg", groupBy = "service", scope = Rule.emptyGroup }


kinds : List String
kinds =
    [ "line", "area", "bar", "stat", "gauge", "heatmap", "top" ]


metrics : List String
metrics =
    [ "requests", "errors", "error_rate", "latency_p50", "latency_p95", "cpu", "memory", "saturation" ]


aggregations : List String
aggregations =
    [ "avg", "sum", "max", "min" ]


groups : List String
groups =
    [ "service", "team", "tier", "kind", "none" ]


{-| A stat and a gauge are one number, so they ask for all the services as one series.
-}
groupOf : Query -> String
groupOf query =
    if List.member query.kind [ "stat", "gauge" ] then
        "none"

    else
        query.groupBy



-- THE ADDRESS


{-| `a=1&b=2` with percent-encoding undone. A part that cannot be read is left out.
-}
readParams : String -> List ( String, String )
readParams text =
    (if String.startsWith "?" text then
        String.dropLeft 1 text

     else
        text
    )
        |> String.split "&"
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    name :: rest ->
                        Maybe.map (Tuple.pair name) (Url.percentDecode (String.join "=" rest))

                    [] ->
                        Nothing
            )


params : List ( String, String ) -> String
params list =
    list |> List.map (\( name, value ) -> name ++ "=" ++ Url.percentEncode value) |> String.join "&"


toParams : Query -> List ( String, String )
toParams query =
    [ ( "metric", query.metric ), ( "agg", query.agg ), ( "group", query.groupBy ), ( "kind", query.kind ) ]
        ++ (if Rule.isEmpty query.scope then
                []

            else
                [ ( "rule", E.encode 0 (Rule.encode query.scope) ) ]
           )


{-| What the address does not say, or says wrongly, is the default.
-}
fromParams : List ( String, String ) -> Query
fromParams list =
    let
        find name =
            List.filter (Tuple.first >> (==) name) list |> List.head |> Maybe.map Tuple.second
    in
    { kind = known kinds default.kind (find "kind")
    , metric = known metrics default.metric (find "metric")
    , agg = known aggregations default.agg (find "agg")
    , groupBy = known groups default.groupBy (find "group")
    , scope =
        find "rule"
            |> Maybe.andThen (D.decodeString Rule.decoder >> Result.toMaybe)
            |> Maybe.withDefault default.scope
    }


known : List String -> String -> Maybe String -> String
known list fallback value =
    case value of
        Just code ->
            if List.member code list then
                code

            else
                fallback

        Nothing ->
            fallback



-- WHAT A CHART SHOWS


{-| The most series a kind can show and still be read: the chart palette has eight colours.
-}
limit : String -> Int
limit kind =
    case kind of
        "heatmap" ->
            20

        "top" ->
            10

        _ ->
            8


{-| The series with the highest mean, highest first, as many as the kind shows. At or under the limit a line keeps the
server's order, so its colours do not change from one refresh to the next.
-}
chosen : String -> List Telemetry.Series -> List Telemetry.Series
chosen kind series =
    if List.length series <= limit kind && kind /= "top" then
        series

    else
        List.sortBy (\s -> ( -(mean s.values |> Maybe.withDefault 0), s.name )) series |> List.take (limit kind)


mean : List (Maybe Float) -> Maybe Float
mean values =
    case List.filterMap identity values of
        [] ->
            Nothing

        some ->
            Just (List.sum some / toFloat (List.length some))


{-| The last bucket that holds a number.
-}
latest : List (Maybe Float) -> Maybe Float
latest values =
    List.filterMap identity values |> List.reverse |> List.head
