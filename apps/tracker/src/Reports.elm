module Reports exposing
    ( AuditRow
    , Board
    , BoardColumn
    , BurnDay
    , Burndown
    , Count
    , Dashboard
    , FeedRow
    , Totals
    , Week
    , Workload
    , auditPageDecoder
    , boardDecoder
    , burndownDecoder
    , dashboardDecoder
    , feedPageDecoder
    )

{-| Decoders of the read-only report endpoints: board, dashboard and sprint burn-down.
-}

import Api exposing (Issue, Page, Sprint, andMap)
import Json.Decode as D exposing (Decoder)
import Time


type alias BoardColumn =
    { key : String, name : String, category : String, total : Int, points : Int, items : List Issue }


type alias Board =
    { projectId : Int, columns : List BoardColumn }


type alias Count =
    { key : String, name : String, count : Int, points : Int }


type alias Week =
    { start : String, created : Int, closed : Int }


type alias Workload =
    { userId : Int, name : String, open : Int, points : Int }


type alias Totals =
    { issues : Int, open : Int, unassigned : Int, overdue : Int, openPoints : Int }


type alias Dashboard =
    { asOf : String
    , totals : Totals
    , byStatus : List Count
    , byType : List Count
    , byPriority : List Count
    , weekly : List Week
    , workload : List Workload
    , activeSprints : List Sprint
    }


type alias BurnDay =
    { date : String, ideal : Int, remaining : Maybe Int }


type alias Burndown =
    { sprintId : Int, total : Int, days : List BurnDay }


boardDecoder : Decoder Board
boardDecoder =
    D.map2 Board
        (D.field "projectId" D.int)
        (D.field "columns"
            (D.list
                (D.map6 BoardColumn
                    (D.field "key" D.string)
                    (D.field "name" D.string)
                    (D.field "category" D.string)
                    (D.field "total" D.int)
                    (D.field "points" D.int)
                    (D.field "items" (D.list Api.issueDecoder))
                )
            )
        )


countDecoder : Decoder Count
countDecoder =
    D.map4 Count (D.field "key" D.string) (D.field "name" D.string) (D.field "count" D.int) (D.field "points" D.int)


dashboardDecoder : Decoder Dashboard
dashboardDecoder =
    D.succeed Dashboard
        |> andMap (D.field "asOf" D.string)
        |> andMap
            (D.field "totals"
                (D.map5 Totals
                    (D.field "issues" D.int)
                    (D.field "open" D.int)
                    (D.field "unassigned" D.int)
                    (D.field "overdue" D.int)
                    (D.field "openPoints" D.int)
                )
            )
        |> andMap (D.field "byStatus" (D.list countDecoder))
        |> andMap (D.field "byType" (D.list countDecoder))
        |> andMap (D.field "byPriority" (D.list countDecoder))
        |> andMap (D.field "weekly" (D.list (D.map3 Week (D.field "start" D.string) (D.field "created" D.int) (D.field "closed" D.int))))
        |> andMap (D.field "workload" (D.list (D.map4 Workload (D.field "userId" D.int) (D.field "name" D.string) (D.field "open" D.int) (D.field "points" D.int))))
        |> andMap (D.field "activeSprints" (D.list Api.sprintDecoder))


burndownDecoder : Decoder Burndown
burndownDecoder =
    D.map3 Burndown
        (D.field "sprintId" D.int)
        (D.field "total" D.int)
        (D.field "days"
            (D.list
                (D.map3 BurnDay
                    (D.field "date" D.string)
                    (D.field "ideal" D.int)
                    (D.field "remaining" (D.nullable D.int))
                )
            )
        )


type alias AuditRow =
    { id : Int, at : Time.Posix, userName : String, method : String, path : String, action : String, entity : String, entityId : Int, summary : String, key : String }


auditPageDecoder : Decoder (Page AuditRow)
auditPageDecoder =
    Api.pageDecoder
        (D.succeed AuditRow
            |> andMap (D.field "id" D.int)
            |> andMap (D.field "at" Api.momentDecoder)
            |> andMap (D.field "userName" D.string)
            |> andMap (D.field "method" D.string)
            |> andMap (D.field "path" D.string)
            |> andMap (D.field "action" D.string)
            |> andMap (D.field "entity" D.string)
            |> andMap (D.field "entityId" D.int)
            |> andMap (D.field "summary" D.string)
            |> andMap (D.field "idempotencyKey" D.string)
        )


type alias FeedRow =
    { id : Int, issueKey : String, issueTitle : String, actorName : String, kind : String, field : String, oldValue : String, newValue : String, at : Time.Posix }


feedPageDecoder : Decoder (Page FeedRow)
feedPageDecoder =
    Api.pageDecoder
        (D.succeed FeedRow
            |> andMap (D.field "id" D.int)
            |> andMap (D.field "issueKey" D.string)
            |> andMap (D.field "issueTitle" D.string)
            |> andMap (D.field "actorName" D.string)
            |> andMap (D.field "kind" D.string)
            |> andMap (D.field "field" D.string)
            |> andMap (D.field "oldValue" D.string)
            |> andMap (D.field "newValue" D.string)
            |> andMap (D.field "at" Api.momentDecoder)
        )
