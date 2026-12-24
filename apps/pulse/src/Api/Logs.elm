module Api.Logs exposing
    ( Bucket
    , Context
    , Facet
    , Histogram
    , Line
    , Lines
    , Pattern
    , Window
    , contextDecoder
    , contextPath
    , exportPath
    , facetsDecoder
    , facetsPath
    , fieldsOf
    , histogramDecoder
    , histogramPath
    , lineDecoder
    , linesDecoder
    , linesPath
    , patternsDecoder
    , patternsPath
    , roundWindow
    , tailDecoder
    , tailPath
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
    , trace : Maybe Int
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
    D.map8 (\id ts level message ( serviceKey, serviceName ) host status trace -> Line id ts level message serviceKey serviceName host status trace)
        (D.field "id" D.int)
        (D.field "ts" D.int)
        (D.field "level" D.string)
        (D.field "message" D.string)
        (D.field "service" (D.map2 Tuple.pair (D.field "key" D.string) (D.field "name" D.string)))
        (D.at [ "host", "name" ] D.string)
        (D.oneOf [ D.at [ "http", "status" ] (D.map Just D.int), D.succeed Nothing ])
        (D.oneOf [ D.at [ "trace", "id" ] (D.map Just D.int), D.succeed Nothing ])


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


linesPath : Window -> ServerList.Request -> String
linesPath window request =
    "/logs"
        ++ Url.Builder.toQuery
            (Url.Builder.int "offset" request.offset
                :: Url.Builder.int "limit" request.limit
                :: filterParams window request.query.search request.rule
            )


histogramPath : Window -> String -> Rule.Rule -> String
histogramPath window search rule =
    "/logs/histogram" ++ Url.Builder.toQuery (filterParams window search rule)


exportPath : Window -> ServerList.Request -> String
exportPath window request =
    "/logs/export.csv" ++ Url.Builder.toQuery (filterParams window request.query.search request.rule)


{-| Lines the same template wrote: its number (what the rule field `pattern` takes) and its text with `*` for numbers.
-}
type alias Pattern =
    { pattern : String, text : String, level : String, count : Int, services : Int, first : Int, last : Int, sample : String }


patternsDecoder : D.Decoder (List Pattern)
patternsDecoder =
    D.field "items"
        (D.list
            (D.map8 Pattern
                (D.field "pattern" D.string)
                (D.field "text" D.string)
                (D.field "level" D.string)
                (D.field "count" D.int)
                (D.field "services" D.int)
                (D.field "first" D.int)
                (D.field "last" D.int)
                (D.at [ "sample", "message" ] D.string)
            )
        )


patternsPath : Window -> String -> Rule.Rule -> String
patternsPath window search rule =
    "/logs/patterns" ++ Url.Builder.toQuery (filterParams window search rule)


{-| Lines newer than `after`, oldest first; without it the last few. `last` is the next `after`.
-}
tailPath : Maybe Int -> String -> Rule.Rule -> String
tailPath after search rule =
    "/logs/tail"
        ++ Url.Builder.toQuery
            (List.filterMap identity
                [ Maybe.map (Url.Builder.int "after") after
                , if String.isEmpty search then
                    Nothing

                  else
                    Just (Url.Builder.string "q" search)
                , if Rule.isEmpty rule then
                    Nothing

                  else
                    Just (Url.Builder.string "rule" (E.encode 0 (Rule.encode rule)))
                ]
            )


tailDecoder : D.Decoder { lines : List Line, last : Int }
tailDecoder =
    D.map2 (\lines last -> { lines = lines, last = last }) (D.field "items" (D.list lineDecoder)) (D.field "last" D.int)


{-| The commonest values of one field among the lines of the list; `more` says how many are left out.
-}
type alias Facet =
    { field : String, values : List { value : String, label : String, count : Int }, more : Int, capped : Bool }


facetsDecoder : D.Decoder (List Facet)
facetsDecoder =
    D.field "facets"
        (D.list
            (D.map4 Facet
                (D.field "field" D.string)
                (D.field "values"
                    (D.list
                        (D.map3 (\value label count -> { value = value, label = label, count = count })
                            (D.field "value" D.string)
                            (D.field "label" D.string)
                            (D.field "count" D.int)
                        )
                    )
                )
                (D.field "more" D.int)
                (D.field "capped" D.bool)
            )
        )


facetsPath : Window -> String -> Rule.Rule -> String
facetsPath window search rule =
    "/logs/facets" ++ Url.Builder.toQuery (filterParams window search rule)


{-| The fields of one event as text, in reading order; one the event does not have is left out. The names are those
of the filter where it has the field.
-}
fieldsOf : (Int -> String) -> D.Value -> List ( String, String )
fieldsOf clock event =
    let
        int =
            D.map String.fromInt D.int

        read ( name, decoder ) =
            D.decodeValue decoder event |> Result.toMaybe |> Maybe.map (Tuple.pair name)
    in
    List.filterMap read
        [ ( "time", D.field "ts" (D.map clock D.int) )
        , ( "level", D.field "level" D.string )
        , ( "service", D.at [ "service", "key" ] D.string )
        , ( "host", D.at [ "host", "name" ] D.string )
        , ( "region", D.at [ "host", "region" ] D.string )
        , ( "zone", D.at [ "host", "zone" ] D.string )
        , ( "status", D.at [ "http", "status" ] int )
        , ( "duration", D.at [ "http", "durationMs" ] (D.map (\n -> String.fromInt n ++ " ms") D.int) )
        , ( "trace", D.at [ "trace", "id" ] int )
        , ( "deploy", D.at [ "deploy", "versionTag" ] D.string )
        , ( "message", D.field "message" D.string )
        ]


contextPath : Int -> String
contextPath id =
    "/logs/" ++ String.fromInt id ++ "/context"
