module Api.Dashboard exposing
    ( AgentRow
    , BadRating
    , Compliance
    , CountTile
    , Counts
    , Csat
    , DueItem
    , FlowDay
    , Mrr
    , QueueAge
    , QueueBars
    , SlaSegment
    , agentLoad
    , backlogAge
    , badRatings
    , byQueue
    , compliance
    , counts
    , csat
    , dueNext
    , flow
    , mrr
    , slaStates
    )

{-| The eleven tiles of `GET /api/dashboard/{tile}`. Every item that opens a list carries
`query`: the list parameters that open exactly the tickets it counts.
-}

import Json.Decode as D exposing (Decoder)
import Time


type alias CountTile =
    { count : Int, query : String }


type alias Counts =
    { needsReply : CountTile
    , atRisk : CountTile
    , breached : CountTile
    , unassigned : CountTile
    , solvedToday : CountTile
    }


type alias Compliance =
    { percent : Float, answered : Int, target : Int }


type alias Csat =
    { goodPercent : Float, ratings : Int, requests : Int, responseRate : Float, query : String }


type alias FlowDay =
    { day : String, created : Int, solved : Int, backlog : Int }


type alias QueueBars =
    { id : Int, name : String, low : Int, normal : Int, high : Int, urgent : Int, query : String }


type alias SlaSegment =
    { state : String, count : Int, query : String }


type alias QueueAge =
    { id : Int, name : String, buckets : List Int, query : String }


type alias DueItem =
    { id : Int, subject : String, queue : String, dueAt : Time.Posix, breached : Bool }


type alias BadRating =
    { id : Int, subject : String, customer : String, score : Int, comment : String }


type alias AgentRow =
    { id : Int, name : String, open : Int, capacity : Int, availability : String, query : String }


type alias Mrr =
    { mrrMinor : Int, currency : String, organisations : Int, query : String }


countTile : Decoder CountTile
countTile =
    D.map2 CountTile (D.field "count" D.int) (D.field "query" D.string)


counts : Decoder Counts
counts =
    D.map5 Counts
        (D.field "needsReply" countTile)
        (D.field "atRisk" countTile)
        (D.field "breached" countTile)
        (D.field "unassigned" countTile)
        (D.field "solvedToday" countTile)


compliance : Decoder Compliance
compliance =
    D.map3 Compliance (D.field "percent" D.float) (D.field "answered" D.int) (D.field "target" D.int)


csat : Decoder Csat
csat =
    D.map5 Csat (D.field "goodPercent" D.float) (D.field "ratings" D.int) (D.field "requests" D.int) (D.field "responseRate" D.float) (D.field "query" D.string)


flow : Decoder (List FlowDay)
flow =
    D.field "days" (D.list (D.map4 FlowDay (D.field "day" D.string) (D.field "created" D.int) (D.field "solved" D.int) (D.field "backlog" D.int)))


byQueue : Decoder (List QueueBars)
byQueue =
    D.field "queues"
        (D.list
            (D.map7 QueueBars
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "low" D.int)
                (D.field "normal" D.int)
                (D.field "high" D.int)
                (D.field "urgent" D.int)
                (D.field "query" D.string)
            )
        )


slaStates : Decoder (List SlaSegment)
slaStates =
    D.field "segments" (D.list (D.map3 SlaSegment (D.field "state" D.string) (D.field "count" D.int) (D.field "query" D.string)))


backlogAge : Decoder (List QueueAge)
backlogAge =
    D.field "queues"
        (D.list (D.map4 QueueAge (D.field "id" D.int) (D.field "name" D.string) (D.field "buckets" (D.list D.int)) (D.field "query" D.string)))


dueNext : Decoder (List DueItem)
dueNext =
    D.field "items"
        (D.list
            (D.map5 DueItem
                (D.field "id" D.int)
                (D.field "subject" D.string)
                (D.field "queue" D.string)
                (D.field "dueAt" (D.map Time.millisToPosix D.int))
                (D.field "breached" D.bool)
            )
        )


badRatings : Decoder ( List BadRating, String )
badRatings =
    D.map2 Tuple.pair
        (D.field "items" (D.list (D.map5 BadRating (D.field "id" D.int) (D.field "subject" D.string) (D.field "customer" D.string) (D.field "score" D.int) (D.field "comment" D.string))))
        (D.field "query" D.string)


agentLoad : Decoder (List AgentRow)
agentLoad =
    D.field "items"
        (D.list
            (D.map6 AgentRow
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "open" D.int)
                (D.field "capacity" D.int)
                (D.field "availability" D.string)
                (D.field "query" D.string)
            )
        )


mrr : Decoder Mrr
mrr =
    D.map4 Mrr (D.field "mrrMinor" D.int) (D.field "currency" D.string) (D.field "organisations" D.int) (D.field "query" D.string)
