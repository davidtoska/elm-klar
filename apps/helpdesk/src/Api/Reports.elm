module Api.Reports exposing
    ( Breach
    , Channel
    , Clock
    , Gap
    , Reason
    , Sla
    , SlaRow
    , Volume
    , VolumeBucket
    , sla
    , volume
    )

{-| `GET /api/reports/sla` and `/api/reports/volume`. Every row that opens a list carries
`query`: the list parameters (period, queue, state) that open exactly the tickets it counts.
-}

import Json.Decode as D exposing (Decoder)


type alias SlaRow =
    { id : Int
    , key : String
    , name : String
    , met : Int
    , missed : Int
    , breached : Int
    , total : Int
    , percent : Float
    , query : String
    }


type alias Clock =
    { hit : Int, miss : Int, percent : Float }


type alias Breach =
    { id : Int, subject : String, queue : String, priority : String, kind : String }


type alias Sla =
    { target : Int
    , total : SlaRow
    , byQueue : List SlaRow
    , byPriority : List SlaRow
    , firstResponse : Clock
    , resolution : Clock
    , breaches : List Breach
    , breachQuery : String
    }


type alias VolumeBucket =
    { key : String, created : Int, solved : Int, backlog : Int }


type alias Channel =
    { id : Int, channel : String, count : Int, query : String }


type alias Reason =
    { id : Int, name : String, nameNb : String, count : Int, previous : Int, change : Int, query : String }


{-| A contact reason with tickets in the period and no article linked in any of them;
`articles` counts its published articles.
-}
type alias Gap =
    { id : Int, name : String, nameNb : String, count : Int, articles : Int, query : String }


gap : Decoder Gap
gap =
    D.map6 Gap (D.field "id" D.int) (D.field "name" D.string) (D.field "nameNb" D.string) (D.field "count" D.int) (D.field "articles" D.int) (D.field "query" D.string)


type alias Volume =
    { granularity : String
    , buckets : List VolumeBucket
    , created : Int
    , solved : Int
    , backlog : Int
    , channels : List Channel
    , heat : List (List Int)
    , reasons : List Reason
    , gaps : List Gap
    , query : String
    }


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


slaRow : Int -> Decoder SlaRow
slaRow position =
    D.succeed (SlaRow position)
        |> field "key" D.string
        |> field "name" D.string
        |> field "met" D.int
        |> field "missed" D.int
        |> field "breached" D.int
        |> field "total" D.int
        |> field "percent" D.float
        |> field "query" D.string


slaRows : Decoder (List SlaRow)
slaRows =
    D.list D.value
        |> D.andThen
            (\items ->
                items
                    |> List.indexedMap (\i item -> D.decodeValue (slaRow i) item)
                    |> List.foldr (Result.map2 (::)) (Ok [])
                    |> (\result ->
                            case result of
                                Ok rows ->
                                    D.succeed rows

                                Err error ->
                                    D.fail (D.errorToString error)
                       )
            )


clock : Decoder Clock
clock =
    D.map3 Clock (D.field "hit" D.int) (D.field "miss" D.int) (D.field "percent" D.float)


breach : Decoder Breach
breach =
    D.map5 Breach (D.field "id" D.int) (D.field "subject" D.string) (D.field "queue" D.string) (D.field "priority" D.string) (D.field "kind" D.string)


sla : Decoder Sla
sla =
    D.succeed Sla
        |> field "target" D.int
        |> field "total" (slaRow 0)
        |> field "byQueue" slaRows
        |> field "byPriority" slaRows
        |> field "firstResponse" clock
        |> field "resolution" clock
        |> field "breaches" (D.list breach)
        |> field "breachQuery" D.string


bucket : Decoder VolumeBucket
bucket =
    D.map4 VolumeBucket (D.field "key" D.string) (D.field "created" D.int) (D.field "solved" D.int) (D.field "backlog" D.int)


channel : Decoder (Int -> Channel)
channel =
    D.map3 (\name count query id -> Channel id name count query) (D.field "channel" D.string) (D.field "count" D.int) (D.field "query" D.string)


reason : Decoder Reason
reason =
    D.succeed Reason
        |> field "id" D.int
        |> field "name" D.string
        |> field "nameNb" D.string
        |> field "count" D.int
        |> field "previous" D.int
        |> field "change" D.int
        |> field "query" D.string


volume : Decoder Volume
volume =
    D.succeed Volume
        |> field "granularity" D.string
        |> field "buckets" (D.list bucket)
        |> field "created" D.int
        |> field "solved" D.int
        |> field "backlog" D.int
        |> field "channels" (D.list channel |> D.map (List.indexedMap (\i make -> make i)))
        |> field "heat" (D.list (D.list D.int))
        |> field "reasons" (D.list reason)
        |> field "gaps" (D.list gap)
        |> field "query" D.string
