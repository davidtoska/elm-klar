module Api.Reports exposing (Board, Chart, Point, Tile, boardDecoder, chartDecoder, pointDecoder, tileDecoder)

{-| The dashboard (H22): the row of the person's role, one tile and one chart. A chart is named
series and points with one value per series; a point can open the list it counts.
-}

import Json.Decode as D exposing (Decoder)


type alias Board =
    { tiles : List String, charts : List String }


{-| `kind` and `query` are the list the tile opens; `total` is that list's total. `value` is what
the tile shows: a count, minor units of NOK or basis points; `Nothing` when nothing can be measured.
-}
type alias Tile =
    { kind : String
    , query : String
    , unit : String
    , total : Int
    , value : Maybe Int
    , previous : Maybe Int
    }


type alias Chart =
    { unit : String, series : List String, points : List Point, total : Int }


type alias Point =
    { label : String, values : List (Maybe Float), kind : String, query : String }


boardDecoder : Decoder Board
boardDecoder =
    D.map2 Board (D.field "tiles" (D.list D.string)) (D.field "charts" (D.list D.string))


tileDecoder : Decoder Tile
tileDecoder =
    D.map6 Tile
        (D.field "kind" D.string)
        (D.field "query" D.string)
        (D.field "unit" D.string)
        (D.field "total" D.int)
        (D.field "value" (D.nullable D.int))
        (D.field "previous" (D.nullable D.int))


chartDecoder : Decoder Chart
chartDecoder =
    D.map4 Chart
        (D.field "unit" D.string)
        (D.field "series" (D.list D.string))
        (D.field "points" (D.list pointDecoder))
        (D.field "total" D.int)


pointDecoder : Decoder Point
pointDecoder =
    D.map4 Point
        (D.field "label" D.string)
        (D.field "values" (D.list (D.nullable D.float)))
        (D.field "kind" D.string)
        (D.field "query" D.string)
