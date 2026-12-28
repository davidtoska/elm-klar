module Klar.StateMachine exposing (Machine, State, Transition, transition, view, Attribute, settings, onTransition, notAllowed, noCurrent, id, eventId)

{-| A small state machine diagram with enabled event buttons and explicit returns.

Use when: inspecting a step's lifecycle or letting a person trigger valid state events.
Do not use when: modelling a multi-step process; use `Klar.Workflow`.

Events are values of the application's own type, kept apart from the text on
their buttons: `onTransition` sends the `event` of a transition, never its
`label`, so the labels (like the state labels) are built in the person's
language while the events stay the same. Events are compared with `==`: use a
custom type of your own (it need not be `comparable`, but must not hold
functions). The model keeps only the current state id; build the machine from
it with the labels in the language of the settings:

    import Klar.Locale as Locale exposing (Locale)
    import Klar.StateMachine as Machine

    type Event
        = Approve

    lifecycle : Locale -> String -> Machine.Machine String Event
    lifecycle locale current =
        let
            tr nb en =
                Locale.pick locale { nb = nb, en = en }
        in
        { states = [ { id = "draft", label = tr "Utkast" "Draft", terminal = False }, { id = "ready", label = tr "Klar" "Ready", terminal = True } ]
        , transitions = [ { from = "draft", to = "ready", event = Approve, label = tr "Godkjenn" "Approve" } ]
        , current = current
        }

    -- update: apply the event, then store and save the new state id
    SendEvent event ->
        case Machine.transition event (lifecycle (Settings.locale model.settings) model.status) of
            Just next ->
                ( { model | status = next.current }, saveStatus next.current )

            Nothing ->
                ( model, Cmd.none )

    -- view
    Machine.view [ Machine.settings model.settings, Machine.onTransition SendEvent ]
        (lifecycle (Settings.locale model.settings) model.status)

The host owns state and persistence. `transition` only accepts events from the
current nonterminal state with exactly one matching transition to a known state;
it ignores the labels.

`Machine`, `State` and `Transition` are a closed vocabulary that the application reads
and writes, for example to store the machine with your own encoder. Adding a field is a
major release.

A diagram with no current state (an editor, a template preview): add `noCurrent`.

Read-only: leave out `onTransition`. Every event button is then drawn disabled and
nothing is sent. To block single events with a reason while the rest stay usable,
add `notAllowed event reason` (the event is the one in the `Transition`).

    -- the whole machine read-only
    Machine.view [ Machine.settings model.settings ] (lifecycle (Settings.locale model.settings) model.status)

    -- one event blocked, with the reason shown and announced
    Machine.view
        [ Machine.settings model.settings
        , Machine.onTransition SendEvent
        , Machine.notAllowed Approve "Needs an approver"
        ]
        (lifecycle (Settings.locale model.settings) model.status)

**The label is a verb.** A button shows the label, an arrow and the name of the target
state: `label = "Approve"` to the state "Ready" gives "Approve → Ready". Name the
action, never the target state ("Ready" gives "Ready → Ready"). A long text wraps
inside the box of its state.

**An event that asks first** opens a [Klar.ConfirmDialog](Klar-ConfirmDialog) with the
pressed button as its opener. The button's DOM id comes from two functions here: give
the machine an `id`, and pass `Machine.eventId "order-lifecycle" Cancel machine` to
`ConfirmDialog.open`. The whole wiring is at `eventId`.

@docs Machine, State, Transition, transition, view, Attribute, settings, onTransition, notAllowed, noCurrent, id, eventId

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)


{-| Application-owned states, transitions and the current state identifier.
`id` is the type of the state ids and `event` the type of the events, both the
application's own.
-}
type alias Machine id event =
    { states : List (State id), transitions : List (Transition id event), current : id }


{-| A named state. Terminal states do not offer events. Each state id is listed
once; a repeated one draws its events only under its first entry.
-}
type alias State id =
    { id : id, label : String, terminal : Bool }


{-| An arrow between states. `event` is what `onTransition` sends and what
`transition` and `notAllowed` match (with `==`, so a value of your own type
without functions); `label` is the text of its button, in the person's language.

Write the label as a verb, what the person does: the button shows
`<label> → <label of the target state>`, so "Approve" to the state "Ready" is drawn
"Approve → Ready", while the name of the state as label repeats it ("Ready → Ready").

    { from = "draft", to = "ready", event = Approve, label = "Approve" }

The accessible name of the button
spells the arrow as a word in the language of the settings (`<label> to <target>`,
`<label> til <target>`), so a screen reader does not say "right arrow". The DOM id
of the button, the opener of a dialog that the event opens, is `eventId`.

States are told apart with `==`, so a state id (and an event) must be a value of
your own type without functions; two ids that compare equal are the same state.

-}
type alias Transition id event =
    { from : id, to : id, event : event, label : String }


