module VehicleFormTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Money as Money
import Page.VehicleForm.Declaration as Declaration exposing (Values, form)
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


{-| A different value in every field, so that two swapped fields of one type show.
-}
sample : Values
sample =
    { plate = "EL 20001"
    , depot = 3
    , kind = "electric_van"
    , model = Just "Model X"
    , capacityKg = 850
    , capacityL = 6400
    , minLicence = "C1"
    , cooled = True
    , tailLift = True
    , rangeKm = Just 210
    , odometerKm = 12345
    , kmCost = Money.fromMinor Money.nok 310
    , dayCost = Money.fromMinor Money.nok 91000
    }


parse : String -> Route
parse text =
    Url.fromString ("http://localhost:8803" ++ text) |> Maybe.map Route.fromUrl |> Maybe.withDefault NotFound


suite : Test
suite =
    describe "The vehicle form"
        [ test "a vehicle survives the form" <|
            \_ ->
                Check.roundTrip form Declaration.fill sample
                    |> Expect.equal (Ok sample)
        , test "the version is sent only on an edit, weights in grams, costs in øre" <|
            \_ ->
                ( Declaration.encode Nothing sample |> D.decodeValue (D.maybe (D.field "version" D.int))
                , Declaration.encode (Just 3) sample |> D.decodeValue (D.map3 (\g k d -> ( g, k, d )) (D.field "capacityG" D.int) (D.field "kmMinor" D.int) (D.field "dayMinor" D.int))
                )
                    |> Expect.equal ( Ok Nothing, Ok ( 850000, 310, 91000 ) )
        , test "no range is sent as null, not left out" <|
            \_ ->
                Declaration.encode Nothing { sample | rangeKm = Nothing }
                    |> D.decodeValue (D.field "rangeKm" (D.nullable D.int))
                    |> Expect.equal (Ok Nothing)
        , test "a form that nobody typed in is not dirty" <|
            \_ -> Form.init form |> Form.isDirty |> Expect.equal False
        , test "the vehicle addresses are paths and toPath inverts the parser" <|
            \_ ->
                ( [ parse "/vehicles", parse "/vehicles/4", parse "/vehicles/new", parse "/vehicles/4/edit", parse "/vehicles?kind=van" ]
                , List.map (Route.toPath >> parse) [ Vehicles, VehicleShow 4, VehicleNew, VehicleEdit 4 ]
                )
                    |> Expect.equal
                        ( [ Vehicles, VehicleShow 4, VehicleNew, VehicleEdit 4, Vehicles ]
                        , [ Vehicles, VehicleShow 4, VehicleNew, VehicleEdit 4 ]
                        )
        ]
