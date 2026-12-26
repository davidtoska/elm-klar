module Page.Automation exposing (Msg, Out(..), State, Target(..), init, open, update, view)

{-| The automation wizard (screen 20), `/automations/new` and `/automations/:id`: four steps,
When (kind, event), Conditions (a `RuleBuilder` with the number of tickets the server counts),
Actions (ordered rows) and Review (the rule as a sentence, a dry run on the first ten tickets).
A server 422 on an action lands on the Actions step, on a row.
-}

import Api
import Api.Automations as Automations exposing (Automation, Options)
import Copy
import Copy.Names as Names
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stepper as Stepper
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.AutomationReview as AutomationReview
import Route


type Target
    = New
    | Edit Int


type Out
    = Stay
    | Expired
    | Done String
    | Cancelled


type Step
    = When
    | Conditions
    | Actions
    | Review


type alias ActionFields =
    { kind : Form.Field (Maybe String)
    , value : Form.Field (Maybe String)
    , note : Form.Field String
    }


type alias ActionValues =
    { kind : String, value : Maybe String, note : Maybe String }


type alias Fields =
    { name : Form.Field String
    , description : Form.Field String
    , kind : Form.Field (Maybe String)
    , event : Form.Field (Maybe String)
    , active : Form.Field Bool
    , conditions : Form.Field Rule.Rule
    , actions : Form.Field (Form.Rows ActionFields)
    }


type alias Values =
    { name : String
    , description : Maybe String
    , kind : String
    , event : Maybe String
    , active : Bool
    , conditions : Maybe Rule.Rule
    , actions : List ActionValues
    }


{-| The kinds whose value is one of a list; "assign round robin" may leave it empty.
-}
needsChoice : String -> Bool
needsChoice kind =
    List.member kind [ "setStatus", "setPriority", "setQueue", "setType", "setTopic", "setWaitingOn", "assignTo", "addTag", "removeTag", "addFollower", "sendReply", "notify" ]


hasChoice : String -> Bool
hasChoice kind =
    needsChoice kind || kind == "assignRoundRobin"


actionForm : Locale -> Form.Form () ActionFields ActionValues
actionForm l =
    let
        kindOf f state =
            Form.get f.kind state |> Maybe.withDefault ""
    in
    Spec.define "action" ActionFields ActionValues
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Handling" "Action") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Verdi" "Value") |> Spec.serverKey "value")
        |> Spec.with (Spec.text (Copy.p l "Notat" "Note") |> Spec.rules [ Validate.maxLength 2000 ] |> Spec.serverKey "note")
        |> Spec.requiredWhen (\f state -> needsChoice (kindOf f state)) .value
        |> Spec.requiredWhen (\f state -> kindOf f state == "addNote") .note
        |> Spec.build


form : Locale -> Form.Form Step Fields Values
form l =
    Spec.define "automation" Fields Values
        |> Spec.step When (\_ -> Copy.p l "Når" "When")
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Copy.p l "Beskrivelse" "Description") |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Type regel" "Kind of rule") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Hendelse" "Event") |> Spec.serverKey "event")
        |> Spec.with (Spec.toggle (Copy.p l "Aktiv" "Active") |> Spec.initial True |> Spec.serverKey "active")
        |> Spec.step Conditions (\_ -> Copy.p l "Betingelser" "Conditions")
        |> Spec.with (Spec.conditions (Copy.p l "Betingelser" "Conditions") (Automations.fields l Automations.emptyOptions) |> Spec.serverKey "conditions")
        |> Spec.step Actions (\_ -> Copy.p l "Handlinger" "Actions")
        |> Spec.with (Spec.rows { label = Copy.p l "Handlinger" "Actions", item = \_ -> Copy.p l "Handling" "Action" } (actionForm l) |> Spec.atLeast 1 |> Spec.atMost 10 |> Spec.serverKey "actions")
        |> Spec.step Review (\_ -> Copy.p l "Se over" "Review")
        |> Spec.requiredWhen (\f state -> Form.get f.kind state == Just "trigger") .event
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


