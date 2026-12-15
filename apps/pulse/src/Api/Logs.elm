module Api.Logs exposing
    ( Bucket
    , Context
    , Histogram
    , Line
    , Lines
    , Window
    , contextDecoder
    , contextPath
    , exportPath
    , histogramDecoder
    , histogramPath
    , lineDecoder
    , linesDecoder
    , linesPath
    , roundWindow
    )

{-| The log routes (plan 5.2): the list in blocks (`offset`, `limit`), the histogram, one line and its context.
Every request carries the same range, `q` and `rule`, so the chart, the list and the export agree.
-}

import Json.Decode as D
import Json.Encode as E
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Url.Builder


{-| A range in Unix milliseconds, its edges on five-minute marks (so the server may read its rollup).
-}
type alias Window =
    { since : Int, until : Int }


fiveMinutes : Int
fiveMinutes =
    300000


{-| The span with its start rounded down and its end rounded up to a five-minute mark.
-}
roundWindow : { since : Int, until : Int } -> Window
roundWindow span =
    { since = span.since // fiveMinutes * fiveMinutes
    , until = (span.until + fiveMinutes - 1) // fiveMinutes * fiveMinutes
    }


type alias Line =
    { id : Int
    , ts : Int
    , level : String
    , message : String
    , serviceKey : String
    , serviceName : String
    , host : String
    , status : Maybe Int
    , raw : D.Value
    }


type alias Lines =
    { answer : ServerList.Answer Line
    , capped : Bool
    , scanned : Int
    }


type alias Bucket =
    { at : Int, total : Int, errors : Int }


type alias Histogram =
    { buckets : List Bucket, stepSeconds : Int, total : Int, capped : Bool, source : String }


type alias Context =
    { lines : List Line, anchor : Int, host : String }


lineDecoder : D.Decoder Line
lineDecoder =
    D.map8 (\id ts level message ( serviceKey, serviceName ) host status raw -> Line id ts level message serviceKey serviceName host status raw)
        (D.field "id" D.int)
        (D.field "ts" D.int)
        (D.field "level" D.string)
        (D.field "message" D.string)
        (D.field "service" (D.map2 Tuple.pair (D.field "key" D.string) (D.field "name" D.string)))
        (D.at [ "host", "name" ] D.string)
        (D.oneOf [ D.at [ "http", "status" ] (D.map Just D.int), D.succeed Nothing ])
        D.value


linesDecoder : D.Decoder Lines
linesDecoder =
    D.map3 (\rows total ( capped, scanned ) -> { answer = { rows = rows, total = total }, capped = capped, scanned = scanned })
        (D.field "items" (D.list lineDecoder))
        (D.oneOf [ D.field "total" (D.nullable D.int), D.succeed Nothing ])
        (D.map2 Tuple.pair (D.oneOf [ D.field "capped" D.bool, D.succeed False ]) (D.oneOf [ D.field "scanned" D.int, D.succeed 0 ]))


histogramDecoder : D.Decoder Histogram
histogramDecoder =
    D.map5 Histogram
        (D.field "buckets" (D.list (D.map3 Bucket (D.field "at" D.int) (D.field "total" D.int) (D.field "errors" D.int))))
        (D.field "stepSeconds" D.int)
        (D.field "total" D.int)
        (D.field "capped" D.bool)
        (D.field "source" D.string)


contextDecoder : D.Decoder Context
contextDecoder =
    D.map3 Context
        (D.field "items" (D.list lineDecoder))
        (D.field "anchor" D.int)
        (D.field "host" D.string)


{-| The shared part of a query: the range, the typed query and the chips.
-}
filterParams : Window -> String -> Rule.Rule -> List Url.Builder.QueryParameter
filterParams window search rule =
    List.concat
        [ [ Url.Builder.int "since" window.since, Url.Builder.int "until" window.until ]
        , if String.isEmpty search then
            []

          else
            [ Url.Builder.string "q" search ]
        , if Rule.isEmpty rule then
            []

          else
            [ Url.Builder.string "rule" (E.encode 0 (Rule.encode rule)) ]
        ]


linesPath : ServerList.Request -> String
linesPath request =
    let
        window =
            paramsWindow request.params
    in
    "/logs"
        ++ Url.Builder.toQuery
            (Url.Builder.int "offset" request.offset
                :: Url.Builder.int "limit" request.limit
                :: filterParams window request.query.search request.rule
            )


paramsWindow : List ( String, String ) -> Window
paramsWindow params =
    let
        find name =
            List.filter (\( n, _ ) -> n == name) params |> List.head |> Maybe.andThen (Tuple.second >> String.toInt) |> Maybe.withDefault 0
    in
    { since = find "since", until = find "until" }


histogramPath : Window -> String -> Rule.Rule -> String
histogramPath window search rule =
    "/logs/histogram" ++ Url.Builder.toQuery (filterParams window search rule)


exportPath : ServerList.Request -> String
exportPath request =
    "/logs/export.csv" ++ Url.Builder.toQuery (filterParams (paramsWindow request.params) request.query.search request.rule)


contextPath : Int -> String
contextPath id =
    "/logs/" ++ String.fromInt id ++ "/context"
