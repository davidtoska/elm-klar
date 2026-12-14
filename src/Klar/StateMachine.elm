module Klar.StateMachine exposing (Machine, State, Transition, transition, view, Attribute, settings, onTransition, notAllowed, id)

{-| A small state machine diagram with enabled event buttons and explicit returns.

Use when: inspecting a step's lifecycle or letting a person trigger valid state events.
Do not use when: modelling a multi-step process; use `Klar.Workflow`.

    import Klar.StateMachine as Machine

    lifecycle =
        { states = [ { id = "draft", label = "Draft", terminal = False }, { id = "ready", label = "Ready", terminal = True } ]
        , transitions = [ { from = "draft", to = "ready", event = "Approve" } ]
        , current = "draft"
        }

    Machine.view [ Machine.onTransition SendEvent ] lifecycle

The host owns state and persistence. `transition` only accepts events from the
current nonterminal state with exactly one matching transition to a known state.

`Machine`, `State` and `Transition` are a closed vocabulary that the application reads
and writes, for example to store the machine with your own encoder. Adding a field is a
major release.

Read-only: leave out `onTransition`. Every event button is then drawn disabled and
nothing is sent. To block single events with a reason while the rest stay usable,
add `notAllowed event reason` (the event name is the one in the `Transition`).

    -- the whole machine read-only
    Machine.view [] lifecycle

    -- one event blocked, with the reason shown and announced
    Machine.view
        [ Machine.onTransition SendEvent
        , Machine.notAllowed "Approve" "Needs an approver"
        ]
        lifecycle

@docs Machine, State, Transition, transition, view, Attribute, settings, onTransition, notAllowed, id

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


{-| Application-owned states, transitions and the current state identifier.
-}
type alias Machine id =
    { states : List (State id), transitions : List (Transition id), current : id }


{-| A named state. Terminal states do not offer events.
-}
type alias State id =
    { id : id, label : String, terminal : Bool }


{-| An event-labelled arrow between states.
-}
type alias Transition id =
    { from : id, to : id, event : String }


{-| Return the new machine for a valid, unambiguous event, otherwise `Nothing`.
-}
transition : String -> Machine id -> Maybe (Machine id)
transition event machine =
    let
        active =
            List.filter (\s -> s.id == machine.current) machine.states
    in
    case ( active, List.filter (\t -> t.from == machine.current && t.event == event) machine.transitions ) of
        ( [ state ], [ t ] ) ->
            if not state.terminal && List.length (List.filter (\s -> s.id == t.to) machine.states) == 1 then
                Just { machine | current = t.to }

            else
                Nothing

        _ ->
            Nothing


{-| Language and event callback settings.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { locale : Locale, onTransition : Maybe (String -> msg), notAllowed : List ( String, String ), id : Maybe String }


{-| The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\c -> { c | locale = Settings.locale given })


{-| Receive an enabled event name. The host validates and applies it.
-}
onTransition : (String -> msg) -> Attribute msg
onTransition value =
    Attribute (\c -> { c | onTransition = Just value })


{-| Mark the transition with this event name as not allowed right now, with a
short reason that is drawn under the button. The button looks disabled and
stays focusable (`aria-disabled="true"`, never the `disabled` attribute), the
reason is its `aria-describedby`, and pressing it (mouse, Enter or Space) sends
no message. Several calls mark several events; the last reason for an event
wins. It only affects an event that would otherwise be enabled (from the
current state, with `onTransition` set), so the current-state rules are
unchanged. An event name that matches no transition of the current state is
ignored. With two machines on one page, give each its own `id`.

    Machine.view
        [ Machine.onTransition SendEvent
        , Machine.notAllowed "Approve" "Needs an approver"
        ]
        lifecycle

-}
notAllowed : String -> String -> Attribute msg
notAllowed event reason =
    Attribute (\c -> { c | notAllowed = ( event, reason ) :: c.notAllowed })


{-| The DOM id of the machine, unique on the page. The reasons of `notAllowed`
build their ids from it (`<id>-reason-<n>`, which `aria-describedby` points at).
Without it the machine has no id and the reason ids are built from the label of
the current state, which is unique unless two machines on one page are in the
same state: give each machine its own `id` when a page shows the same machine twice.
-}
id : String -> Attribute msg
id value =
    Attribute (\c -> { c | id = Just value })


{-| Draw the states in a wrapping strip, outgoing arrows, enabled events and
the reasons of events that are not allowed.
State names, arrow destinations and current/terminal markers are visible text.
-}
view : List (Attribute msg) -> Machine id -> Html msg
view attributes machine =
    let
        c =
            List.foldl (\(Attribute f) acc -> f acc) { locale = Locale.default, onTransition = Nothing, notAllowed = [], id = Nothing } attributes

        tr en nb =
            Locale.pick c.locale { en = en, nb = nb }

        labelOf stateId =
            List.filter (\s -> s.id == stateId) machine.states |> List.head |> Maybe.map .label |> Maybe.withDefault "?"

        sanitise text =
            String.map
                (\ch ->
                    if Char.isAlphaNum ch then
                        ch

                    else
                        '-'
                )
                text

        eventView state index t =
            let
                unavailable =
                    state.id /= machine.current || transition t.event machine == Nothing || c.onTransition == Nothing

                reason =
                    if unavailable then
                        Nothing

                    else
                        List.filter (\( event, _ ) -> event == t.event) c.notAllowed |> List.head |> Maybe.map Tuple.second

                -- Without an id: built from the current state's label, so two
                -- machines in different states do not share reason ids.
                prefix =
                    case c.id of
                        Just given ->
                            given

                        Nothing ->
                            "klar-state-machine-" ++ sanitise (labelOf machine.current)

                reasonId =
                    prefix ++ "-reason-" ++ String.fromInt index

                click =
                    case ( reason, c.onTransition ) of
                        ( Nothing, Just send ) ->
                            [ Button.onClick (send t.event) ]

                        _ ->
                            []
            in
            Html.div [ Attr.class "klar-state-machine__event" ]
                [ Button.view
                    ([ Button.ghost, Button.small, Button.disabled unavailable, Button.ariaDisabled (reason /= Nothing) ]
                        ++ click
                        ++ (case reason of
                                Just _ ->
                                    [ Button.htmlAttrs [ Attr.attribute "aria-describedby" reasonId ] ]

                                Nothing ->
                                    []
                           )
                    )
                    (t.event ++ " → " ++ labelOf t.to)
                , case reason of
                    Just text ->
                        Html.small [ Attr.id reasonId, Attr.class "klar-state-machine__reason" ] [ Html.text text ]

                    Nothing ->
                        Html.text ""
                ]

        stateView state =
            Html.li
                ([ Attr.classList [ ( "klar-state-machine__state", True ), ( "klar-state-machine__state--current", state.id == machine.current ) ] ]
                    ++ (if state.id == machine.current then
                            [ Attr.attribute "aria-current" "step" ]

                        else
                            []
                       )
                )
                [ Html.strong [] [ Html.text state.label ]
                , Html.small []
                    [ Html.text
                        (if state.terminal then
                            tr "Terminal" "Sluttilstand"

                         else if state.id == machine.current then
                            tr "Current state" "Gjeldende tilstand"

                         else
                            ""
                        )
                    ]
                , Html.div [ Attr.class "klar-state-machine__events" ]
                    (List.filter (\t -> t.from == state.id) machine.transitions
                        |> List.indexedMap (eventView state)
                    )
                ]
    in
    Html.section [ Attr.class "klar-state-machine", Internal.attrMaybe Attr.id c.id, Attr.attribute "aria-label" (tr "State machine" "Tilstandsmaskin") ]
        [ Html.p [ Attr.attribute "role" "status", Attr.attribute "aria-live" "polite" ] [ Html.text (tr "Current state: " "Gjeldende tilstand: " ++ labelOf machine.current) ]
        , Html.ol [ Attr.class "klar-state-machine__states" ] (List.map stateView machine.states)
        ]
