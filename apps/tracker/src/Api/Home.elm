module Api.Home exposing
    ( Burn
    , Mine
    , Segment
    , Standing
    , Tile
    , Velocity
    , VelocityRow
    , Week
    , burnDecoder
    , mineDecoder
    , segmentsDecoder
    , standingsDecoder
    , tileDecoder
    , velocityDecoder
    , velocityPath
    , weeksDecoder
    )

{-| The requests of Home (one per tile) and of the velocity report. The tiles answer with the
conditions of the list they open, so the link and the number come from the same place.
-}

import Api exposing (Issue, Sprint, andMap)
import Json.Decode as D exposing (Decoder)
import Reports exposing (Burndown)
import Route exposing (Condition)
import Url.Builder


{-| A count tile: the number, and the issue list it opens.
-}
type alias Tile =
    { total : Int
    , conditions : List Condition
    , scope : String
    , projects : List String
    }


type alias Mine =
    { tile : Tile
    , items : List Issue
    }


{-| The active sprint of the current project with its burn-down.
-}
type alias Burn =
    { project : String
    , sprint : Sprint
    , days : Burndown
    }


type alias Week =
    { start : String, created : Int, closed : Int }


type alias Segment =
    { category : String, count : Int }


type alias Standing =
    { key : String
    , name : String
    , health : String
    , why : String
    , sprint : Maybe ( Int, String )
    , daysLeft : Int
    , remaining : Int
    , ideal : Float
    }


type alias VelocityRow =
    { id : Int
    , name : String
    , startDate : String
    , endDate : String
    , committed : Int
    , completed : Int
    , rolling : Int
    }


type alias Velocity =
    { projectKey : String
    , projectName : String
    , from : String
    , to : String
    , items : List VelocityRow
    , average : Int
    }


conditionDecoder : Decoder Condition
conditionDecoder =
    D.map3 Condition (D.field "field" D.string) (D.field "operator" D.string) (D.field "values" (D.list D.string))


tileDecoder : Decoder Tile
tileDecoder =
    D.map4 Tile
        (D.field "total" D.int)
        (D.field "conditions" (D.list conditionDecoder))
        (D.field "scope" D.string)
        (D.field "projects" (D.list D.string))


mineDecoder : Decoder Mine
mineDecoder =
    D.map2 Mine tileDecoder (D.field "items" (D.list Api.issueDecoder))


burnDecoder : Decoder (Maybe Burn)
burnDecoder =
    D.field "sprint" (D.nullable Api.sprintDecoder)
        |> D.andThen
            (\found ->
                case found of
                    Nothing ->
                        D.succeed Nothing

                    Just sprint ->
                        D.map2 (\key days -> Just (Burn key sprint days)) (D.field "project" D.string) Reports.burndownDecoder
            )


weeksDecoder : Decoder (List Week)
weeksDecoder =
    D.field "weeks" (D.list (D.map3 Week (D.field "start" D.string) (D.field "created" D.int) (D.field "closed" D.int)))


segmentsDecoder : Decoder (List Segment)
segmentsDecoder =
    D.field "segments" (D.list (D.map2 Segment (D.field "category" D.string) (D.field "count" D.int)))


standingsDecoder : Decoder (List Standing)
standingsDecoder =
    D.field "items"
        (D.list
            (D.succeed Standing
                |> andMap (D.field "key" D.string)
                |> andMap (D.field "name" D.string)
                |> andMap (D.field "health" D.string)
                |> andMap (D.field "healthWhy" D.string)
                |> andMap
                    (D.field "sprintId" (D.nullable D.int)
                        |> D.andThen
                            (\id ->
                                case id of
                                    Just n ->
                                        D.map (\name -> Just ( n, name )) (D.field "sprintName" D.string)

                                    Nothing ->
                                        D.succeed Nothing
                            )
                    )
                |> andMap (D.field "daysLeft" D.int)
                |> andMap (D.field "remaining" D.int)
                |> andMap (D.field "ideal" D.float)
            )
        )


velocityDecoder : Decoder Velocity
velocityDecoder =
    D.succeed Velocity
        |> andMap (D.field "project" D.string)
        |> andMap (D.field "projectName" D.string)
        |> andMap (D.field "from" D.string)
        |> andMap (D.field "to" D.string)
        |> andMap
            (D.field "items"
                (D.list
                    (D.succeed VelocityRow
                        |> andMap (D.field "id" D.int)
                        |> andMap (D.field "name" D.string)
                        |> andMap (D.field "startDate" D.string)
                        |> andMap (D.field "endDate" D.string)
                        |> andMap (D.field "committedPoints" D.int)
                        |> andMap (D.field "completedPoints" D.int)
                        |> andMap (D.field "rolling" D.int)
                    )
                )
            )
        |> andMap (D.field "average" D.int)


{-| The path of the report (or its CSV with `csv`), relative to the API root.
-}
velocityPath : Bool -> String -> String -> String -> String
velocityPath csv project from to =
    "reports/velocity"
        ++ (if csv then
                "/export.csv"

            else
                ""
           )
        ++ Url.Builder.toQuery [ Url.Builder.string "project" project, Url.Builder.string "from" from, Url.Builder.string "to" to ]
