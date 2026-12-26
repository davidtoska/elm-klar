module TeamsTest exposing (suite)

import Context exposing (Context)
import Expect
import Klar.Select as Select
import Klar.Settings as Settings
import Teams
import Test exposing (Test, describe, test)
import Ui


{-| A person of Payments, with the given role, among three teams.
-}
person : String -> Context
person role =
    { settings = Settings.default
    , user =
        { id = 1
        , name = "Aisha Rahman"
        , email = "aisha.rahman@brygga.example"
        , role = role
        , title = ""
        , timeZone = "Europe/Oslo"
        , version = 1
        , teams = [ { id = 2, key = "payments", name = "Payments", isLead = False } ]
        }
    , can = always True
    , keySeed = "test"
    , teams = [ { id = 1, key = "platform", name = "Platform" }, { id = 2, key = "payments", name = "Payments" }, { id = 3, key = "data", name = "Data" } ]
    , services = []
    , tags = []
    }


suite : Test
suite =
    describe "Teams"
        [ test "a form offers only the teams the person may write for, an admin every team" <|
            \_ ->
                List.map (person >> Teams.keyOptions >> List.map Select.optionValue) [ "engineer", "lead", "admin" ]
                    |> Expect.equal [ [ "payments" ], [ "payments" ], [ "platform", "payments", "data" ] ]
        , test "a copy of another team's record starts with the person's own team" <|
            \_ ->
                List.map (\( role, key ) -> Teams.startKey (person role) key) [ ( "engineer", "platform" ), ( "engineer", "payments" ), ( "admin", "platform" ), ( "engineer", "gone" ) ]
                    |> Expect.equal [ Just "payments", Just "payments", Just "platform", Just "payments" ]
        , test "the focus goes to the next row, to the one before when the last goes, and nowhere when none is left" <|
            \_ ->
                List.map (\( gone, rows ) -> Ui.neighbour identity gone rows) [ ( 1, [ 1, 2, 3 ] ), ( 2, [ 1, 2, 3 ] ), ( 3, [ 1, 2, 3 ] ), ( 2, [ 1, 2 ] ), ( 1, [ 1 ] ) ]
                    |> Expect.equal [ Just 2, Just 3, Just 2, Just 1, Nothing ]
        ]
