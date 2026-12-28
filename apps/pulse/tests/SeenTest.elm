module SeenTest exposing (suite)

import Api
import Api.Errors as Errors
import Api.Inbox as Inbox
import Api.Incidents as Incidents
import Context exposing (Context)
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Settings as Settings
import Page.Inbox
import Test exposing (Test, describe, test)
import Time


{-| A press whose answer is lost and that is wanted once more: the same request when the person looks at the same, another
when something has happened. The next key of the page tells how many requests were made.
-}
contextAt : Int -> Context
contextAt seconds =
    { settings = Settings.default |> Settings.withNow (Time.millisToPosix (1766818800000 + seconds * 1000))
    , user = { id = 1, name = "Aisha", email = "", role = "engineer", title = "", timeZone = "", version = 1, teams = [] }
    , can = \_ -> True
    , keySeed = "seed"
    , teams = []
    , services = []
    , tags = []
    }


alert : Int -> Int -> Inbox.Row
alert event rule =
    { key = "alert-" ++ String.fromInt event
    , level = "warning"
    , needsAck = True
    , title = "Error rate"
    , serviceKey = "payments"
    , serviceName = "Payments"
    , at = Time.millisToPosix 0
    , eventId = Just event
    , ruleId = Just rule
    , action = "notify"
    , values = []
    , incident = Nothing
    , alerts = []
    , sameService = 1
    }


incident : Int -> Inbox.Row
incident revision =
    case alert 1 1 of
        row ->
            { row | key = "incident-7", eventId = Nothing, ruleId = Nothing, action = "", incident = Just { number = 7, severity = "sev2", status = "triggered", ackedBy = Nothing, revision = revision } }


{-| Presses once for each list, each time with a later clock, and loses every answer.
-}
nextKey : Page.Inbox.Action -> List (List Inbox.Row) -> String
nextKey action lists =
    let
        step seconds msg model =
            case Page.Inbox.update (contextAt seconds) msg model of
                ( next, _, _ ) ->
                    next

        lost row model =
            KlarApi.write { method = "POST", url = "/lost", body = Nothing } (D.succeed []) model.keys
                |> Tuple.second
                |> (\request -> Page.Inbox.Acked row (request.read KlarApi.NoAnswer))

        press ( index, rows ) model =
            step (index * 7) (Page.Inbox.GotRows (Ok rows)) model
                |> step (index * 7) (Page.Inbox.Do action)
                |> (\pressed -> step (index * 7 + 1) (lost (List.head rows |> Maybe.withDefault (alert 0 0)) pressed) pressed)

        start =
            case Page.Inbox.init (contextAt 0) of
                ( model, _, _ ) ->
                    model
    in
    List.indexedMap Tuple.pair lists
        |> List.foldl press start
        |> (.keys >> KlarApi.newKey >> Tuple.second)


suite : Test
suite =
    describe "what the person saw is a part of the change"
        [ test "one press in the alert inbox takes one key" <|
            \_ ->
                [ Page.Inbox.Ack, Page.Inbox.AckService, Page.Inbox.AckRule, Page.Inbox.Silence ]
                    |> List.map (\action -> nextKey action [ [ alert 1 1 ] ])
                    |> Expect.equal (List.repeat 4 "seed-2")
        , test "the same press again with the same on the screen is the same request, however late it is" <|
            \_ ->
                [ Page.Inbox.Ack, Page.Inbox.AckService, Page.Inbox.AckRule, Page.Inbox.Silence ]
                    |> List.map (\action -> nextKey action [ [ alert 1 1 ], [ alert 1 1 ] ])
                    |> Expect.equal (List.repeat 4 "seed-2")
        , test "Acknowledge for the service or the rule is another request when a new alert has come" <|
            \_ ->
                [ Page.Inbox.AckService, Page.Inbox.AckRule ]
                    |> List.map (\action -> nextKey action [ [ alert 1 1 ], [ alert 1 1, alert 2 1 ] ])
                    |> Expect.equal [ "seed-3", "seed-3" ]
        , test "Acknowledge for an incident is another request when something has happened to it" <|
            \_ ->
                [ [ incident 5, incident 5 ], [ incident 5, incident 9 ] ]
                    |> List.map (List.map List.singleton >> nextKey Page.Inbox.Ack)
                    |> Expect.equal [ "seed-2", "seed-3" ]
        , test "a transition and a change of many too" <|
            \_ ->
                let
                    two first second =
                        KlarApi.keys "s"
                            |> (first >> Tuple.first)
                            |> (second >> Tuple.first)
                            |> (KlarApi.newKey >> Tuple.second)

                    resolve revision =
                        Incidents.transition Locale.en { number = 7, revision = revision } "resolve" False identity

                    bulk seen =
                        Incidents.bulk Locale.en { action = "ack", numbers = [ 7 ], matching = Nothing, commanderId = Nothing, force = False, seen = seen } identity

                    errors seen =
                        Errors.bulk Locale.en "resolved" [ seen ] identity
                in
                [ two (resolve 1) (resolve 1)
                , two (resolve 1) (resolve 2)
                , two (bulk (Api.seenRows (Just 1) [ ( 7, 1 ) ])) (bulk (Api.seenRows (Just 1) [ ( 7, 1 ) ]))
                , two (bulk (Api.seenRows (Just 1) [ ( 7, 1 ) ])) (bulk (Api.seenRows (Just 1) [ ( 7, 2 ) ]))
                , two (errors (Api.seenRows (Just 1) [ ( 7, 1 ) ])) (errors (Api.seenRows (Just 2) [ ( 7, 1 ) ]))
                ]
                    |> Expect.equal [ "s-2", "s-3", "s-2", "s-3", "s-3" ]
        ]