{-| Return the new machine for a valid, unambiguous event, otherwise `Nothing`.
-}
transition : event -> Machine id event -> Maybe (Machine id event)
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
type Attribute event msg
    = Attribute (Config event msg -> Config event msg)


type alias Config event msg =
    { locale : Locale, onTransition : Maybe (event -> msg), notAllowed : List ( event, String ), id : Maybe String, noCurrent : Bool }


{-| The settings of the application (`Klar.Settings`): the language of the built-in text and numbers, English by default.
-}
settings : Settings -> Attribute event msg
settings given =
    Attribute (\c -> { c | locale = Settings.locale given })


{-| Receive the event of an enabled transition (its `event`, never its label).
The host validates and applies it, for example with `transition`.
-}
onTransition : (event -> msg) -> Attribute event msg
onTransition value =
    Attribute (\c -> { c | onTransition = Just value })


{-| Mark the transition with this event as not allowed right now, with a
short reason that is drawn under the button. The button looks disabled and
stays focusable (`aria-disabled="true"`, never the `disabled` attribute), the
reason is its `aria-describedby`, and pressing it (mouse, Enter or Space) sends
no message. Several calls mark several events; the last reason for an event
wins. It only affects an event that would otherwise be enabled (from the
current state, with `onTransition` set), so the current-state rules are
unchanged. An event that matches no transition of the current state is
ignored. With two machines on one page, give each its own `id`.

    Machine.view
        [ Machine.settings model.settings
        , Machine.onTransition SendEvent
        , Machine.notAllowed Approve "Needs an approver"
        ]
        (lifecycle (Settings.locale model.settings) model.status)

-}
notAllowed : event -> String -> Attribute event msg
notAllowed event reason =
    Attribute (\c -> { c | notAllowed = ( event, reason ) :: c.notAllowed })


{-| Draws the whole machine with no state as the current one, for a workflow
editor or a preview of a template. The `current` of the `Machine` is ignored
(give any state id, such as the first): no state is marked "Current state" or
`aria-current`, the "Current state: ..." line (a live region) is empty, and every event button is
drawn disabled, so `onTransition` and `notAllowed` have nothing to act on and there
is no event to pass to `eventId`. Terminal
states are still marked. By default the `current` state is marked.

    Machine.view [ Machine.settings model.settings, Machine.noCurrent ]
        (lifecycle (Settings.locale model.settings) "draft")

-}
noCurrent : Attribute event msg
noCurrent =
    Attribute (\c -> { c | noCurrent = True })


{-| The DOM id of the machine, unique on the page. With it the machine can take
focus (`tabindex` -1, for `Klar.focus`) and every event button has an id of its
own (`eventId`). The reasons of `notAllowed` build their ids from it
(`<id>-reason-<n>`, which `aria-describedby` points at); `n` is the place of the
transition in `transitions`, as in `<id>-event-<n>`.
Without it the machine and its event buttons have no id and the reason ids are built from the label of
the current state, which is unique unless two machines on one page are in the
same state: give each machine its own `id` when a page shows the same machine twice.
-}
id : String -> Attribute event msg
id value =
    Attribute (\c -> { c | id = Just value })


{-| The DOM id of the button of this event in the current state, for the machine
with this `id` (the same `String` as `Machine.id`; without that attribute the
buttons have no id). It is `""` when the event is not enabled in the current state
(no transition with it, a terminal state, or two transitions with it: the rules of
`transition`), which `Modal.open` and `ConfirmDialog.open` read as "no opener". The
id follows the place of the transition in `transitions` (`<id>-event-<n>`), not its
label, so it stays the same when the language changes. Build `transitions` in a
fixed order: to block an event for now, use `notAllowed`, not a list that leaves the
transition out, or the ids move to other buttons.

Give it to `ConfirmDialog.open` when an event asks first: when the person cancels,
focus goes back to the button they pressed. After a confirmed event the machine is
in the next state, where that button is disabled (unless the event leads back to
the same state) and cannot take focus back: send focus to the machine itself with
`Klar.focus`, which is a sound place in both cases.

    import Klar
    import Klar.ConfirmDialog as ConfirmDialog
    import Klar.Settings as Settings
    import Klar.StateMachine as Machine

    type Event
        = Cancel

    -- model:   confirm : ConfirmDialog.State   (ConfirmDialog.init "cancel-dialog")
    --          pending : Maybe Event

    SendEvent Cancel ->
        let
            ( dialog, cmd ) =
                ConfirmDialog.open
                    (Machine.eventId "order-lifecycle" Cancel (lifecycle (Settings.locale model.settings) model.status))
                    model.confirm
        in
        ( { model | confirm = dialog, pending = Just Cancel }, Cmd.map ConfirmMsg cmd )

    -- onConfirm: setBusy and save the pending event; the answer is Saved

    Saved (Ok next) ->
        let
            ( dialog, cmd ) =
                ConfirmDialog.close model.confirm
        in
        ( { model | confirm = dialog, pending = Nothing, status = next }
        , Cmd.batch [ Cmd.map ConfirmMsg cmd, Klar.focus "order-lifecycle" NoOp ]
        )

    -- view
    Machine.view
        [ Machine.id "order-lifecycle"
        , Machine.settings model.settings
        , Machine.onTransition SendEvent
        ]
        (lifecycle (Settings.locale model.settings) model.status)

-}
eventId : String -> event -> Machine id event -> String
eventId machineId event machine =
    if transition event machine == Nothing then
        ""

    else
        List.indexedMap Tuple.pair machine.transitions
            |> List.filter (\( _, t ) -> t.from == machine.current && t.event == event)
            |> List.head
            |> Maybe.map (\( index, _ ) -> eventButtonId machineId index)
            |> Maybe.withDefault ""


