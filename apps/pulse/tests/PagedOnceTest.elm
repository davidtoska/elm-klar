module PagedOnceTest exposing (suite)

{-| A change that pages somebody each time it is carried out, pressed again after a lost answer: the incident has been read
again in between, and the first press has raised its revision. The press must still be the same request. The next key of
the `Keys` tells how many requests were made.
-}

import Api
import Api.Incidents as Incidents exposing (Detail)
import Context exposing (Context)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Select as Select
import Klar.Settings as Settings
import Page.Incident.Actions as Actions
import Page.Simulator as Simulator
import Test exposing (Test, describe, test)
import Time


context : Context
context =
    { settings = Settings.default
    , user = { id = 1, name = "Aisha", email = "", role = "engineer", title = "", timeZone = "", version = 1, teams = [] }
    , can = \_ -> True
    , keySeed = "later"
    , teams = []
    , services = []
    , tags = []
    }


detailText : Int -> String
detailText revision =
    """{"number":7,"title":"Card payments failing","severity":"sev1","status":"triggered","service":{"key":"payments","name":"Payments"},
"commander":null,"comms":null,"openedAt":1000,"ackedAt":null,"ackedBy":null,"mitigatedAt":null,"resolvedAt":null,"source":"alert",
"customerImpact":true,"escalationLevel":1,"nextEscalationAt":null,"mergedInto":null,"serviceCount":1,"version":3,"revision":"""
        ++ String.fromInt revision
        ++ ""","summary":"","policy":null,"services":[],"alerts":[],"pages":[],"suspectDeploy":null,"runbooks":[],"similar":[],
"postmortemId":null,"eventCount":5}"""


{-| Hands the incident at a revision to the test.
-}
at : Int -> (Detail -> Expect.Expectation) -> Expect.Expectation
at revision check =
    case D.decodeString Incidents.detailDecoder (detailText revision) of
        Ok d ->
            check d

        Err error ->
            Expect.fail (D.errorToString error)


step : Detail -> Actions.Msg -> Actions.Model -> Actions.Model
step d msg model =
    case Actions.update context d msg model of
        ( stepped, _, _ ) ->
            stepped


{-| The answer to the write that is on its way to this address.
-}
answer : KlarApi.Answer -> String -> List ( String, E.Value ) -> KlarApi.Keys -> KlarApi.Reply Detail
answer what path body keys =
    KlarApi.write { method = "POST", url = "/api/incidents/7/" ++ path, body = Just (E.object body) } Incidents.detailDecoder keys
        |> Tuple.second
        |> (\request -> request.read what)


escalated : KlarApi.Answer -> Int -> Actions.Model -> Actions.Msg
escalated what revision model =
    Actions.Applied Actions.Escalated (answer what "escalate" [ Api.seen (String.fromInt revision) ] model.keys)


added : KlarApi.Answer -> Int -> Actions.Model -> Actions.Msg
added what revision model =
    Actions.Applied Actions.SomeonePaged (answer what "responders" [ ( "userId", E.int 5 ), Api.seen (String.fromInt revision) ] model.dialogKeys)


with : (Actions.Model -> Actions.Msg) -> Detail -> Actions.Model -> Actions.Model
with toMsg d model =
    step d (toMsg model) model


chosen : Actions.Model -> Actions.Model
chosen model =
    { model | person = Select.setValue (Just 5) model.person }


nextKey : KlarApi.Keys -> String
nextKey =
    KlarApi.newKey >> Tuple.second


suite : Test
suite =
    describe "a person is paged once for one wish"
        [ test "Escalate now again after a lost answer, with the incident as the first press left it, is the same request" <|
            \_ ->
                at 41 <|
                    \before ->
                        at 44 <|
                            \after ->
                                Actions.init "seed"
                                    |> step before Actions.escalate
                                    |> with (escalated KlarApi.NoAnswer 41) before
                                    |> step after Actions.escalate
                                    |> .keys
                                    |> nextKey
                                    |> Expect.equal "seed-actions-2"
        , test "it stays the same request when a dialog was opened in between" <|
            \_ ->
                at 41 <|
                    \before ->
                        at 44 <|
                            \after ->
                                Actions.init "seed"
                                    |> step before Actions.escalate
                                    |> with (escalated KlarApi.TimedOut 41) before
                                    |> step after Actions.addResponder
                                    |> step after Actions.escalate
                                    |> .keys
                                    |> nextKey
                                    |> Expect.equal "seed-actions-2"
        , test "once the server has answered, Escalate now is the next level" <|
            \_ ->
                at 41 <|
                    \before ->
                        at 44 <|
                            \after ->
                                Actions.init "seed"
                                    |> step before Actions.escalate
                                    |> with (escalated (KlarApi.Answered 200 (detailText 44)) 41) before
                                    |> (\model -> ( model.escalating, step after Actions.escalate model ))
                                    |> Tuple.mapSecond (\model -> ( model.escalating, nextKey model.keys ))
                                    |> Expect.equal ( Nothing, ( Just 44, "seed-actions-3" ) )
        , test "Add responder again in the open dialog is the same request" <|
            \_ ->
                at 41 <|
                    \before ->
                        at 44 <|
                            \after ->
                                Actions.init "seed"
                                    |> step before Actions.addResponder
                                    |> chosen
                                    |> step before Actions.Apply
                                    |> with (added KlarApi.NoAnswer 41) before
                                    |> step after Actions.Apply
                                    |> .dialogKeys
                                    |> nextKey
                                    |> Expect.equal "later-dialog-2"
        , test "a scenario of the simulator that is run again after a lost answer is not a second fault" <|
            \_ ->
                let
                    begun =
                        Simulator.GotSim
                            (Ok
                                { mode = "live"
                                , running = True
                                , now = Time.millisToPosix 0
                                , scenarios = []
                                , faults = [ { id = 9, serviceKey = "search", serviceName = "Search", kind = "errors", scenario = "errorBurst", startedAt = Time.millisToPosix 0, waiting = False } ]
                                , chain = []
                                , limit = 2
                                }
                            )

                    update msg model =
                        case Simulator.update context msg model of
                            ( after, _, _ ) ->
                                after

                    start =
                        case Simulator.init context of
                            ( model, _, _ ) ->
                                { model | scenario = Select.setValue (Just "errorBurst") model.scenario, service = Select.setValue (Just "search") model.service }

                    lost =
                        KlarApi.write { method = "POST", url = "/lost", body = Nothing } (D.succeed ()) (KlarApi.keys "x")
                            |> Tuple.second
                            |> (\request -> request.read KlarApi.NoAnswer)
                in
                start
                    |> update Simulator.Run
                    |> update (Simulator.Ran "errorBurst" lost)
                    |> update begun
                    |> update Simulator.Run
                    |> .keys
                    |> nextKey
                    |> Expect.equal "later-2"
        ]
