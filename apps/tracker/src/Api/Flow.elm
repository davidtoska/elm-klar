module Api.Flow exposing
    ( Aging
    , AgingIssue
    , Cycle
    , CyclePoint
    , CycleWeek
    , Day
    , Flow
    , Trashed
    , agingDecoder
    , cycleDecoder
    , flowDecoder
    , trashPageDecoder
    )

{-| The flow report (day counts, cycle times, aging work) and the trash, as the server answers them.
-}

import Api exposing (Page, andMap, momentDecoder)
import Json.Decode as D exposing (Decoder)
import Time


type alias Day =
    { date : String, todo : Int, doing : Int, done : Int, created : Int, closed : Int }


type alias Flow =
    { days : List Day }


type alias CyclePoint =
    { key : String, title : String, closed : String, days : Float }


type alias CycleWeek =
    { start : String, count : Int, median : Float, p85 : Float }


{-| `points` are at most 400 of the `count` issues closed in the last 60 days; the median and the
85th percentile are over all of them.
-}
type alias Cycle =
    { points : List CyclePoint, count : Int, truncated : Bool, median : Float, p85 : Float, weeks : List CycleWeek }


type alias AgingIssue =
    { key : String, title : String, statusName : String, assignee : String, days : Float, statusDays : Float, over : Bool }


type alias Aging =
    { items : List AgingIssue, total : Int, over : Int, p85 : Float }


type alias Trashed =
    { id : Int, key : String, projectKey : String, kind : String, title : String, statusName : String, deletedAt : Time.Posix, deletedBy : String, archived : Bool }


flowDecoder : Decoder Flow
flowDecoder =
    D.map Flow
        (D.field "days"
            (D.list
                (D.map6 Day
                    (D.field "date" D.string)
                    (D.field "todo" D.int)
                    (D.field "doing" D.int)
                    (D.field "done" D.int)
                    (D.field "created" D.int)
                    (D.field "closed" D.int)
                )
            )
        )


cycleDecoder : Decoder Cycle
cycleDecoder =
    D.map6 Cycle
        (D.field "points"
            (D.list (D.map4 CyclePoint (D.field "key" D.string) (D.field "title" D.string) (D.field "closed" D.string) (D.field "days" D.float)))
        )
        (D.field "count" D.int)
        (D.field "truncated" D.bool)
        (D.field "median" D.float)
        (D.field "p85" D.float)
        (D.field "weeks"
            (D.list (D.map4 CycleWeek (D.field "start" D.string) (D.field "count" D.int) (D.field "median" D.float) (D.field "p85" D.float)))
        )


agingDecoder : Decoder Aging
agingDecoder =
    D.map4 Aging
        (D.field "items"
            (D.list
                (D.map7 AgingIssue
                    (D.field "key" D.string)
                    (D.field "title" D.string)
                    (D.field "statusName" D.string)
                    (D.field "assignee" D.string)
                    (D.field "days" D.float)
                    (D.field "statusDays" D.float)
                    (D.field "over" D.bool)
                )
            )
        )
        (D.field "total" D.int)
        (D.field "over" D.int)
        (D.field "p85" D.float)


trashPageDecoder : Decoder (Page Trashed)
trashPageDecoder =
    Api.pageDecoder
        (D.succeed Trashed
            |> andMap (D.field "id" D.int)
            |> andMap (D.field "key" D.string)
            |> andMap (D.field "projectKey" D.string)
            |> andMap (D.field "type" D.string)
            |> andMap (D.field "title" D.string)
            |> andMap (D.field "statusName" D.string)
            |> andMap (D.field "deletedAt" momentDecoder)
            |> andMap (D.field "deletedBy" D.string)
            |> andMap (D.field "archived" D.bool)
        )
