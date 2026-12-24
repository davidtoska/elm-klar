module Api.Equality exposing (Group, Report, Side, decoder, exportPath, path)

{-| The equality statement (`GET /api/reports/equality?year=`). A withheld group has no
figures: `women` and `men` are `Nothing`, and so are the percentages.
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)


type alias Side =
    { count : Int, averageMinor : Int, medianMinor : Int, partTime : Float, temporary : Float, parentalWeeks : Maybe Float }


type alias Group =
    { group : String, withheld : Bool, women : Maybe Side, men : Maybe Side, averagePercent : Maybe Float, medianPercent : Maybe Float }


type alias Report =
    { year : Int, years : List Int, asOf : String, company : String, minimum : Int, groups : List Group }


path : Maybe Int -> String
path year =
    "/api/reports/equality" ++ query year


exportPath : Int -> String
exportPath year =
    "/api/reports/equality/export.csv" ++ query (Just year)


query : Maybe Int -> String
query year =
    year |> Maybe.map (\y -> "?year=" ++ String.fromInt y) |> Maybe.withDefault ""


decoder : Decoder Report
decoder =
    D.map6 Report
        (D.field "year" D.int)
        (D.field "years" (D.list D.int))
        (D.field "asOf" D.string)
        (D.field "company" D.string)
        (D.field "minimum" D.int)
        (D.field "groups" (D.list group))


group : Decoder Group
group =
    D.map6 Group
        (D.field "group" D.string)
        (D.field "withheld" D.bool)
        (D.field "women" (D.nullable side))
        (D.field "men" (D.nullable side))
        (D.field "averagePercent" (D.nullable D.float))
        (D.field "medianPercent" (D.nullable D.float))


side : Decoder Side
side =
    D.succeed Side
        |> andMap (D.field "count" D.int)
        |> andMap (D.field "averageMinor" D.int)
        |> andMap (D.field "medianMinor" D.int)
        |> andMap (D.field "partTime" D.float)
        |> andMap (D.field "temporary" D.float)
        |> andMap (D.field "parentalWeeks" (D.nullable D.float))
