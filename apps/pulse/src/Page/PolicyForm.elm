module Page.PolicyForm exposing (Model, Msg, Values, fill, form, init, isDirty, update, view)

{-| Screen 24, the escalation policy editor: a new policy (`/oncall/policies/new`) or an edited one. The levels are rows:
how long to wait for an answer, and whom to page, whoever is on call in a schedule or one person.
-}

import Api
import Api.OnCall as OnCall exposing (Person)
import Api.OnCallEdit as Edit exposing (PolicyDetail)
import Context exposing (Context, Out(..))
import Copy.OnCall as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Teams



-- THE DECLARATION


type alias Level =
    { target : String, schedule : Maybe Int, person : Maybe Int, wait : Float }


type alias LevelFields =
    { target : Form.Field (Maybe String)
    , schedule : Form.Field (Maybe Int)
    , person : Form.Field (Maybe Int)
    , wait : Form.Field (Maybe Float)
    }


type alias Fields =
    { name : Form.Field String
    , team : Form.Field (Maybe Int)
    , repeat : Form.Field (Maybe Float)
    , levels : Form.Field (Form.Rows LevelFields)
    }


type alias Values =
    { name : String, team : Int, repeat : Float, levels : List Level }


{-| In the order the page shows them: a new level's focus goes to the first one.
-}
levelForm : Form.Form () LevelFields Level
levelForm =
    let
        pages target f state =
            Form.get f.target state == Just target
    in
    Spec.define "level" LevelFields Level
        |> Spec.with (Spec.choice Ids.string "Page" |> Spec.label Copy.targetKind |> Spec.initial (Just "schedule") |> Spec.required |> Spec.serverKey "targetKind")
        |> Spec.with (Spec.choice Ids.int "Schedule" |> Spec.label Copy.schedule |> Spec.serverKey "scheduleId")
        |> Spec.with (Spec.choice Ids.int "Person" |> Spec.label Copy.person |> Spec.serverKey "userId")
        |> Spec.with (Spec.number "Wait" |> Spec.label Copy.wait |> Spec.initial (Just 10) |> Spec.whole |> Spec.range 1 120 |> Spec.required |> Spec.serverKey "delayMinutes")
        |> Spec.shownWhen (pages "schedule") .schedule
        |> Spec.requiredWhen (pages "schedule") .schedule
        |> Spec.shownWhen (pages "user") .person
        |> Spec.requiredWhen (pages "user") .person
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "policy" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.int "Team" |> Spec.label Copy.team |> Spec.required |> Spec.serverKey "teamId")
        |> Spec.with (Spec.number "Start over" |> Spec.label Copy.repeats |> Spec.initial (Just 1) |> Spec.whole |> Spec.range 0 5 |> Spec.required |> Spec.serverKey "repeat")
        |> Spec.with (Spec.rows { label = "Levels", item = Copy.levelRow } levelForm |> Spec.label Copy.levels |> Spec.atLeast 1 |> Spec.atMost 5 |> Spec.serverKey "levels")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| Loads a record into the form; `Form.Check.roundTrip` proves it against `form`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.team (Just v.team)
        |> Form.set fields.repeat (Just v.repeat)
        |> Form.fillRows fields.levels fillLevel v.levels


fillLevel : Level -> LevelFields -> Form.State () -> Form.State ()
fillLevel x f state =
    state
        |> Form.set f.wait (Just x.wait)
        |> Form.set f.target (Just x.target)
        |> Form.set f.schedule x.schedule
        |> Form.set f.person x.person


fromDetail : PolicyDetail -> Values
fromDetail d =
    { name = d.name
    , team = d.teamId
    , repeat = toFloat d.repeat
    , levels =
        List.map
            (\x ->
                { wait = toFloat x.delayMinutes
                , target =
                    if x.userId == Nothing then
                        "schedule"

                    else
                        "user"
                , schedule = x.scheduleId
                , person = x.userId
                }
            )
            d.levels
    }



-- THE MODEL


type alias Model =
    { editing : Maybe Int
    , form : Form.State ()
    , loaded : Remote (Maybe PolicyDetail)
    , people : Remote (List Person)
    , schedules : Remote (List OnCall.ScheduleSummary)
    , keys : KlarApi.Keys
    , theirs : Maybe PolicyDetail
    }


type Msg
    = FormMsg Form.Msg
    | GotPolicy (Result Remote.Problem PolicyDetail)
    | GotPeople (Result Remote.Problem (List Person))
    | GotSchedules (Result Remote.Problem (List OnCall.ScheduleSummary))
    | RetryPeople
    | RetrySchedules
    | Retry
    | Save
    | Replied Submission.Ticket (KlarApi.Reply PolicyDetail)
    | UseTheirs
    | Focused
    | Cancel


