module HomeTest exposing (suite)

import Expect
import Klar.Rule as Rule
import Page.Directory
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Home links"
        [ test "a department segment links to the Directory with the department in the filter" <|
            \_ ->
                Page.Directory.address [ Rule.is "department" "7" ]
                    |> Expect.all
                        [ String.startsWith "/people?" >> Expect.equal True
                        , String.contains "department" >> Expect.equal True
                        ]
        , test "the headcount tile links to the three states that count" <|
            \_ ->
                Page.Directory.address [ Rule.isAnyOf "state" [ "active", "on_leave", "leaving" ] ]
                    |> Expect.all
                        [ String.contains "active" >> Expect.equal True
                        , String.contains "on_leave" >> Expect.equal True
                        , String.contains "leaving" >> Expect.equal True
                        ]
        , test "no condition is the plain Directory" <|
            \_ ->
                Expect.equal True (String.startsWith "/people" (Page.Directory.address []))
        ]
