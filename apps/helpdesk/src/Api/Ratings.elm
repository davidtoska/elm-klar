module Api.Ratings exposing (Agent, Bucket, Comment, Report, Score, agents, report, score)

{-| `GET /api/reports/csat` and `GET /api/reports/agents`. A `Score` is the one definition of
customer satisfaction the server has: the share of ratings that are 4 or 5, with how many
customers were asked and answered.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Time


type alias Score =
    { good : Float, ratings : Int, requests : Int, responseRate : Float }


score : Decoder Score
score =
    D.map4 Score
        (D.field "goodPercent" D.float)
        (D.field "ratings" D.int)
        (D.field "requests" D.int)
        (D.field "responseRate" D.float)


type alias Bucket =
    { key : String, ratings : Int, good : Float }


type alias Comment =
    { id : Int, subject : String, customer : String, score : Int, comment : String, at : Time.Posix }


type alias Report =
    { score : Score
    , granularity : String
    , scores : List Int
    , buckets : List Bucket
    , comments : List Comment
    , bad : Int
    , badQuery : String
    }


report : Decoder Report
report =
    D.map7 Report
        score
        (D.field "granularity" D.string)
        (D.field "scores" (D.list D.int))
        (D.field "buckets" (D.list (D.map3 Bucket (D.field "key" D.string) (D.field "ratings" D.int) (D.field "goodPercent" D.float))))
        (D.field "comments"
            (D.list
                (D.map6 Comment
                    (D.field "id" D.int)
                    (D.field "subject" D.string)
                    (D.field "customer" D.string)
                    (D.field "score" D.int)
                    (D.field "comment" D.string)
                    (D.field "at" Api.moment)
                )
            )
        )
        (D.field "bad" D.int)
        (D.field "badQuery" D.string)


type alias Agent =
    { id : Int
    , name : String
    , tickets : Int
    , solved : Int
    , firstResponse : Maybe Int
    , oneTouch : Float
    , reopened : Float
    , csat : Score
    , proposals : Int
    , accepted : Int
    , query : String
    }


agents : Decoder (List Agent)
agents =
    D.field "items"
        (D.list
            (D.succeed Agent
                |> field "id" D.int
                |> field "name" D.string
                |> field "tickets" D.int
                |> field "solved" D.int
                |> field "medianFirstResponseMinutes" (D.nullable D.int)
                |> field "oneTouchPercent" D.float
                |> field "reopenPercent" D.float
                |> field "csat" score
                |> field "proposals" D.int
                |> field "proposalsAccepted" D.int
                |> field "query" D.string
            )
        )


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)
