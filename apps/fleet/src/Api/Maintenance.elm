module Api.Maintenance exposing (Plan, Tiles, planDecoder, tilesDecoder)

{-| What the maintenance screen (plan screen 23) asks the server for: the tiles and the plans
that are due, each with the vehicle, what comes first and how far.
-}

import Json.Decode as D exposing (Decoder)


type alias Plan =
    { id : Int
    , vehicleId : Int
    , plate : String
    , title : String
    , kind : String
    , basis : String
    , everyDays : Maybe Int
    , everyKm : Maybe Int
    , leadDays : Int
    , nextDueOn : Maybe String
    , nextDueKm : Maybe Int
    , dueInDays : Maybe Int
    , kmLeft : Maybe Int
    , reason : String
    , overdue : Bool
    , datesLeft : Int
    }


type alias Tiles =
    { overdue : Int
    , dueSoon : Int
    , inWorkshop : Int
    , inProgress : Int
    }


required : String -> Decoder a -> Decoder (a -> b) -> Decoder b
required name decoder =
    D.map2 (|>) (D.field name decoder)


planDecoder : Decoder Plan
planDecoder =
    D.succeed Plan
        |> required "id" D.int
        |> required "vehicleId" D.int
        |> required "plate" D.string
        |> required "title" D.string
        |> required "kind" D.string
        |> required "basis" D.string
        |> required "everyDays" (D.nullable D.int)
        |> required "everyKm" (D.nullable D.int)
        |> required "leadDays" D.int
        |> required "nextDueOn" (D.nullable D.string)
        |> required "nextDueKm" (D.nullable D.int)
        |> required "dueInDays" (D.nullable D.int)
        |> required "kmLeft" (D.nullable D.int)
        |> required "reason" D.string
        |> required "overdue" D.bool
        |> required "datesLeft" D.int


tilesDecoder : Decoder Tiles
tilesDecoder =
    D.map4 Tiles
        (D.field "overdue" D.int)
        (D.field "dueSoon" D.int)
        (D.field "inWorkshop" D.int)
        (D.field "inProgress" D.int)
