module Ui.Schematic exposing (Series, maxPath, points, view)

{-| The route's schematic (plan 5.1): the stops at their places in kilometres from the depot, on
a square plot whose axes are the server's `extentKm`, so distances are not distorted. Series:
Depot, Done, Remaining, Late, and Path, the route drawn through its stops in order.
-}

import Api.Routes exposing (Point)
import Context exposing (Context)
import Copy.Routes as Words
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.Theme as Theme


{-| The points of each series, in kilometres ( x, y ).
-}
type alias Series =
    { depot : List ( Float, Float )
    , done : List ( Float, Float )
    , remaining : List ( Float, Float )
    , late : List ( Float, Float )
    , path : List ( Float, Float )
    }


{-| The path never has more points than this.
-}
maxPath : Int
maxPath =
    300


km : Point -> ( Float, Float )
km point =
    ( toFloat point.xM / 1000, toFloat point.yM / 1000 )


{-| Sorts the server's points into the series and draws the path through the stops in order:
from the depot through every stop and back. A path longer than `maxPath` keeps its first and last
point exactly and takes the others at an even step.
-}
points : List Point -> Series
points all =
    let
        stops =
            List.filter (\point -> point.kind /= "depot") all

        ofKind kind =
            List.filter (\point -> point.kind == kind) all |> List.map km

        depot =
            List.filter (\point -> point.kind == "depot") all |> List.map km |> List.take 1 |> orOrigin

        orOrigin list =
            if List.isEmpty list then
                [ ( 0, 0 ) ]

            else
                list
    in
    { depot = depot
    , done = ofKind "done"
    , remaining = ofKind "remaining"
    , late = ofKind "late"
    , path = thin maxPath (depot ++ List.map km (List.sortBy .seq stops) ++ depot)
    }


thin : Int -> List a -> List a
thin limit items =
    let
        count =
            List.length items
    in
    if count <= limit then
        items

    else
        let
            step =
                toFloat (count - 1) / toFloat (limit - 1)

            keep =
                List.range 0 (limit - 1) |> List.map (\i -> round (toFloat i * step))
        in
        List.indexedMap Tuple.pair items
            |> List.filter (\( i, _ ) -> List.member i keep)
            |> List.map Tuple.second


view : Context -> { id : String, extentKm : Int, points : List Point } -> Html msg
view ctx config =
    let
        series =
            points config.points

        extent =
            toFloat config.extentKm

        make name tone list =
            Chart.pointSeries name (List.map (\( x, y ) -> Chart.point x y) list) |> Chart.pointTone tone
    in
    -- The path is a series joined by a line (`Chart.joined`); its stops are the other series.
    Chart.scatter
        [ Chart.ariaLabel (Words.schematicTitle ctx.locale)
        , Chart.xAxisLabel (Words.eastKm ctx.locale)
        , Chart.yAxisLabel (Words.northKm ctx.locale)
        , Chart.xMin -extent
        , Chart.xMax extent
        , Chart.yMin -extent
        , Chart.yMax extent
        , Chart.width 480
        , Chart.height 480
        , Chart.id config.id
        , Chart.settings ctx.settings
        ]
        [ Chart.pointSeries (Words.pathName ctx.locale) (List.map (\( x, y ) -> Chart.point x y) series.path) |> Chart.pointTone Theme.Neutral |> Chart.joined
        , make (Words.depotName ctx.locale) Theme.Primary series.depot
        , make (Words.doneName ctx.locale) Theme.Success series.done
        , make (Words.remainingName ctx.locale) Theme.Info series.remaining
        , make (Words.lateName ctx.locale) Theme.Danger series.late
        ]
