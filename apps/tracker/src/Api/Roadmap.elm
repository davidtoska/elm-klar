module Api.Roadmap exposing
    ( Epic
    , Roadmap
    , Schedule
    , Span
    , calendar
    , get
    , openChildren
    , schedule
    )

{-| The roadmap of a project and the spans of its schedule, as the server computed them.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Klar.Remote as Remote


type alias Epic =
    { id : Int
    , key : String
    , title : String
    , statusName : String
    , category : String
    , assignee : String
    , startDate : String
    , dueDate : String
    , version : Int
    , children : Int
    , doneChildren : Int
    , points : Int
    , donePoints : Int
    , notEstimated : Int
    , projected : String
    , slip : Maybe Int
    , risk : String
    }


type alias Roadmap =
    { items : List Epic, truncated : Bool }


type alias Span =
    { kind : String
    , id : Int
    , key : String
    , project : String
    , title : String
    , startDate : String
    , endDate : String
    , state : String
    }


type alias Schedule =
    { items : List Span, truncated : Bool }


openChildren : Epic -> Int
openChildren e =
    e.children - e.doneChildren


get : String -> (Result Remote.Problem Roadmap -> msg) -> Cmd msg
get project =
    Api.get ("projects/" ++ project ++ "/roadmap") (D.map2 Roadmap (D.field "items" (D.list epicDecoder)) (D.field "truncated" D.bool))


{-| The spans that touch a period.
-}
schedule : String -> { from : Date, to : Date } -> (Result Remote.Problem Schedule -> msg) -> Cmd msg
schedule project { from, to } =
    Api.get ("projects/" ++ project ++ "/schedule?from=" ++ Date.toIso from ++ "&to=" ++ Date.toIso to) scheduleDecoder


{-| What has a date in a period, over the projects with these keys, or over all of them for none.
-}
calendar : List String -> { from : Date, to : Date } -> (Result Remote.Problem Schedule -> msg) -> Cmd msg
calendar projects { from, to } =
    Api.get ("calendar?from=" ++ Date.toIso from ++ "&to=" ++ Date.toIso to ++ "&projects=" ++ String.join "," projects) scheduleDecoder


scheduleDecoder : Decoder Schedule
scheduleDecoder =
    D.map2 Schedule (D.field "items" (D.list spanDecoder)) (D.field "truncated" D.bool)


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


epicDecoder : Decoder Epic
epicDecoder =
    D.succeed Epic
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "statusName" D.string)
        |> andMap (D.field "category" D.string)
        |> andMap (D.field "assignee" D.string)
        |> andMap (D.field "startDate" D.string)
        |> andMap (D.field "dueDate" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "childCount" D.int)
        |> andMap (D.field "doneChildren" D.int)
        |> andMap (D.field "points" D.int)
        |> andMap (D.field "donePoints" D.int)
        |> andMap (D.field "notEstimated" D.int)
        |> andMap (D.field "projected" D.string)
        |> andMap (D.field "slip" (D.nullable D.int))
        |> andMap (D.field "risk" D.string)


spanDecoder : Decoder Span
spanDecoder =
    D.map8 Span
        (D.field "kind" D.string)
        (D.field "id" D.int)
        (D.field "key" D.string)
        (D.field "project" D.string)
        (D.field "title" D.string)
        (D.field "startDate" D.string)
        (D.field "endDate" D.string)
        (D.field "state" D.string)
