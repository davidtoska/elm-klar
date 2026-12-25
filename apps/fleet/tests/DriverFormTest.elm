module DriverFormTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Money as Money
import Page.DriverForm.Declaration as Declaration exposing (Values, form)
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Time
import Url


expires : Date.Date
expires =
    Date.fromIso "2028-05-17" |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


{-| A different value in every field, so that two swapped fields of one type show.
-}
sample : Values
sample =
    { employeeNo = "1042"
    , name = "Kari Nordmann"
    , phone = Just "+47 912 34 567"
    , depot = 3
    , licence = "C1"
    , licenceExpiresOn = expires
    , coldChain = True
    , contractHours = 33.33
    , hourly = Money.fromMinor Money.nok 23500
    }


parse : String -> Route
parse text =
    Url.fromString ("http://localhost:8803" ++ text) |> Maybe.map Route.fromUrl |> Maybe.withDefault NotFound


suite : Test
suite =
    describe "The driver form"
        [ test "a driver survives the form" <|
            \_ ->
                Check.roundTrip form Declaration.fill sample
                    |> Expect.equal (Ok sample)
        , test "the version is sent only on an edit, the rate in øre" <|
            \_ ->
                ( Declaration.encode Nothing sample |> D.decodeValue (D.maybe (D.field "version" D.int))
                , Declaration.encode (Just 3) sample |> D.decodeValue (D.field "hourlyMinor" D.int)
                )
                    |> Expect.equal ( Ok Nothing, Ok 23500 )
        , test "the contract is typed in hours and sent in whole minutes" <|
            \_ ->
                List.map (\h -> Declaration.encode Nothing { sample | contractHours = h } |> D.decodeValue (D.field "contractMinWeek" D.int)) [ 37.5, 33.33, 0 ]
                    |> Expect.equal [ Ok 2250, Ok 2000, Ok 0 ]
        , test "an empty phone is sent as an empty string, not left out" <|
            \_ ->
                Declaration.encode Nothing { sample | phone = Nothing }
                    |> D.decodeValue (D.field "phone" D.string)
                    |> Expect.equal (Ok "")
        , test "a form that nobody typed in is not dirty" <|
            \_ -> Form.init form |> Form.isDirty |> Expect.equal False
        , test "the driver addresses are paths and toPath inverts the parser" <|
            \_ ->
                ( [ parse "/drivers", parse "/drivers/4", parse "/drivers/new", parse "/drivers/4/edit", parse "/drivers?licence=C1" ]
                , List.map (Route.toPath >> parse) [ Drivers, DriverShow 4, DriverNew, DriverEdit 4 ]
                )
                    |> Expect.equal
                        ( [ Drivers, DriverShow 4, DriverNew, DriverEdit 4, Drivers ]
                        , [ Drivers, DriverShow 4, DriverNew, DriverEdit 4 ]
                        )
        ]
