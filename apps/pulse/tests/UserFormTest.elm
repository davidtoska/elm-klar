module UserFormTest exposing (suite)

import Expect
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.UserForm as UserForm
import Test exposing (Test, describe, test)


sample : UserForm.Values
sample =
    { name = "Kristin Aas"
    , email = "kristin.aas@brygga.example"
    , role = "lead"
    , title = Just "Platform administrator"
    , timeZone = "Europe/Stockholm"
    , teams = [ { teamId = 3, isLead = True }, { teamId = 1, isLead = False } ]
    }


suite : Test
suite =
    describe "UserForm"
        [ test "a person with two team rows survives the form" <|
            \_ -> Check.roundTrip UserForm.form UserForm.fill sample |> Expect.equal (Ok sample)
        , test "a person with no teams and no title survives the form" <|
            \_ ->
                let
                    bare =
                        { sample | teams = [], title = Nothing }
                in
                Check.roundTrip UserForm.form UserForm.fill bare |> Expect.equal (Ok bare)
        , test "an empty form is not a person" <|
            \_ -> Form.init UserForm.form |> Form.hasProblems UserForm.form |> Expect.equal True
        ]
