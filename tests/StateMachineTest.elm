module StateMachineTest exposing (suite)

import Expect
import Html
import Html.Attributes as Attr
import Klar.StateMachine as Machine
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Event
    = Finish
    | Unknown


type Msg
    = Send Event


machine : Machine.Machine String Event
machine =
    { states =
        [ { id = "ready", label = "Ready", terminal = False }
        , { id = "done", label = "Done", terminal = True }
        ]
    , transitions = [ { from = "ready", to = "done", event = Finish, label = "Finish" } ]
    , current = "ready"
    }


button : List (Machine.Attribute Event Msg) -> Query.Single Msg
button attrs =
    Machine.view attrs machine |> Query.fromHtml |> Query.find [ S.tag "button" ]


suite : Test
suite =
    describe "StateMachine notAllowed"
        [ test "an allowed event is an enabled button that sends the event" <|
            \_ ->
                button [ Machine.onTransition Send ]
                    |> Event.simulate Event.click
                    |> Event.expect (Send Finish)
        , test "a blocked event is aria-disabled, not disabled" <|
            \_ ->
                button [ Machine.onTransition Send, Machine.notAllowed Finish "Needs an approver" ]
                    |> Expect.all
                        [ Query.has [ S.attribute (attr "aria-disabled" "true") ]
                        , Query.hasNot [ S.disabled True ]
                        ]
        , test "the reason is visible and referenced by aria-describedby" <|
            \_ ->
                Machine.view [ Machine.onTransition Send, Machine.notAllowed Finish "Needs an approver" ] machine
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.id "state-machine-Ready-reason-0" ] >> Query.has [ S.text "Needs an approver" ]
                        , Query.find [ S.tag "button" ] >> Query.has [ S.attribute (attr "aria-describedby" "state-machine-Ready-reason-0") ]
                        ]
        , test "the id attribute is the root id and prefixes the reason id" <|
            \_ ->
                Machine.view [ Machine.onTransition Send, Machine.id "m1", Machine.notAllowed Finish "Invoice is paid" ] machine
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.id "m1" ]
                        , Query.find [ S.id "m1-reason-0" ] >> Query.has [ S.text "Invoice is paid" ]
                        ]
        , test "without an id the root has none" <|
            \_ ->
                Machine.view [] machine
                    |> Query.fromHtml
                    |> Query.hasNot [ S.id "klar-state-machine" ]
        , test "two machines with their own ids point at their own reasons" <|
            \_ ->
                let
                    describedBy name =
                        Machine.view [ Machine.onTransition Send, Machine.id name, Machine.notAllowed Finish name ] machine
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.find [ S.tag "button" ] >> Query.has [ S.attribute (attr "aria-describedby" (name ++ "-reason-0")) ]
                                , Query.find [ S.id (name ++ "-reason-0") ] >> Query.has [ S.text name ]
                                ]
                in
                Expect.all [ \_ -> describedBy "a", \_ -> describedBy "b" ] ()
        , test "two machines without ids in different states get distinct reason ids" <|
            \_ ->
                let
                    other =
                        { machine | states = [ { id = "ready", label = "Waiting", terminal = False }, { id = "done", label = "Done", terminal = True } ] }
                in
                Machine.view [ Machine.onTransition Send, Machine.notAllowed Finish "x" ] other
                    |> Query.fromHtml
                    |> Query.has [ S.id "state-machine-Waiting-reason-0" ]
        , test "an unknown event leaves the button enabled" <|
            \_ ->
                button [ Machine.onTransition Send, Machine.notAllowed Unknown "Never" ]
                    |> Expect.all
                        [ Query.hasNot [ S.attribute (attr "aria-disabled" "true") ]
                        , Query.hasNot [ S.disabled True ]
                        ]
        , test "clicking a blocked event sends no message" <|
            \_ ->
                button [ Machine.onTransition Send, Machine.notAllowed Finish "Needs an approver" ]
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Expect.err
        , test "an enabled event has no aria-disabled and no reason" <|
            \_ ->
                Machine.view [ Machine.onTransition Send ] machine
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "button" ] >> Query.hasNot [ S.attribute (attr "aria-disabled" "true") ]
                        , Query.hasNot [ S.class "klar-state-machine__reason" ]
                        ]
        , test "without onTransition the button is disabled and shows no reason" <|
            \_ ->
                Machine.view [ Machine.notAllowed Finish "Needs an approver" ] machine
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "button" ] >> Query.has [ S.disabled True ]
                        , Query.hasNot [ S.class "klar-state-machine__reason" ]
                        ]
        , test "an event of another state stays disabled, with no reason" <|
            \_ ->
                Machine.view [ Machine.onTransition Send, Machine.notAllowed Finish "Needs an approver" ] { machine | current = "done" }
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "button" ] >> Query.has [ S.disabled True ]
                        , Query.hasNot [ S.class "klar-state-machine__reason" ]
                        ]
        , test "the button shows the label and sends the event, whatever the label" <|
            \_ ->
                let
                    translated =
                        { machine | transitions = [ { from = "ready", to = "done", event = Finish, label = "Fullfør" } ] }
                in
                Machine.view [ Machine.onTransition Send ] translated
                    |> Query.fromHtml
                    |> Query.find [ S.tag "button" ]
                    |> Expect.all
                        [ Query.has [ S.text "Fullfør → Done" ]
                        , Event.simulate Event.click >> Event.expect (Send Finish)
                        ]
        , test "transition matches the event, not the label" <|
            \_ ->
                { machine | transitions = [ { from = "ready", to = "done", event = Finish, label = "Fullfør" } ] }
                    |> Machine.transition Finish
                    |> Maybe.map .current
                    |> Expect.equal (Just "done")
        , test "events of a non-comparable type are matched with ==" <|
            \_ ->
                let
                    withPayload =
                        { states = machine.states
                        , transitions =
                            [ { from = "ready", to = "done", event = { name = "finish", by = Just "Kari" }, label = "Finish" }
                            , { from = "ready", to = "ready", event = { name = "finish", by = Nothing }, label = "Retry" }
                            ]
                        , current = "ready"
                        }
                in
                Expect.all
                    [ \m -> Machine.transition { name = "finish", by = Just "Kari" } m |> Maybe.map .current |> Expect.equal (Just "done")
                    , \m ->
                        Machine.view [ Machine.onTransition identity, Machine.notAllowed { name = "finish", by = Nothing } "Blocked" ] m
                            |> Query.fromHtml
                            |> Query.findAll [ S.attribute (attr "aria-disabled" "true") ]
                            |> Expect.all [ Query.count (Expect.equal 1), Query.first >> Query.has [ S.text "Retry" ] ]
                    ]
                    withPayload
        , test "the label, not the event, is the button text in every state" <|
            \_ ->
                { machine | transitions = [ { from = "ready", to = "done", event = Unknown, label = "Fullfør" } ], current = "done" }
                    |> Machine.view []
                    |> Query.fromHtml
                    |> Query.find [ S.tag "button" ]
                    |> Query.has [ S.text "Fullfør → Done" ]
        , test "the last reason for an event wins" <|
            \_ ->
                Machine.view [ Machine.onTransition Send, Machine.notAllowed Finish "First", Machine.notAllowed Finish "Second" ] machine
                    |> Query.fromHtml
                    |> Query.has [ S.text "Second" ]
        ]


attr : String -> String -> Html.Attribute msg
attr name value =
    Attr.attribute name value
