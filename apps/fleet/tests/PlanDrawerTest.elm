module PlanDrawerTest exposing (suite)

{-| What the plan drawer sends: an interval plan sends its two numbers, a calendar plan its rule
text, start day and dates, and the version of an edit replaces the vehicle of a new plan.
-}

import Expect
import Json.Decode as D
import Page.PlanDrawer.Declaration as Declaration
import Test exposing (Test, describe, test)


values : Declaration.Values
values =
    { title = " Service "
    , kind = "service"
    , basis = "interval"
    , leadDays = 14
    , everyDays = Just 90
    , everyKm = Nothing
    , startOn = Nothing
    }


field : String -> D.Decoder a -> Result Int Int -> Maybe Declaration.Calendar -> Declaration.Values -> Maybe a
field name decoder target calendar v =
    D.decodeValue (D.field name decoder) (Declaration.encode target calendar v) |> Result.toMaybe


suite : Test
suite =
    describe "the plan drawer's request"
        [ test "an interval plan sends days and no kilometres, with the name trimmed" <|
            \_ ->
                Expect.equal
                    ( field "title" D.string (Ok 3) Nothing values
                    , field "everyDays" (D.nullable D.int) (Ok 3) Nothing values
                    , field "everyKm" (D.nullable D.int) (Ok 3) Nothing values
                    )
                    ( Just "Service", Just (Just 90), Just Nothing )
        , test "a new plan names its vehicle, an edit its version" <|
            \_ ->
                Expect.equal
                    ( field "vehicleId" D.int (Ok 3) Nothing values, field "version" D.int (Err 7) Nothing values )
                    ( Just 3, Just 7 )
        , test "a calendar plan sends the rule text, the start and the dates" <|
            \_ ->
                let
                    calendar =
                        Just { rrule = "FREQ=YEARLY", startOn = "2026-10-15", dates = [ "2026-10-15", "2027-10-15" ] }
                in
                Expect.equal
                    ( field "rrule" D.string (Ok 3) calendar values
                    , field "dates" (D.list D.string) (Ok 3) calendar values
                    , field "everyDays" D.int (Ok 3) calendar values
                    )
                    ( Just "FREQ=YEARLY", Just [ "2026-10-15", "2027-10-15" ], Nothing )
        ]
