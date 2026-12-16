module GradingTest exposing (suite)

{-| The same 14 cases as `TestGradingFixtures` in `server/grading_test.go`, written out in both files.
-}

import Dict
import Expect
import Grading exposing (Band)
import Test exposing (Test, describe, test)


type alias Item =
    { cat : Int, max : Int, points : Int, flag : String, noCount : Bool }


type alias Fixture =
    { name : String
    , cats : List ( Int, Int )
    , items : List Item
    , bp : Int
    , shown : Int
    , mark : String
    }


bands : List Band
bands =
    [ Band "6" 9000, Band "5" 7700, Band "4" 6200, Band "3" 4700, Band "2" 3300, Band "1" 0 ]


plain : Int -> Int -> Int -> Item
plain cat max points =
    Item cat max points "" False


fixtures : List Fixture
fixtures =
    [ Fixture "full marks" [ ( 100, 0 ) ] [ plain 0 1000 1000 ] 10000 1000 "6"
    , Fixture "nothing to count" [ ( 100, 0 ) ] [] -1 0 ""
    , Fixture "an empty category is left out" [ ( 60, 0 ), ( 40, 0 ) ] [ plain 0 1000 700 ] 7000 700 "4"
    , Fixture "a third rounds down" [ ( 100, 0 ) ] [ plain 0 30 10 ] 3333 333 "2"
    , Fixture "a tie rounds half up" [ ( 100, 0 ) ] [ plain 0 32 1 ] 313 31 "1"
    , Fixture "8995 is shown as 90.0 and has mark 6" [ ( 100, 0 ) ] [ plain 0 2000 1799 ] 8995 900 "6"
    , Fixture "8994 is shown as 89.9 and has mark 5" [ ( 100, 0 ) ] [ plain 0 2000 1800, plain 0 2000 1800, plain 0 1000 897 ] 8994 899 "5"
    , Fixture "excused is left out" [ ( 100, 0 ) ] [ plain 0 1000 800, Item 0 1000 -1 "excused" False ] 8000 800 "5"
    , Fixture "missing counts as zero" [ ( 100, 0 ) ] [ plain 0 1000 800, Item 0 1000 -1 "missing" False ] 4000 400 "2"
    , Fixture "an unscored and an uncounted assessment are left out" [ ( 100, 0 ) ] [ plain 0 1000 800, Item 0 1000 -1 "" False, Item 0 1000 500 "" True ] 8000 800 "5"
    , Fixture "the upper bound: 50 assessments of 200 points" [ ( 100, 0 ) ] (List.repeat 50 (plain 0 2000 2000)) 10000 1000 "6"
    , Fixture "drop lowest" [ ( 100, 1 ) ] [ plain 0 1000 500, plain 0 1000 900, plain 0 1000 700 ] 8000 800 "5"
    , Fixture "a tie in drop lowest drops the larger maximum" [ ( 100, 1 ) ] [ plain 0 1000 500, plain 0 2000 1000, plain 0 1000 1000 ] 7500 750 "4"
    , Fixture "two weighted categories" [ ( 60, 0 ), ( 40, 0 ) ] [ plain 0 1000 1000, plain 1 1000 500 ] 8000 800 "5"
    ]


compute : Fixture -> Maybe Int
compute f =
    let
        cats =
            List.indexedMap (\i ( w, d ) -> { id = i + 1, weight = w, dropLowest = d }) f.cats

        assessments =
            List.indexedMap (\i it -> { id = i + 1, categoryId = it.cat + 1, maxX10 = it.max, position = i + 1, counts = not it.noCount }) f.items

        scores =
            List.indexedMap
                (\i it ->
                    ( i + 1
                    , { pointsX10 =
                            if it.points >= 0 then
                                Just it.points

                            else
                                Nothing
                      , flag = it.flag
                      }
                    )
                )
                f.items
                |> Dict.fromList
    in
    Grading.courseBp cats assessments scores


check : Fixture -> Test
check f =
    test f.name <|
        \_ ->
            if f.bp < 0 then
                Expect.equal Nothing (compute f)

            else
                Expect.equal ( Just f.bp, Just f.shown, Just f.mark )
                    ( compute f
                    , compute f |> Maybe.map Grading.shownTenths
                    , compute f |> Maybe.map (Grading.shownTenths >> Grading.markOf bands)
                    )


suite : Test
suite =
    describe "Grading"
        [ test "there are 14 fixtures" <| \_ -> Expect.equal 14 (List.length fixtures)
        , describe "fixtures" (List.map check fixtures)
        ]
