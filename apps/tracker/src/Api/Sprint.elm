module Api.Sprint exposing
    ( Capacity
    , Day
    , Item
    , Report
    , reportDecoder
    )

{-| The sprint report (`GET /api/sprints/<id>/report`) and the answer the print page reads
(`GET /api/print/sprint/<id>`): one shape for both.
-}

import Api exposing (Sprint)
import Json.Decode as D exposing (Decoder)


type alias Day =
    { day : String
    , weekend : Bool
    , remaining : Maybe Int
    }


type alias Item =
    { id : Int
    , key : String
    , title : String
    , status : String
    , done : Bool
    , assignee : String
    , group : Int
    , points : Int
    , pointsAtStart : Int
    }


type alias Capacity =
    { user : Int
    , name : String
    , points : Int
    }


type alias Report =
    { sprint : Sprint
    , projectName : String
    , today : String
    , committedPoints : Int
    , committedIssues : Int
    , completedPoints : Int
    , completedIssues : Int
    , addedPoints : Int
    , addedIssues : Int
    , removedPoints : Int
    , removedIssues : Int
    , remainingPoints : Int
    , daysLeft : Int
    , days : List Day
    , items : List Item
    , capacity : List Capacity
    , capacityTotal : Int
    , velocity : Int
    , canManage : Bool
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


reportDecoder : Decoder Report
reportDecoder =
    D.succeed Report
        |> andMap (D.field "sprint" Api.sprintDecoder)
        |> andMap (D.field "projectName" D.string)
        |> andMap (D.field "today" D.string)
        |> andMap (D.field "committedPoints" D.int)
        |> andMap (D.field "committedIssues" D.int)
        |> andMap (D.field "completedPoints" D.int)
        |> andMap (D.field "completedIssues" D.int)
        |> andMap (D.field "addedPoints" D.int)
        |> andMap (D.field "addedIssues" D.int)
        |> andMap (D.field "removedPoints" D.int)
        |> andMap (D.field "removedIssues" D.int)
        |> andMap (D.field "remainingPoints" D.int)
        |> andMap (D.field "daysLeft" D.int)
        |> andMap (D.field "days" (D.list dayDecoder))
        |> andMap (D.field "items" (D.list itemDecoder))
        |> andMap (D.field "capacity" (D.list capacityDecoder))
        |> andMap (D.field "capacityTotal" D.int)
        |> andMap (D.field "velocity" D.int)
        |> andMap (D.field "canManage" D.bool)


dayDecoder : Decoder Day
dayDecoder =
    D.map3 Day
        (D.field "day" D.string)
        (D.field "weekend" D.bool)
        (D.field "remaining" (D.nullable D.int))


itemDecoder : Decoder Item
itemDecoder =
    D.succeed Item
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "key" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "done" D.bool)
        |> andMap (D.field "assignee" D.string)
        |> andMap (D.field "group" D.int)
        |> andMap (D.field "points" D.int)
        |> andMap (D.field "pointsAtStart" D.int)


capacityDecoder : Decoder Capacity
capacityDecoder =
    D.map3 Capacity
        (D.field "user" D.int)
        (D.field "name" D.string)
        (D.field "points" D.int)