eventButtonId : String -> Int -> String
eventButtonId machineId index =
    machineId ++ "-event-" ++ String.fromInt index


{-| Draw the states in a wrapping strip, outgoing arrows, enabled events and
the reasons of events that are not allowed.
State names, arrow destinations and current/terminal markers are visible text.
-}
view : List (Attribute event msg) -> Machine id event -> Html msg
view attributes machine =
    let
        c =
            List.foldl (\(Attribute f) acc -> f acc) { locale = Locale.default, onTransition = Nothing, notAllowed = [], id = Nothing, noCurrent = False } attributes

        tr en nb =
            Locale.pick c.locale { en = en, nb = nb }

        -- with noCurrent no state is the current one
        isCurrent stateId =
            not c.noCurrent && stateId == machine.current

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

        eventView state ( position, t ) =
            let
                unavailable =
                    not (isCurrent state.id) || transition t.event machine == Nothing || c.onTransition == Nothing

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
                            "state-machine-" ++ sanitise (labelOf machine.current)

                reasonId =
                    prefix ++ "-reason-" ++ String.fromInt position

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
                        ++ (case c.id of
                                Just given ->
                                    [ Button.id (eventButtonId given position) ]

                                Nothing ->
                                    []
                           )
                        ++ click
                        ++ [ Button.htmlAttrs [ Attr.attribute "aria-label" (t.label ++ " " ++ tr "to" "til" ++ " " ++ labelOf t.to) ] ]
                        ++ (case reason of
                                Just _ ->
                                    [ Button.htmlAttrs [ Attr.attribute "aria-describedby" reasonId ] ]

                                Nothing ->
                                    []
                           )
                    )
                    (t.label ++ " → " ++ labelOf t.to)
                , case reason of
                    Just text ->
                        Html.small [ Attr.id reasonId, Attr.class "klar-state-machine__reason" ] [ Html.text text ]

                    Nothing ->
                        Html.text ""
                ]

        -- a state id listed twice draws its events once, under its first entry,
        -- so no button id is drawn twice
        stateView place state =
            Html.li
                ([ Attr.classList
                    [ ( "klar-state-machine__state", True )
                    , ( "klar-state-machine__state--current", isCurrent state.id )
                    , ( "klar-state-machine__state--events", List.any (\t -> t.from == state.id) machine.transitions )
                    ]
                 ]
                    ++ (if isCurrent state.id then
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

                         else if isCurrent state.id then
                            tr "Current state" "Gjeldende tilstand"

                         else
                            ""
                        )
                    ]
                , Html.div [ Attr.class "klar-state-machine__events" ]
                    (if List.any (\s -> s.id == state.id) (List.take place machine.states) then
                        []

                     else
                        List.indexedMap Tuple.pair machine.transitions
                            |> List.filter (\( _, t ) -> t.from == state.id)
                            |> List.map (eventView state)
                    )
                ]
    in
    Html.section [ Attr.class "klar-state-machine", Internal.idMaybe c.id, Internal.attrIf (c.id /= Nothing) (Attr.tabindex -1), Attr.attribute "aria-label" (tr "State machine" "Tilstandsmaskin") ]
        [ -- the live region is always drawn, so a later change of state is announced
          Html.p [ Attr.attribute "role" "status", Attr.attribute "aria-live" "polite" ]
            [ if c.noCurrent then
                Html.text ""

              else
                Html.text (tr "Current state: " "Gjeldende tilstand: " ++ labelOf machine.current)
            ]
        , Html.ol [ Attr.class "klar-state-machine__states" ] (List.indexedMap stateView machine.states)
        ]
