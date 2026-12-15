module RouteTest exposing (suite)

import Expect
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


parse : String -> Route
parse path =
    case Url.fromString ("http://localhost:8807" ++ path) of
        Just url ->
            Route.parse url

        Nothing ->
            NotFound


everyRoute : List Route
everyRoute =
    [ Start, Students, StudentNew, StudentDetail 12, StudentEdit 12, Guardians, GuardianDetail 4, Portal, Settings, NotFound ]


suite : Test
suite =
    describe "Route"
        [ test "parse is the inverse of href for every route" <|
            \_ -> Expect.equal everyRoute (List.map (Route.href >> parse) everyRoute)
        , test "a student's edit address is not its detail address" <|
            \_ -> Expect.notEqual (parse "/students/7") (parse "/students/7/edit")
        , test "the list's query does not change the route" <|
            \_ -> Expect.equal Students (parse "/students?year=10&page=2")
        , test "new is not read as an id" <|
            \_ -> Expect.equal StudentNew (parse "/students/new")
        , test "an unknown path is not found" <|
            \_ -> Expect.equal NotFound (parse "/students/x/edit")
        , test "writing a student needs student.write" <|
            \_ ->
                Expect.equal [ Just "student.write", Just "student.write", Just "student.read" ]
                    (List.map Route.permission [ StudentNew, StudentEdit 1, StudentDetail 1 ])
        , test "a guardian's page needs guardian.read and belongs to the Guardians entry" <|
            \_ ->
                Expect.equal ( Just "guardian.read", Guardians ) ( Route.permission (GuardianDetail 4), Route.section (GuardianDetail 4) )
        , test "the form routes belong to the Students entry" <|
            \_ -> Expect.equal [ Students, Students ] (List.map Route.section [ StudentNew, StudentEdit 3 ])
        ]