type alias State =
    { form : Form.State Step
    , target : Maybe Target
    , loaded : Remote Automation
    , options : Remote Options
    , partial : Options
    , pending : Int
    , count : Remote Int
    , countSeq : Int
    , dry : Remote Automations.DryRun
    , dryTotal : Int
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Next
    | Back
    | Cancel
    | Retry
    | CountRetry
    | GotLoaded (Result Api.Failure Automation)
    | GotPairs String (Result Api.Failure (List ( String, String )))
    | GotCount Int (Result Api.Failure Int)
    | GotDry (Result Api.Failure Automations.DryRun)
    | Saved Submission.Ticket (Result Api.Failure Automation)


init : Locale -> State
init l =
    { form = Form.init (form l)
    , target = Nothing
    , loaded = Remote.NotAsked
    , options = Remote.NotAsked
    , partial = Automations.emptyOptions
    , pending = 0
    , count = Remote.NotAsked
    , countSeq = 0
    , dry = Remote.NotAsked
    , dryTotal = 0
    , key = Nothing
    , writes = 0
    }


open : Locale -> Target -> State -> ( State, Cmd Msg )
open l target state =
    let
        fresh =
            init l

        common =
            Automations.optionRequests l GotPairs

        base =
            { fresh | target = Just target, options = Remote.Loading, pending = List.length common, writes = state.writes }
    in
    case target of
        New ->
            ( base, Cmd.batch common )

        Edit id ->
            ( { base | loaded = Remote.Loading }
            , Cmd.batch (Api.get l ("/api/automations/" ++ String.fromInt id) Automations.automation GotLoaded :: common)
            )


fill : Locale -> Automation -> Form.State Step -> Form.State Step
fill l a state =
    let
        f =
            fields l
    in
    state
        |> Form.set f.name a.name
        |> Form.set f.description a.description
        |> Form.set f.kind (Just a.kind)
        |> Form.set f.event
            (if String.isEmpty a.event then
                Nothing

             else
                Just a.event
            )
        |> Form.set f.active a.active
        |> Form.set f.conditions (Automations.fromWire a.combinator a.conditions)
        |> Form.fillRows f.actions
            (\x row ->
                if x.kind == "addNote" then
                    Form.set row.kind (Just x.kind) >> Form.set row.note x.value

                else
                    Form.set row.kind (Just x.kind) >> Form.set row.value (Just x.value)
            )
            a.actions
        |> Form.markClean


{-| The conditions that have their value. The builder's sentence leaves the others out, so the
number of tickets does too.
-}
settled : Locale -> State -> Form.State Step -> Rule.Rule
settled l state =
    Form.get (fields l).conditions >> Rule.settled (Automations.fields l (choicesOf l state))


{-| What there is to choose from. What the rule has already stays among the choices, also when this
person may not see it.
-}
choicesOf : Locale -> State -> Options
choicesOf l state =
    Remote.withDefault Automations.emptyOptions state.options
        |> (Remote.toMaybe state.loaded |> Maybe.map (Automations.withHidden (Automations.notListed l)) |> Maybe.withDefault identity)


{-| What the form holds now, read without checking it.
-}
draft : Locale -> Form.State Step -> { name : String, description : String, kind : String, event : String, active : Bool, actions : List Automations.Action, rule : Rule.Rule }
draft l state =
    let
        f =
            fields l

        action row =
            let
                kind =
                    Form.get row.kind state |> Maybe.withDefault ""
            in
            { kind = kind
            , value =
                if kind == "addNote" then
                    Form.get row.note state

                else
                    Form.get row.value state |> Maybe.withDefault ""
            }
    in
    { name = Form.get f.name state
    , description = Form.get f.description state
    , kind = Form.get f.kind state |> Maybe.withDefault ""
    , event = Form.get f.event state |> Maybe.withDefault ""
    , active = Form.get f.active state
    , actions = List.map action (Form.rowFields f.actions state)
    , rule = Form.get f.conditions state
    }


previewBody : Locale -> State -> Form.State Step -> E.Value
previewBody l state next =
    Automations.encode (draft l next) (settled l state next) 0


countCmd : Locale -> Int -> State -> Form.State Step -> Cmd Msg
countCmd l seq state next =
    Api.write l "POST" "" "/api/automations/match-count" (previewBody l state next) Automations.decodeCount (GotCount seq)


expired : Api.Failure -> Out
expired error =
    if error.status == 401 then
        Expired

    else
        Stay


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    let
        f =
            fields l
    in
    case msg of
        FormMsg inner ->
            let
                ( updated, cmd ) =
                    Form.update (form l) inner state.form

                moved =
                    resetValues l state.form updated

                changed =
                    settled l state moved /= settled l state state.form

                counting =
                    Form.currentStep (form l) moved == Just Conditions && changed
            in
            ( { state
                | form = moved
                , key = Nothing
                , countSeq =
                    if counting then
                        state.countSeq + 1

                    else
                        state.countSeq
                , count =
                    if counting then
                        Remote.refresh state.count

                    else
                        state.count
              }
            , Cmd.batch [ Cmd.map FormMsg cmd, countIf counting l (state.countSeq + 1) state moved ]
            , Stay
            )

        Back ->
            let
                ( moved, cmd ) =
                    Form.back (form l) state.form
            in
            ( { state | form = moved }, Cmd.map FormMsg cmd, Stay )

        Next ->
            let
                next =
                    Form.advance (form l) state.form

                step =
                    Form.currentStep (form l) next.state

                entering =
                    step /= Form.currentStep (form l) state.form
            in
            case next.submit of
                Just _ ->
                    save l seed next state

                Nothing ->
                    ( { state
                        | form = next.state
                        , countSeq = state.countSeq + 1
                        , count =
                            if entering && step == Just Conditions then
                                Remote.refresh state.count

                            else
                                state.count
                        , dry =
                            if entering && step == Just Review then
                                Remote.Loading

                            else
                                state.dry
                      }
                    , Cmd.batch
                        [ Cmd.map FormMsg next.cmd
                        , countIf (entering && step == Just Conditions) l (state.countSeq + 1) state next.state
                        , if entering && step == Just Review then
                            dryCmd l seed state next.state

                          else
                            Cmd.none
                        ]
                    , Stay
                    )

        CountRetry ->
            ( { state | count = Remote.refresh state.count, countSeq = state.countSeq + 1 }, countCmd l (state.countSeq + 1) state state.form, Stay )

        GotCount seq (Ok n) ->
            if seq == state.countSeq then
                ( { state | count = Remote.settle state.count (Ok n) }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        GotCount seq (Err error) ->
            if seq == state.countSeq then
                ( { state | count = Remote.settle state.count (Err error.problem) }, Cmd.none, expired error )

            else
                ( state, Cmd.none, Stay )

        GotDry (Ok dry) ->
            ( { state | dry = Remote.settle state.dry (Ok dry) }, Cmd.none, Stay )

        GotDry (Err error) ->
            ( { state | dry = Remote.settle state.dry (Err error.problem) }, Cmd.none, expired error )

        Saved ticket (Ok saved) ->
            let
                ( finished, cmd ) =
                    Form.finish ticket (Ok saved.name) (form l) state.form
            in
            ( { state | form = Form.markClean finished, key = Nothing }, Cmd.map FormMsg cmd, Done saved.name )

        Saved ticket (Err error) ->
            let
                ( finished, cmd ) =
                    Form.finish ticket (Err (Api.toSubmission error)) (form l) state.form
            in
            ( { state | form = finished }, Cmd.map FormMsg cmd, expired error )

        GotLoaded (Ok a) ->
            ( { state | loaded = Remote.settle state.loaded (Ok a), form = fill l a state.form }, Cmd.none, Stay )

        GotLoaded (Err error) ->
            ( { state | loaded = Remote.settle state.loaded (Err error.problem) }, Cmd.none, expired error )

        GotPairs name (Ok pairs) ->
            let
                partial =
                    Automations.withPair name pairs state.partial

                pending =
                    state.pending - 1
            in
            ( { state
                | partial = partial
                , pending = pending
                , options =
                    if pending == 0 then
                        Remote.settle state.options (Ok partial)

                    else
                        state.options
              }
            , Cmd.none
            , Stay
            )

        GotPairs _ (Err error) ->
            ( { state | options = Remote.settle state.options (Err error.problem) }, Cmd.none, expired error )

        Cancel ->
            ( state, Cmd.none, Cancelled )

        Retry ->
            state.target
                |> Maybe.map (\target -> open l target state |> (\( next, cmd ) -> ( next, cmd, Stay )))
                |> Maybe.withDefault ( state, Cmd.none, Stay )


{-| When a row's kind changes its old value no longer fits: it is cleared, problem and all.
-}
resetValues : Locale -> Form.State Step -> Form.State Step -> Form.State Step
resetValues l before after =
    List.foldl
        (\row acc ->
            if Form.get row.kind acc /= Form.get row.kind before then
                acc |> Form.set row.value Nothing |> Form.set row.note ""

            else
                acc
        )
        after
        (Form.rowFields (fields l).actions after)


countIf : Bool -> Locale -> Int -> State -> Form.State Step -> Cmd Msg
countIf yes l seq state next =
    if yes then
        countCmd l seq state next

    else
        Cmd.none


dryCmd : Locale -> String -> State -> Form.State Step -> Cmd Msg
dryCmd l seed state next =
    Api.write l "POST" (seed ++ "-dry-" ++ String.fromInt (state.countSeq + 1)) "/api/automations/dry-run" (previewBody l state next) Automations.decodeDryRun GotDry


save : Locale -> String -> { a | state : Form.State Step, cmd : Cmd Form.Msg } -> State -> ( State, Cmd Msg, Out )
save l seed next state =
    let
        attempt =
            Form.submit l (form l) next.state
    in
    case attempt.request of
        Nothing ->
            ( { state | form = attempt.state }, Cmd.map FormMsg (Cmd.batch [ next.cmd, attempt.cmd ]), Stay )

        Just request ->
            let
                ( key, writes ) =
                    case state.key of
                        Just existing ->
                            ( existing, state.writes )

                        Nothing ->
                            ( seed ++ "-automation-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                version =
                    Remote.toMaybe state.loaded |> Maybe.map .version |> Maybe.withDefault 0

                ( method, path ) =
                    case state.target of
                        Just (Edit id) ->
                            ( "PUT", "/api/automations/" ++ String.fromInt id )

                        _ ->
                            ( "POST", "/api/automations" )

                d =
                    draft l attempt.state
            in
            ( { state | form = attempt.state, key = Just key, writes = writes }
            , Cmd.batch
                [ Cmd.map FormMsg (Cmd.batch [ next.cmd, attempt.cmd ])
                , Api.write l method key path (Automations.encode { d | actions = List.map (\x -> { kind = x.kind, value = Maybe.withDefault "" (valueOf x) }) request.values.actions } d.rule version) Automations.automation (Saved request.ticket)
                ]
            , Stay
            )


valueOf : ActionValues -> Maybe String
valueOf x =
    if x.kind == "addNote" then
        x.note

    else
        x.value



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        title =
            case state.target of
                Just (Edit _) ->
                    Copy.p l "Rediger automatisering" "Edit automation"

                _ ->
                    Copy.p l "Ny automatisering" "New automation"

        ready =
            case state.target of
                Just (Edit _) ->
                    Remote.map2 (\_ _ -> ()) state.loaded state.options

                _ ->
                    Remote.map (\_ -> ()) state.options
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title title, PageHeader.backLink (Route.back l Route.Automations) ]
        , Layout.stack [ Layout.gap 4, Layout.id "automation-form-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "automation-form-region", RemoteView.loadingLabel (Copy.p l "Laster" "Loading"), RemoteView.settings settings ]
                ready
                (\_ -> [ wizard settings (choicesOf l state) state ])
            )
        ]


wizard : Settings -> Options -> State -> Html Msg
wizard settings options state =
    let
        l =
            Settings.locale settings

        bound =
            Form.bind l FormMsg (form l) state.form

        step =
            Form.currentStep (form l) state.form |> Maybe.withDefault When

        last =
            step == Review
    in
    Card.view []
        [ FormLayout.view [ FormLayout.id "automation-form", FormLayout.onSubmit Next, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Automatisering" "Automation") ]
            [ Form.summary bound
            , Form.stepper bound [ Stepper.ariaLabel (Copy.p l "Trinn" "Steps") ]
            , Form.stepBody bound (stepContent settings options state step)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "automation-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.secondary, Button.id "automation-back", Button.onClick Back, Button.disabled (step == When), Button.settings settings ] (Copy.p l "Tilbake" "Back")
                , Button.view
                    [ Button.primary
                    , Button.submit
                    , Button.id (stepButton last "automation-save" "automation-next")
                    , Button.loading (Submission.status (Form.submission state.form) == FormLayout.Submitting)
                    , Button.settings settings
                    ]
                    (stepButton last (Copy.p l "Lagre" "Save") (Copy.p l "Neste" "Next"))
                ]
            ]
        ]


stepButton : Bool -> a -> a -> a
stepButton last whenLast otherwise =
    if last then
        whenLast

    else
        otherwise


stepContent : Settings -> Options -> State -> Step -> List (Html Msg)
stepContent settings options state step =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        pick list =
            Remote.Loaded (List.map (\( v, t ) -> Select.option v t) list)
    in
    case step of
        When ->
            [ Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.description [ TextInput.settings settings ]
            , Form.select bound f.kind (pick [ ( "trigger", Automations.kindName l "trigger" ), ( "time", Automations.kindName l "time" ) ]) [ Select.settings settings ]
            , if Form.get f.kind state.form == Just "trigger" then
                Form.select bound f.event (pick (List.map (\e -> ( e, Names.eventName l e )) Automations.events)) [ Select.settings settings ]

              else if Form.get f.kind state.form == Just "time" then
                Text.paragraph (Copy.p l "En tidsregel kjøres hver time. Betingelsene må nevne timer i status eller timer siden kunden skrev." "A time rule runs every hour. Its conditions must name hours in status or hours since the customer wrote.")

              else
                Html.text ""
            , Form.switch bound f.active [ Switch.settings settings ]
            ]

        Conditions ->
            [ Text.paragraph (Copy.p l "Regelen gjelder saker som oppfyller betingelsene. Timer regnes i kalendertid. " "The rule applies to tickets that meet the conditions. Hours are calendar time. " ++ Automations.closedNote l)
            , Form.ruleBuilder bound
                f.conditions
                (Automations.fields l options)
                [ RuleBuilder.maxDepth 1
                , RuleBuilder.noNegation
                , RuleBuilder.matchCount (Remote.map identity state.count)
                , RuleBuilder.onRetry CountRetry
                , RuleBuilder.emptyText (Automations.everyTicket l)
                , RuleBuilder.settings settings
                ]
            ]

        Actions ->
            [ actionRows settings options state ]

        Review ->
            [ review settings (Remote.withDefault Automations.emptyOptions state.options) state ]


actionRows : Settings -> Options -> State -> Html Msg
actionRows settings options state =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        kinds =
            Remote.Loaded (List.map (\k -> Select.option k (Automations.actionName l k)) Automations.actionKinds)

        row i fieldsOfRow =
            let
                kind =
                    Form.get fieldsOfRow.kind state.form |> Maybe.withDefault ""

                values =
                    Remote.Loaded (List.map (\( v, t ) -> Select.option v t) (Automations.actionValueChoices l options kind))

                valueControl =
                    if kind == "addNote" then
                        Form.textInput bound fieldsOfRow.note [ TextInput.settings settings ]

                    else if hasChoice kind then
                        Form.select bound fieldsOfRow.value values [ Select.settings settings ]

                    else
                        Html.text ""
            in
            Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                [ Form.select bound fieldsOfRow.kind kinds [ Select.settings settings ]
                , valueControl
                , Form.moveRowUp bound f.actions i [ Button.settings settings ]
                , Form.moveRowDown bound f.actions i [ Button.settings settings ]
                , Form.removeRow bound f.actions i [ Button.settings settings ]
                ]
    in
    Layout.stack [ Layout.gap 2, Layout.id "automation-actions" ]
        (Text.paragraph (Copy.p l "Utføres i denne rekkefølgen, én til ti." "Done in this order, one to ten.")
            :: List.indexedMap row (Form.rowFields f.actions state.form)
            ++ [ Form.addRow bound f.actions [ Button.secondary, Button.settings settings ] (Copy.p l "Legg til handling" "Add action") ]
        )


review : Settings -> Options -> State -> Html Msg
review settings options state =
    let
        l =
            Settings.locale settings

        d =
            draft l state.form
    in
    AutomationReview.view settings
        { name = d.name
        , when =
            Automations.kindName l d.kind
                ++ (if d.kind == "trigger" then
                        ": " ++ Names.eventName l d.event

                    else
                        ""
                   )
        , sentence = Automations.sentence l options d.rule
        , actions = Automations.summary l options d.actions
        , dry = state.dry
        , retry = Next
        }