init : Context -> Maybe Int -> ( Model, Cmd Msg, List Out )
init ctx editing =
    let
        l =
            Settings.locale ctx.settings
    in
    ( { editing = editing
      , form = Form.init form |> Form.set fields.team (Teams.first ctx) |> Form.markClean
      , loaded =
            if editing == Nothing then
                Remote.Loaded Nothing

            else
                Remote.Loading
      , people = Remote.Loading
      , schedules = Remote.Loading
      , keys = KlarApi.keys ctx.keySeed
      , theirs = Nothing
      }
    , Cmd.batch
        [ Teams.fetchPeople l GotPeople
        , OnCall.fetchSchedules l GotSchedules
        , Maybe.map (\id -> Edit.fetchPolicy l id GotPolicy) editing |> Maybe.withDefault Cmd.none
        ]
    , []
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


put : PolicyDetail -> Model -> Model
put d model =
    { model | loaded = Remote.Loaded (Just d), form = fill (fromDetail d) model.form |> Form.markClean, theirs = Nothing }


over : Bool -> List Out
over yes =
    if yes then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        GotPolicy (Ok d) ->
            ( put d model, Cmd.none, [] )

        GotPolicy (Err failure) ->
            ( { model | loaded = Remote.Failed failure }, Cmd.none, Teams.ended failure )

        GotPeople result ->
            let
                ( people, ended ) =
                    Api.settle model.people result
            in
            ( { model | people = people }, Cmd.none, over ended )

        GotSchedules result ->
            let
                ( schedules, ended ) =
                    Api.settle model.schedules result
            in
            ( { model | schedules = schedules }, Cmd.none, over ended )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, Teams.fetchPeople l GotPeople, [] )

        RetrySchedules ->
            ( { model | schedules = Remote.refresh model.schedules }, OnCall.fetchSchedules l GotSchedules, [] )

        Retry ->
            ( { model | loaded = Remote.Loading }, Maybe.map (\id -> Edit.fetchPolicy l id GotPolicy) model.editing |> Maybe.withDefault Cmd.none, [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                send request =
                    Edit.savePolicy l
                        model.editing
                        { name = request.values.name
                        , teamId = request.values.team
                        , repeat = round request.values.repeat
                        , levels = List.map (\x -> { delayMinutes = round x.wait, scheduleId = x.schedule, userId = x.person }) request.values.levels
                        , version = detail model |> Maybe.map .version |> Maybe.withDefault 0
                        }
                        (Replied request.ticket)

                ( keys, cmd ) =
                    attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

        Replied ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> replied l ticket result { model | keys = keys })

        UseTheirs ->
            ( Maybe.map (\d -> put d model) model.theirs |> Maybe.withDefault model, Form.focus fields.name |> Cmd.map FormMsg, [] )

        Focused ->
            ( model, Cmd.none, [] )

        Cancel ->
            ( model, Cmd.none, [ Go Route.OnCall ] )


replied : Locale -> Submission.Ticket -> Result Remote.Problem PolicyDetail -> Model -> ( Model, Cmd Msg, List Out )
replied l ticket result model =
    case result of
        Ok saved ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Copy.saved l)) form model.form
            in
            ( { model | form = state, theirs = Nothing }
            , Cmd.map FormMsg cmd
            , [ Notify Theme.Success (Copy.savedNamed l saved.name), Go Route.OnCall ]
            )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form

                theirs =
                    Remote.extension "current" Edit.policyDecoder failure
            in
            ( { model | form = state, theirs = theirs }
            , Cmd.batch [ Cmd.map FormMsg cmd, Teams.showConflict Teams.conflictId Focused theirs ]
            , Teams.ended failure
            )


detail : Model -> Maybe PolicyDetail
detail model =
    Remote.toMaybe model.loaded |> Maybe.andThen identity



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title
                (if model.editing == Nothing then
                    Copy.newPolicy l

                 else
                    Copy.editPolicy l
                )
            , PageHeader.subtitle (detail model |> Maybe.map (\d -> d.name ++ " · " ++ Copy.usedBy l d.services) |> Maybe.withDefault "")
            , PageHeader.backLink { href = Route.href Route.OnCall, label = Copy.back l }
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "policy-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\loaded ->
                    case loaded of
                        Just d ->
                            if Teams.owns ctx d.teamId then
                                [ Teams.conflict ctx UseTheirs (model.theirs /= Nothing), formView ctx model ]

                            else
                                [ Teams.notYours ctx d.teamName ]

                        Nothing ->
                            [ formView ctx model ]
                )
            )
    , overlays = []
    }


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        rows =
            Form.rowFields fields.levels model.form
    in
    FormLayout.view [ FormLayout.id "policy-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.thePolicy l)
            (Copy.thePolicyHint l)
            [ FormLayout.grid 2
                [ Form.textInput v fields.name []
                , Form.select v fields.team (Remote.Loaded (Teams.options ctx)) []
                , Form.numberInput v fields.repeat [ NumberInput.hint (Copy.repeatsHint l) ]
                ]
            ]
        , FormLayout.section (Copy.levels l)
            (Copy.levelsHint l)
            (List.indexedMap (levelView ctx v model (List.length rows)) rows
                ++ [ Layout.row [] [ Form.addRow v fields.levels [] (Copy.addLevel l) ] ]
            )
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ if model.theirs == Nothing then
                Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)

              else
                -- the notice above the form says it, with the choice
                Html.text ""
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (Copy.cancel l)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "policy-save", Button.settings ctx.settings ] (Copy.save l)
            ]
        ]


levelView : Context -> Form.View Msg -> Model -> Int -> Int -> LevelFields -> Html Msg
levelView ctx v model count index row =
    let
        l =
            Settings.locale ctx.settings

        named remote =
            Remote.map (List.map (\x -> Select.option x.id x.name)) remote

        move =
            if count > 1 then
                [ Form.moveRowUp v fields.levels index [], Form.moveRowDown v fields.levels index [] ]

            else
                []
    in
    Card.view []
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 3
                [ Form.select v row.target (Remote.Loaded [ Select.option "schedule" (Copy.targetSchedule l), Select.option "user" (Copy.targetPerson l) ]) []
                , Form.select v row.schedule (named model.schedules) [ Select.onRetry RetrySchedules ]
                , Form.select v row.person (named model.people) [ Select.onRetry RetryPeople ]
                , Form.numberInput v row.wait []
                ]
            , Layout.row [ Layout.gap 2 ] (move ++ [ Layout.spacer, Form.removeRow v fields.levels index [ Button.secondary ] ])
            ]
        ]
