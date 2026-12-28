module StateMachineTest exposing (suite)

import Expect
import Html
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.Settings as Settings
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
        [ test "a state with events is marked for the wider box, one without is not" <|
            \_ ->
                Machine.view [] machine
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-state-machine__state--events" ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-state-machine__state--events" ] >> Query.has [ S.text "Finish → Done" ]
                        ]
        , test "an allowed event is an enabled button that sends the event" <|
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
        , test "the accessible name says \"to\" in English and \"til\" in Norwegian, not an arrow" <|
            \_ ->
                let
                    name locale =
                        Machine.view [ Machine.onTransition Send, Machine.settings (Settings.withLocale locale Settings.default) ] machine
                            |> Query.fromHtml
                            |> Query.find [ S.tag "button" ]
                in
                Expect.all
                    [ \_ -> name Locale.en |> Query.has [ S.attribute (attr "aria-label" "Finish to Done"), S.text "Finish → Done" ]
                    , \_ -> name Locale.nb |> Query.has [ S.attribute (attr "aria-label" "Finish til Done"), S.text "Finish → Done" ]
                    ]
                    ()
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
        , eventIdTests
        ]


{-| Two states with transitions, so a button's place among all transitions
differs from its place among its own state's.
-}
loop : Machine.Machine String Event
loop =
    { states =
        [ { id = "ready", label = "Ready", terminal = False }
        , { id = "done", label = "Done", terminal = False }
        ]
    , transitions =
        [ { from = "done", to = "ready", event = Unknown, label = "Reopen" }
        , { from = "ready", to = "done", event = Finish, label = "Finish" }
        , { from = "ready", to = "ready", event = Unknown, label = "Refresh" }
        ]
    , current = "ready"
    }


buttonWithText : String -> Machine.Machine String Event -> List (Machine.Attribute Event Msg) -> Query.Single Msg
buttonWithText text m attrs =
    Machine.view attrs m |> Query.fromHtml |> Query.find [ S.tag "button", S.containing [ S.text text ] ]


eventIdTests : Test
eventIdTests =
    describe "StateMachine eventId"
        [ test "the view's button id is the one eventId gives" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        buttonWithText "Finish → Done" loop [ Machine.id "m", Machine.onTransition Send ]
                            |> Query.has [ S.id (Machine.eventId "m" Finish loop) ]
                    , \_ ->
                        buttonWithText "Refresh → Ready" loop [ Machine.id "m", Machine.onTransition Send ]
                            |> Query.has [ S.id (Machine.eventId "m" Unknown loop) ]
                    , \_ -> Machine.eventId "m" Finish loop |> Expect.equal "m-event-1"
                    ]
                    ()
        , test "the id follows the place of the transition, not the language" <|
            \_ ->
                let
                    translated =
                        { loop | transitions = List.map (\t -> { t | label = t.label ++ " (nb)" }) loop.transitions }
                in
                Machine.eventId "m" Finish translated |> Expect.equal (Machine.eventId "m" Finish loop)
        , test "the same event in another state names that state's button" <|
            \_ ->
                let
                    reopened =
                        { loop | current = "done" }
                in
                buttonWithText "Reopen → Ready" reopened [ Machine.id "m", Machine.onTransition Send ]
                    |> Query.has [ S.id (Machine.eventId "m" Unknown reopened) ]
        , test "an event with no transition from the current state has no id" <|
            \_ ->
                Machine.eventId "m" Finish { loop | current = "done" } |> Expect.equal ""
        , test "an event that is not enabled in the current state has no id" <|
            \_ ->
                let
                    ambiguous =
                        { loop | transitions = loop.transitions ++ [ { from = "ready", to = "done", event = Finish, label = "Finish again" } ] }

                    terminal =
                        { loop | states = List.map (\s -> { s | terminal = True }) loop.states }
                in
                Expect.all
                    [ \_ -> Machine.eventId "m" Finish ambiguous |> Expect.equal ""
                    , \_ -> Machine.eventId "m" Finish terminal |> Expect.equal ""
                    ]
                    ()
        , test "two transitions with the same event draw distinct ids" <|
            \_ ->
                let
                    ambiguous =
                        { loop | transitions = loop.transitions ++ [ { from = "ready", to = "done", event = Finish, label = "Finish again" } ] }
                in
                Machine.view [ Machine.id "m", Machine.onTransition Send ] ambiguous
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "button", S.containing [ S.text "Finish → Done" ] ] >> Query.has [ S.id "m-event-1" ]
                        , Query.find [ S.tag "button", S.containing [ S.text "Finish again → Done" ] ] >> Query.has [ S.id "m-event-3" ]
                        ]
        , test "every button id is drawn once" <|
            \_ ->
                let
                    html =
                        Machine.view [ Machine.id "m", Machine.onTransition Send ] { loop | states = loop.states ++ loop.states }
                            |> Query.fromHtml
                in
                Expect.all
                    (List.map (\n _ -> html |> Query.findAll [ S.id ("m-event-" ++ String.fromInt n) ] |> Query.count (Expect.equal 1)) [ 0, 1, 2 ])
                    ()
        , test "eventId gives a different id for every enabled button" <|
            \_ ->
                let
                    ids =
                        List.concatMap
                            (\s -> List.map (\event -> Machine.eventId "m" event { loop | current = s.id }) [ Finish, Unknown ])
                            loop.states
                            |> List.filter ((/=) "")
                in
                List.length ids |> Expect.equal (List.length (dedupe ids))
        , test "without a machine id the buttons have no id" <|
            \_ ->
                Machine.view [ Machine.onTransition Send ] loop
                    |> Query.fromHtml
                    |> Expect.all
                        (List.map
                            (\candidate -> Query.hasNot [ S.id candidate ])
                            [ "m-event-0", "m-event-1", "m-event-2", "state-machine-Ready-event-1", "state-machine-Ready-event-2" ]
                        )
        , test "the reason id uses the same number as the button id" <|
            \_ ->
                Machine.view [ Machine.id "m", Machine.onTransition Send, Machine.notAllowed Finish "Needs an approver" ] loop
                    |> Query.fromHtml
                    |> Query.find [ S.id "m-event-1" ]
                    |> Query.has [ S.attribute (attr "aria-describedby" "m-reason-1") ]
        , test "with an id the machine can take focus" <|
            \_ ->
                Machine.view [ Machine.id "m" ] loop
                    |> Query.fromHtml
                    |> Query.has [ S.id "m", S.attribute (Attr.tabindex -1) ]
        , test "without an id the machine takes no focus" <|
            \_ ->
                Machine.view [] loop
                    |> Query.fromHtml
                    |> Query.hasNot [ S.attribute (Attr.tabindex -1) ]
        ]


dedupe : List String -> List String
dedupe list =
    List.foldl
        (\x acc ->
            if List.member x acc then
                acc

            else
                x :: acc
        )
        []
        list


attr : String -> String -> Html.Attribute msg
attr name value =
    Attr.attribute name value
