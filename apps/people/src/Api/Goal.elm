module Api.Goal exposing (Goal, Update, decoder, listDecoder, path, statuses)

{-| A person's goals with every update of the progress, newest first
(`GET /api/goals?employee=`, S19b).
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)
import Time


type alias Update =
    { id : Int, progress : Int, status : String, note : String, by : String, at : Time.Posix }


type alias Goal =
    { id : Int
    , employeeName : String
    , title : String
    , description : String
    , status : String
    , progress : Int
    , dueDate : String
    , version : Int
    , updates : List Update
    }


statuses : List String
statuses =
    [ "open", "achieved", "missed", "dropped" ]


path : Int -> String
path employeeId =
    "/api/goals?employee=" ++ String.fromInt employeeId


listDecoder : Decoder (List Goal)
listDecoder =
    D.field "items" (D.list decoder)


decoder : Decoder Goal
decoder =
    D.succeed Goal
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "description" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "progress" D.int)
        |> andMap (D.field "dueDate" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "updates" (D.list updateDecoder))


updateDecoder : Decoder Update
updateDecoder =
    D.map6 Update
        (D.field "id" D.int)
        (D.field "progress" D.int)
        (D.field "status" D.string)
        (D.field "note" D.string)
        (D.field "by" D.string)
        (D.field "at" Api.moment)
