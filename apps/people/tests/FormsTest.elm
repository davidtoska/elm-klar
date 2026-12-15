module FormsTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.EmployeeEdit exposing (Values, form)
import Test exposing (Test, describe, test)


sample : Values
sample =
    { firstName = "Ada"
    , lastName = "Lund"
    , email = "ada.lund@people.example"
    , phone = Just "+47 400 00 001"
    , privatePhone = Just "+47 900 00 002"
    , birthDate = Date.fromIso "1990-04-12"
    , address = Just "Storgata 1, 0155 Oslo"
    , contacts =
        [ { name = "Per Lund", relation = Just "Brother", phone = "+47 911 11 111" }
        , { name = "Kari Lund", relation = Just "Mother", phone = "+47 922 22 222" }
        ]
    , bankNo = Just "86011117947"
    , bankIban = Just "NO9386011117947"
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    let
        f =
            Form.fields form
    in
    state
        |> Form.set f.firstName v.firstName
        |> Form.set f.lastName v.lastName
        |> Form.set f.email v.email
        |> Form.set f.phone (Maybe.withDefault "" v.phone)
        |> Form.set f.privatePhone (Maybe.withDefault "" v.privatePhone)
        |> Form.set f.birthDate v.birthDate
        |> Form.set f.address (Maybe.withDefault "" v.address)
        |> Form.fillRows f.contacts
            (\c row -> Form.set row.name c.name >> Form.set row.relation (Maybe.withDefault "" c.relation) >> Form.set row.phone c.phone)
            v.contacts
        |> Form.set f.bankNo v.bankNo
        |> Form.set f.bankIban v.bankIban


suite : Test
suite =
    describe "the edit form of personal details"
        [ test "a record survives the form" <|
            \_ -> Check.roundTrip form fill sample |> Expect.equal (Ok sample)
        , test "a fourth emergency contact is refused" <|
            \_ ->
                let
                    one =
                        { name = "X", relation = Nothing, phone = "+47 900 00 000" }
                in
                Check.roundTrip form fill { sample | contacts = [ one, one, one, one ] }
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "the form is unchanged by its own fields" <|
            \_ -> Check.failingWhenHidden form |> Expect.equal []
        ]
