module KeysTest exposing (suite)

{-| Which writes are the same write to the server. A body without a version can be the same twice and mean
two things, so a dialog that is opened again takes keys that no write has had.
-}

import Api
import Context exposing (Context)
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Settings as Settings
import Page.Admin.Users as Users
import Page.Customer.Standing as Standing
import Page.Driver.Absence as Absence
import Page.Exceptions as Exceptions
import Page.Plan as Plan
import Page.Plan.Types as PlanTypes
import Page.PlanDrawer as PlanDrawer
import Page.Schedule.Drawer as ShiftDrawer
import Test exposing (Test, describe, test)
import Time
import Ui.NewRoute as NewRoute


ctx : Context
ctx =
    Context.make Settings.default (Time.millisToPosix 1765616400000) Nothing


{-| The key that one and the same write gets from these keys.
-}
keyOf : KlarApi.Keys -> Maybe String
keyOf keys =
    KlarApi.write { method = "POST", url = "/api/shifts", body = Nothing } (D.succeed ()) keys
        |> Tuple.second
        |> .headers
        |> List.head
        |> Maybe.map Tuple.second


{-| Two times the same step: the write after the second has another key than the one after the first, and
both have one.
-}
isNewEachTime : (model -> model) -> (model -> KlarApi.Keys) -> model -> Expect.Expectation
isNewEachTime step keys model =
    let
        first =
            step model
    in
    case ( keyOf (keys first), keyOf (keys (step first)) ) of
        ( Just one, Just two ) ->
            if one == "" || two == "" then
                Expect.fail "a write without a key"

            else
                Expect.notEqual one two

        _ ->
            Expect.fail "a write without the header"


{-| An exception that anybody may acknowledge together with others.
-}
queue : Exceptions.Model
queue =
    let
        start =
            Exceptions.init "seed"
    in
    { start
        | rows =
            Remote.Loaded
                [ { id = 7
                  , number = "EX-7"
                  , kind = "lateRisk"
                  , severity = "low"
                  , status = "open"
                  , orderNumber = Nothing
                  , customer = Nothing
                  , routeId = Nothing
                  , routeCode = Nothing
                  , depotId = 1
                  , depotName = "Oslo"
                  , dueAt = Time.millisToPosix 0
                  , assignedName = Nothing
                  , resolution = ""
                  , note = ""
                  , version = 1
                  }
                ]
    }


suite : Test
suite =
    describe "the keys of the writes"
        [ test "a shift that is made in a drawer opened again is a new one" <|
            \_ ->
                ShiftDrawer.init "seed"
                    |> isNewEachTime
                        (ShiftDrawer.open ctx { drivers = [], vehicles = [] } Nothing { driver = Just 1, start = Time.millisToPosix 0, end = Time.millisToPosix 1 } >> Tuple.first)
                        .keys
        , test "an absence too" <|
            \_ -> Absence.init "seed" |> isNewEachTime (Absence.open ctx 1 "Ola" >> Tuple.first) .keys
        , test "a maintenance plan too" <|
            \_ -> PlanDrawer.init "seed" |> isNewEachTime (PlanDrawer.open ctx "opener" Nothing 1 >> Tuple.first) .keys
        , test "a new route too" <|
            \_ -> NewRoute.init "seed" |> isNewEachTime (NewRoute.open "opener" >> Tuple.first) .keys
        , test "a standing order too" <|
            \_ ->
                Standing.open "seed" 1
                    |> Tuple.first
                    |> isNewEachTime (Standing.update ctx Standing.OpenNew >> (\( model, _, _ ) -> model)) .keys
        , test "and the drafts and the publishing of a day, each time the question is asked" <|
            \_ ->
                let
                    plan =
                        Plan.init { seed = "seed", zone = Time.utc, now = Time.millisToPosix 0, depotIds = [], ui = "" } "2026-12-14" (Just 1)
                            |> Tuple.first

                    ask msg =
                        isNewEachTime (Plan.update ctx msg >> (\( model, _, _ ) -> model)) .keys plan
                in
                Expect.all [ \_ -> ask PlanTypes.AskBuild, \_ -> ask PlanTypes.AskPublish ] ()
        , test "a user too, and the form leaves the keys of the list alone" <|
            \_ ->
                let
                    model =
                        Users.init "seed"

                    open =
                        Users.update ctx Users.New >> Tuple.first
                in
                Expect.all
                    [ isNewEachTime open .formKeys
                    , \users -> Expect.equal (keyOf users.keys) (keyOf (open users).keys)
                    , \users -> Expect.notEqual (keyOf (open users).keys) (keyOf (open users).formKeys)
                    ]
                    model
        , test "exceptions acknowledged together, asked for again after a lost answer, are asked for anew" <|
            \_ ->
                let
                    press model =
                        case Exceptions.update ctx Exceptions.AcknowledgeAll model of
                            ( next, _, _ ) ->
                                { next | busy = False }

                    once =
                        press queue
                in
                Expect.all
                    [ \_ -> Expect.notEqual queue.keys once.keys
                    , \_ -> Expect.notEqual once.keys (press once).keys
                    ]
                    ()
        , test "a button without a dialog takes a new key at every press, and never one of a drawer with the same seed" <|
            \_ ->
                let
                    press ( keys, sent ) =
                        KlarApi.writeAnew { method = "POST", url = "/api/shifts", body = Nothing } (D.succeed ()) keys
                            |> Tuple.mapSecond (\request -> List.map Tuple.second request.headers ++ sent)

                    drawer =
                        KlarApi.newKeys (KlarApi.keys "seed") |> Tuple.second
                in
                ( KlarApi.keys "seed", List.filterMap keyOf [ drawer ] )
                    |> press
                    |> press
                    |> press
                    |> Tuple.second
                    |> List.foldl
                        (\key seen ->
                            if List.member key seen then
                                seen

                            else
                                key :: seen
                        )
                        []
                    |> List.length
                    |> Expect.equal 4
        , test "many openings do not make the key longer than the server takes" <|
            \_ ->
                List.foldl (\_ ( openings, _ ) -> KlarApi.newKeys openings) (KlarApi.newKeys (KlarApi.keys "0b0c1f0e-3a77-4b3e-9d57-3c4a5a1f7d11-12-shift")) (List.range 1 200)
                    |> Tuple.second
                    |> keyOf
                    |> Expect.equal (Just "0b0c1f0e-3a77-4b3e-9d57-3c4a5a1f7d11-12-shift-201d-1")
        , test "no seed is still no key" <|
            \_ -> KlarApi.newKeys (KlarApi.keys "") |> Tuple.second |> keyOf |> Expect.equal (Just "")
        ]
