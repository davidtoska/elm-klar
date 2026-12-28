module CalibrationTest exposing (suite)

import Api.Calibration as Calibration exposing (Row)
import Expect
import Json.Decode as D
import Klar.Remote as Remote
import Refused
import Test exposing (Test, describe, test)
import Ui.Calibration as Numbers


person : Int -> Int -> Int -> String -> Row
person id manager final potential =
    { employeeId = id
    , name = "Person " ++ String.fromInt id
    , level = 3
    , tenureMonths = 30
    , managerId = manager
    , managerName = "Manager " ++ String.fromInt manager
    , proposed = final
    , final = final
    , potential = potential
    , note = ""
    , version = 1
    }


team : List Row
team =
    [ person 1 10 3 "medium"
    , person 2 10 4 "high"
    , person 3 10 5 "high"
    , person 4 11 1 "low"
    , person 5 11 3 ""
    ]


suite : Test
suite =
    describe "Calibration numbers"
        [ test "the distribution counts each rating" <|
            \_ ->
                Numbers.distribution team |> Expect.equal [ 1, 0, 2, 1, 1 ]
        , test "changing one final rating moves one count from a bar to another" <|
            \_ ->
                let
                    changed =
                        List.map
                            (\r ->
                                if r.employeeId == 5 then
                                    { r | final = 4 }

                                else
                                    r
                            )
                            team
                in
                Numbers.distribution changed |> Expect.equal [ 1, 0, 1, 2, 1 ]
        , test "the manager select narrows the distribution to one manager's people" <|
            \_ ->
                Numbers.distribution (Numbers.onlyManager 11 team) |> Expect.equal [ 1, 0, 1, 0, 0 ]
        , test "percentages are of the people counted, one decimal" <|
            \_ ->
                Numbers.percentages [ 1, 0, 2, 0, 0 ] |> Expect.equal [ 33.3, 0, 66.7, 0, 0 ]
        , test "no people give zero percent, not NaN" <|
            \_ ->
                Numbers.percentages [ 0, 0, 0, 0, 0 ] |> Expect.equal [ 0, 0, 0, 0, 0 ]
        , test "the guide adds up to 100" <|
            \_ ->
                List.sum Numbers.guide |> Expect.within (Expect.Absolute 0.001) 100
        , test "the nine-box counts rating step against potential, high potential first" <|
            \_ ->
                Numbers.nineBox team
                    |> Expect.equal
                        [ [ 0, 0, 2 ]
                        , [ 0, 1, 0 ]
                        , [ 1, 0, 0 ]
                        ]
        , test "a person without potential is left out of the nine-box" <|
            \_ ->
                Numbers.nineBox team |> List.concat |> List.sum |> Expect.equal 4
        , test "rating steps are 1-2, 3 and 4-5" <|
            \_ ->
                List.map Numbers.bucket [ 0, 1, 2, 3, 4, 5 ]
                    |> Expect.equal [ Nothing, Just 0, Just 0, Just 1, Just 2, Just 2 ]
        , test "a refused save carries the stale row with the other value and its version" <|
            \_ ->
                Refused.problem
                    { status = 409
                    , code = "conflict"
                    , fields = []
                    , current = """{"rows":[{"employeeId":3,"name":"P","level":3,"tenureMonths":30,"managerId":10,"managerName":"M","proposed":5,"final":4,"potential":"high","note":"","version":7}]}"""
                    }
                    |> Remote.extension "current" Calibration.savedDecoder
                    |> Maybe.map (List.map (\r -> ( r.employeeId, r.final, r.version )))
                    |> Expect.equal (Just [ ( 3, 4, 7 ) ])
        , test "a save is named after what it changed: ratings, notes or some of each" <|
            \_ ->
                let
                    rated =
                        person 1 10 5 "medium"

                    noted =
                        person 2 10 4 "high" |> (\p -> { p | note = "Agreed" })
                in
                List.map (Numbers.savedAs team) [ [ rated ], [ noted ], [ rated, noted ], [ person 5 11 3 "low" ] ]
                    |> Expect.equal [ Numbers.Ratings, Numbers.Notes, Numbers.Mixed, Numbers.Ratings ]
        , test "the save body carries the version each row was read at" <|
            \_ ->
                Calibration.bodyOf (\id -> id * 10) [ person 2 10 4 "high" ]
                    |> (\value -> D.decodeValue (D.at [ "rows" ] (D.list (D.field "version" D.int))) value)
                    |> Expect.equal (Ok [ 20 ])
        ]
