module Grading exposing (Assessment, Band, Category, Score, courseBp, markOf, shownTenths)

{-| The grading arithmetic of 5.3, integers only. It is the same, integer for integer, as
`server/grading.go`; `tests/GradingTest.elm` and `TestGradingFixtures` hold the same 14 cases. Points
are tenths of a point, shares are basis points (hundredths of a percent). The page uses it for the
preview of unsaved scores; the server's answer is the saved figure.
-}

import Dict exposing (Dict)


type alias Category =
    { id : Int, weight : Int, dropLowest : Int }


type alias Assessment =
    { id : Int, categoryId : Int, maxX10 : Int, position : Int, counts : Bool }


{-| `pointsX10` is `Nothing` for an empty cell; the flag is `none`, `missing`, `excused` or `late`.
-}
type alias Score =
    { pointsX10 : Maybe Int, flag : String }


type alias Band =
    { mark : String, minBp : Int }


type alias Item =
    { assessment : Assessment, points : Int }


{-| The weighted result in basis points, `Nothing` when nothing counts. An assessment counts when it
counts at all and the score has points or the flag `missing` (zero points); excused is left out.
-}
courseBp : List Category -> List Assessment -> Dict Int Score -> Maybe Int
courseBp categories assessments scores =
    let
        perCategory category =
            assessments
                |> List.filter (\a -> a.categoryId == category.id && a.counts)
                |> List.filterMap (item scores)
                |> List.sortWith order
                |> dropLowest category.dropLowest
                |> categoryBp
                |> Maybe.map (\bp -> ( category.weight, bp ))

        parts =
            List.filterMap perCategory categories

        sumW =
            List.sum (List.map Tuple.first parts)

        sumWC =
            List.sum (List.map (\( w, bp ) -> w * bp) parts)
    in
    if sumW == 0 then
        Nothing

    else
        Just ((2 * sumWC + sumW) // (2 * sumW))


item : Dict Int Score -> Assessment -> Maybe Item
item scores a =
    case Dict.get a.id scores of
        Just { pointsX10, flag } ->
            case pointsX10 of
                Just p ->
                    Just { assessment = a, points = p }

                Nothing ->
                    if flag == "missing" then
                        Just { assessment = a, points = 0 }

                    else
                        Nothing

        Nothing ->
            Nothing


{-| The lowest ratio first (compared by cross-multiplication), then the larger maximum, the lower
position, the lower id.
-}
order : Item -> Item -> Order
order x y =
    case compare (x.points * y.assessment.maxX10) (y.points * x.assessment.maxX10) of
        EQ ->
            case compare y.assessment.maxX10 x.assessment.maxX10 of
                EQ ->
                    case compare x.assessment.position y.assessment.position of
                        EQ ->
                            compare x.assessment.id y.assessment.id

                        other ->
                            other

                other ->
                    other

        other ->
            other


dropLowest : Int -> List Item -> List Item
dropLowest n items =
    if n > 0 && List.length items > 1 then
        dropLowest (n - 1) (List.drop 1 items)

    else
        items


categoryBp : List Item -> Maybe Int
categoryBp items =
    if List.isEmpty items then
        Nothing

    else
        let
            sumP =
                List.sum (List.map .points items)

            sumM =
                List.sum (List.map (.assessment >> .maxX10) items)
        in
        Just ((2 * 10000 * sumP + sumM) // (2 * sumM))


{-| The percent as the screen shows it, in tenths of a percent.
-}
shownTenths : Int -> Int
shownTenths bp =
    (bp + 5) // 10


{-| The mark of the band with the highest minimum at or under the shown percent; the bands run from
the highest minimum down.
-}
markOf : List Band -> Int -> String
markOf bands shown =
    bands
        |> List.filter (\b -> b.minBp <= shown * 10)
        |> List.head
        |> Maybe.map .mark
        |> Maybe.withDefault ""
