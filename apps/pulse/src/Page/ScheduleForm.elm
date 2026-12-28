module Page.ScheduleForm exposing (Model, Msg, Values, fill, form, init, isDirty, update, view)

{-| Screen 24, the rotation editor: a new schedule (`/oncall/schedules/new`) or an edited one. Name, team and zone, and
the layers as rows: first day, handoff, repeat, the people and their order. What the repeat field offers beyond a
rotation is refused at the field (`Rotation`). A calendar shows the handoffs the form describes. A schedule that leaves
hours without anyone is saved, and the page then lists them.
-}

import Api
import Api.OnCall exposing (Person)
import Api.OnCallEdit as Edit exposing (ScheduleDetail)
import Context exposing (Context, Out(..))
import Copy.OnCall as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Recurrence as Recurrence exposing (Rule)
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Sortable as Sortable
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Page.ScheduleForm.Preview as Preview
import Rotation
import Route
import Teams
import Ui
import Ui.Signals as Signals



-- THE DECLARATION


type alias Layer =
    { name : String
    , startsOn : Date
    , handoff : TimePicker.Time
    , rule : Rule
    , members : List Int
    , endsOn : Maybe Date
    , from : Maybe TimePicker.Time
    , to : Maybe TimePicker.Time
    }


type alias LayerFields =
    { name : Form.Field String
    , startsOn : Form.Field (Maybe Date)
    , handoff : Form.Field (Maybe TimePicker.Time)
    , rule : Form.Field (Maybe Rule)
    , members : Form.Field (List Int)
    , endsOn : Form.Field (Maybe Date)
    , from : Form.Field (Maybe TimePicker.Time)
    , to : Form.Field (Maybe TimePicker.Time)
    }


type alias Fields =
    { name : Form.Field String
    , team : Form.Field (Maybe Int)
    , timeZone : Form.Field (Maybe String)
    , description : Form.Field String
    , layers : Form.Field (Form.Rows LayerFields)
    }


type alias Values =
    { name : String, team : Int, timeZone : String, description : Maybe String, layers : List Layer }


layerForm : Form.Form () LayerFields Layer
layerForm =
    Spec.define "layer" LayerFields Layer
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.date "First day" |> Spec.label Copy.firstDay |> Spec.required |> Spec.serverKey "startsOn")
        |> Spec.with (Spec.time "Handoff" |> Spec.label Copy.handoff |> Spec.initial (Just { hour = 9, minute = 0 }) |> Spec.required |> Spec.serverKey "handoffMinute")
        |> Spec.with (Spec.recurrence "Repeat" |> Spec.label Copy.repeat |> Spec.initial Rotation.daily |> Spec.required |> Spec.withMessage (\l -> Rotation.problemText l Rotation.NotDailyOrWeekly) |> Spec.serverKey "rrule")
        |> Spec.with (Spec.choices Ids.int "People" |> Spec.label Copy.members |> Spec.atLeast 1 |> Spec.atMost 30 |> Spec.serverKey "members")
        |> Spec.with (Spec.date "Last day" |> Spec.label Copy.lastDay |> Spec.serverKey "endsOn")
        |> Spec.with (Spec.time "Window from" |> Spec.label Copy.windowFrom |> Spec.serverKey "restrictFrom")
        |> Spec.with (Spec.time "Window to" |> Spec.label Copy.windowTo |> Spec.serverKey "restrictTo")
        |> Spec.checkFields layerProblems
        |> Spec.build


{-| What one layer must hold together: a repeat that is a rotation, a first day the repeat includes, a last day after it,
and a daily window with both its ends.
-}
layerProblems : Locale -> LayerFields -> Form.State () -> List (Form.Problem ())
layerProblems l f state =
    let
        rule =
            case Maybe.map Rotation.periodDays (Form.get f.rule state) of
                Just (Err problem) ->
                    [ Form.problem f.rule (Rotation.problemText l problem) ]

                Just (Ok _) ->
                    case Maybe.map2 Rotation.firstDayFits (Form.get f.rule state) (Form.get f.startsOn state) of
                        Just False ->
                            [ Form.problem f.startsOn (Copy.firstDayMisses l) ]

                        _ ->
                            []

                Nothing ->
                    []

        end =
            case Maybe.map2 Date.compare (Form.get f.endsOn state) (Form.get f.startsOn state) of
                Just LT ->
                    [ Form.problem f.endsOn (Copy.endBeforeStart l) ]

                _ ->
                    []

        window =
            case ( Form.get f.from state, Form.get f.to state ) of
                ( Just a, Just b ) ->
                    if a == b then
                        [ Form.problem f.to (Copy.windowSame l) ]

                    else
                        []

                ( Just _, Nothing ) ->
                    [ Form.problem f.to (Copy.windowBoth l) ]

                ( Nothing, Just _ ) ->
                    [ Form.problem f.from (Copy.windowBoth l) ]

                ( Nothing, Nothing ) ->
                    []
    in
    rule ++ end ++ window


form : Form.Form () Fields Values
form =
    Spec.define "schedule" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.int "Team" |> Spec.label Copy.team |> Spec.required |> Spec.serverKey "teamId")
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.label Copy.timeZone |> Spec.required |> Spec.serverKey "timeZone")
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.rows { label = "Layers", item = Copy.layerRow } layerForm |> Spec.label Copy.layers |> Spec.atLeast 1 |> Spec.atMost 5 |> Spec.serverKey "layers")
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
        |> Form.set fields.timeZone (Just v.timeZone)
        |> Form.set fields.description (Maybe.withDefault "" v.description)
        |> Form.fillRows fields.layers fillLayer v.layers


fillLayer : Layer -> LayerFields -> Form.State () -> Form.State ()
fillLayer x f state =
    state
        |> Form.set f.name x.name
        |> Form.set f.startsOn (Just x.startsOn)
        |> Form.set f.handoff (Just x.handoff)
        |> Form.set f.rule (Just x.rule)
        |> Form.set f.members x.members
        |> Form.set f.endsOn x.endsOn
        |> Form.set f.from x.from
        |> Form.set f.to x.to


fromDetail : ScheduleDetail -> Values
fromDetail d =
    { name = d.name
    , team = d.teamId
    , timeZone = d.timeZone
    , description =
        if String.isEmpty d.description then
            Nothing

        else
            Just d.description
    , layers = List.filterMap layerOf d.layers
    }


layerOf : Edit.Layer -> Maybe Layer
layerOf x =
    Date.fromIso x.startsOn
        |> Maybe.andThen
            (\start ->
                Recurrence.fromRRule { start = start } x.rrule
                    |> Result.toMaybe
                    |> Maybe.map
                        (\rule ->
                            { name = x.name
                            , startsOn = start
                            , handoff = TimePicker.fromMinutes x.handoffMinute
                            , rule = rule
                            , members = List.map .id x.members
                            , endsOn = Maybe.andThen Date.fromIso x.endsOn
                            , from = Maybe.map TimePicker.fromMinutes x.restrictFrom
                            , to = Maybe.map TimePicker.fromMinutes x.restrictTo
                            }
                        )
            )



-- THE MODEL


type alias Model =
    { editing : Maybe Int
    , form : Form.State ()
    , loaded : Remote (Maybe ScheduleDetail)
    , people : Remote (List Person)
    , sortables : Dict String (Sortable.State Int)
    , calendar : Calendar.State
    , keys : KlarApi.Keys
    , theirs : Maybe ScheduleDetail
    , gaps : List Edit.Gap
    }


type Msg
    = FormMsg Form.Msg
    | OrderMsg LayerFields Sortable.Msg
    | CalendarMsg Calendar.Msg
    | GotSchedule (Result Remote.Problem ScheduleDetail)
    | GotPeople (Result Remote.Problem (List Person))
    | RetryPeople
    | Retry
    | Save
    | Replied Submission.Ticket (KlarApi.Reply ScheduleDetail)
    | UseTheirs
    | Focused
    | Cancel


init : Context -> Maybe Int -> ( Model, Cmd Msg, List Out )
init ctx editing =
    let
        l =
            Settings.locale ctx.settings

        day =
            today ctx

        blank =
            Form.init form
                |> Form.set fields.team (Teams.first ctx)
                |> Form.set fields.timeZone (Just ctx.user.timeZone)

        started =
            case Form.rowFields fields.layers blank of
                row :: _ ->
                    Form.set row.startsOn (Just day) blank

                [] ->
                    blank
    in
    ( { editing = editing
      , form = Form.markClean started
      , loaded =
            if editing == Nothing then
                Remote.Loaded Nothing

            else
                Remote.Loading
      , people = Remote.Loading
      , sortables = Dict.empty
      , calendar = Calendar.init "handoff-calendar" |> Calendar.setToday day |> Calendar.showDate day
      , keys = KlarApi.keys ctx.keySeed
      , theirs = Nothing
      , gaps = []
      }
    , Cmd.batch
        [ Teams.fetchPeople l GotPeople
        , Maybe.map (\id -> Edit.fetchSchedule l id GotSchedule) editing |> Maybe.withDefault Cmd.none
        ]
    , []
    )


today : Context -> Date
today ctx =
    Date.fromPosix (Settings.zone ctx.settings) (Signals.nowOf ctx.settings)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


put : ScheduleDetail -> Model -> Model
put d model =
    { model | loaded = Remote.Loaded (Just d), form = fill (fromDetail d) model.form |> Form.markClean, theirs = Nothing }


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

        OrderMsg row inner ->
            let
                before =
                    sortable row model

                ( after, cmd ) =
                    Sortable.update inner before

                members =
                    Form.get row.members model.form

                moved =
                    Sortable.reorder Ids.int identity before after members

                next =
                    { model | sortables = Dict.insert (Form.domId row.members) after model.sortables }
            in
            if moved == members then
                ( next, Cmd.map (OrderMsg row) cmd, [] )

            else
                let
                    ( state, formCmd ) =
                        Form.update form (Form.edit row.members moved) model.form
                in
                ( { next | form = state }, Cmd.batch [ Cmd.map (OrderMsg row) cmd, Cmd.map FormMsg formCmd ], [] )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar
            in
            ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, [] )

        GotSchedule (Ok d) ->
            ( put d model, Cmd.none, [] )

        GotSchedule (Err failure) ->
            ( { model | loaded = Remote.Failed failure }, Cmd.none, Teams.ended failure )

        GotPeople result ->
            let
                ( people, over ) =
                    Api.settle model.people result
            in
            ( { model | people = people }
            , Cmd.none
            , if over then
                [ SessionEnded ]

              else
                []
            )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, Teams.fetchPeople l GotPeople, [] )

        Retry ->
            ( { model | loaded = Remote.Loading }, Maybe.map (\id -> Edit.fetchSchedule l id GotSchedule) model.editing |> Maybe.withDefault Cmd.none, [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form

                send request =
                    Edit.saveSchedule l
                        model.editing
                        (draft model request.values)
                        (Replied request.ticket)

                ( keys, cmd ) =
                    attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys, gaps = [] }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

        Replied ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> replied l ticket result { model | keys = keys })

        UseTheirs ->
            ( Maybe.map (\d -> put d model) model.theirs |> Maybe.withDefault model, Form.focus fields.name |> Cmd.map FormMsg, [] )

        Focused ->
            ( model, Cmd.none, [] )

        Cancel ->
            ( model, Cmd.none, [ Go (Maybe.map Route.Schedule model.editing |> Maybe.withDefault Route.OnCall) ] )


replied : Locale -> Submission.Ticket -> Result Remote.Problem ScheduleDetail -> Model -> ( Model, Cmd Msg, List Out )
replied l ticket result model =
    case result of
        Ok saved ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Copy.saved l)) form model.form

                done =
                    { model | form = state, theirs = Nothing }
            in
            if List.isEmpty saved.warnings then
                ( done, Cmd.map FormMsg cmd, [ Notify Theme.Success (Copy.savedNamed l saved.name), Go (Route.Schedule saved.id) ] )

            else
                -- the person sees the hours nobody covers before leaving the editor; a second save changes this schedule
                ( { done | loaded = Remote.Loaded (Just saved), editing = Just saved.id, gaps = saved.warnings }
                , Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "schedule-gaps" Focused ]
                , [ Notify Theme.Success (Copy.savedNamed l saved.name) ]
                )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form

                theirs =
                    Remote.extension "current" Edit.scheduleDecoder failure
            in
            ( { model | form = state, theirs = theirs }
            , Cmd.batch [ Cmd.map FormMsg cmd, Teams.showConflict Teams.conflictId Focused theirs ]
            , Teams.ended failure
            )


draft : Model -> Values -> Edit.ScheduleDraft
draft model v =
    { name = v.name
    , teamId = v.team
    , timeZone = v.timeZone
    , description = Maybe.withDefault "" v.description
    , version = detail model |> Maybe.map .version |> Maybe.withDefault 0
    , layers =
        List.map
            (\x ->
                { name = x.name
                , rrule = Recurrence.toRRule x.rule
                , handoffMinute = TimePicker.toMinutes x.handoff
                , startsOn = Date.toIso x.startsOn
                , endsOn = Maybe.map Date.toIso x.endsOn
                , restrictFrom = Maybe.map TimePicker.toMinutes x.from
                , restrictTo = Maybe.map TimePicker.toMinutes x.to
                , members = x.members
                }
            )
            v.layers
    }


detail : Model -> Maybe ScheduleDetail
detail model =
    Remote.toMaybe model.loaded |> Maybe.andThen identity


sortable : LayerFields -> Model -> Sortable.State Int
sortable row model =
    let
        id =
            Form.domId row.members
    in
    Dict.get id model.sortables |> Maybe.withDefault (Sortable.init (id ++ "-order"))


{-| Everyone who can be chosen: the active people, and the members the schedule has (one of them may have left).
-}
known : Model -> List Person
known model =
    let
        active =
            Remote.toMaybe model.people |> Maybe.withDefault []

        members =
            detail model |> Maybe.map (.layers >> List.concatMap .members) |> Maybe.withDefault []
    in
    List.foldl
        (\p list ->
            if List.any (\q -> q.id == p.id) list then
                list

            else
                list ++ [ p ]
        )
        active
        members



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
                    Copy.newSchedule l

                 else
                    Copy.editSchedule l
                )
            , PageHeader.subtitle (detail model |> Maybe.map .name |> Maybe.withDefault "")
            , PageHeader.backLink
                (case ( model.editing, detail model ) of
                    ( Just id, Just d ) ->
                        { href = Route.href (Route.Schedule id), label = d.name }

                    _ ->
                        { href = Route.href Route.OnCall, label = Copy.back l }
                )
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "schedule-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\loaded ->
                    case loaded of
                        Just d ->
                            if Teams.owns ctx d.teamId then
                                [ gapsAlert ctx model, Teams.conflict ctx UseTheirs (model.theirs /= Nothing), formView ctx model ]

                            else
                                [ Teams.notYours ctx d.teamName ]

                        Nothing ->
                            [ formView ctx model ]
                )
            )
    , overlays = []
    }


gapsAlert : Context -> Model -> Html Msg
gapsAlert ctx model =
    let
        l =
            Settings.locale ctx.settings

        shown =
            6

        line gap =
            Text.paragraph (Ui.timeText ctx.settings gap.startsAt ++ " – " ++ Ui.timeText ctx.settings gap.endsAt)

        rest =
            List.length model.gaps - shown
    in
    case ( model.gaps, model.editing ) of
        ( _ :: _, Just id ) ->
            Alert.viewWith
                [ Alert.tone Theme.Warning
                , Alert.id "schedule-gaps"
                , Alert.title (Copy.gapsTitle l)
                , Alert.actions [ Link.view [ Link.id "open-schedule", Link.settings ctx.settings ] (Link.internal (Route.href (Route.Schedule id))) (Copy.openSchedule l) ]
                , Alert.settings ctx.settings
                ]
                [ Layout.stack [ Layout.gap 1 ]
                    (Text.paragraph (Copy.gapsBody l)
                        :: List.map line (List.take shown model.gaps)
                        ++ (if rest > 0 then
                                [ Text.paragraph (Copy.more l rest) ]

                            else
                                []
                           )
                    )
                ]

        _ ->
            Html.text ""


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
            Form.rowFields fields.layers model.form
    in
    FormLayout.view [ FormLayout.id "schedule-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.theSchedule l)
            (Copy.theScheduleHint l)
            [ FormLayout.grid 2
                [ Form.textInput v fields.name []
                , Form.select v fields.team (Remote.Loaded (Teams.options ctx)) []
                , Form.select v fields.timeZone (Remote.Loaded (List.map (\z -> Select.option z z) Teams.timeZones)) []
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.rows 2 ])
                ]
            ]
        , FormLayout.section (Copy.layers l)
            (Copy.layersHint l)
            (List.indexedMap (layerView ctx v model (List.length rows)) rows
                ++ [ Layout.row [] [ Form.addRow v fields.layers [] (Copy.addLayer l) ] ]
            )
        , FormLayout.section (Copy.preview l)
            (Copy.previewHint l)
            [ Preview.view ctx CalendarMsg model.calendar (known model) (List.filterMap (previewLayer model) rows) ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ if model.theirs == Nothing then
                Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)

              else
                -- the notice above the form says it, with the choice
                Html.text ""
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (Copy.cancel l)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "schedule-save", Button.settings ctx.settings ] (Copy.save l)
            ]
        ]


previewLayer : Model -> LayerFields -> Maybe Preview.Layer
previewLayer model f =
    Maybe.map3
        (\start rule handoff ->
            { rotation = { name = Form.get f.name model.form, startsOn = start, endsOn = Form.get f.endsOn model.form, rule = rule, members = Form.get f.members model.form }
            , handoff = handoff
            }
        )
        (Form.get f.startsOn model.form)
        (Form.get f.rule model.form)
        (Form.get f.handoff model.form)


layerView : Context -> Form.View Msg -> Model -> Int -> Int -> LayerFields -> Html Msg
layerView ctx v model count index row =
    let
        l =
            Settings.locale ctx.settings

        people =
            Remote.map (\_ -> List.map (\p -> Select.option p.id p.name) (known model)) model.people

        start =
            Form.get row.startsOn model.form |> Maybe.withDefault (today ctx)

        move =
            if count > 1 then
                [ Form.moveRowUp v fields.layers index [], Form.moveRowDown v fields.layers index [] ]

            else
                []
    in
    Card.view []
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.textInput v row.name []
                , Form.timePicker v row.handoff [ TimePicker.settings ctx.settings ]
                , Form.datePicker v row.startsOn [ DatePicker.settings ctx.settings, DatePicker.hint (Copy.firstDayHint l) ]
                , Form.datePicker v row.endsOn [ DatePicker.settings ctx.settings ]
                ]
            , Form.recurrencePicker v row.rule start [ RecurrencePicker.settings ctx.settings ]
            , Form.multiSelect v row.members people [ MultiSelect.onRetry RetryPeople ]
            , order ctx model row
            , FormLayout.grid 2
                [ Form.timePicker v row.from [ TimePicker.settings ctx.settings, TimePicker.clearable, TimePicker.hint (Copy.windowHint l) ]
                , Form.timePicker v row.to [ TimePicker.settings ctx.settings, TimePicker.clearable ]
                ]
            , Layout.row [ Layout.gap 2 ] (move ++ [ Layout.spacer, Form.removeRow v fields.layers index [ Button.secondary ] ])
            ]
        ]


{-| The people of a layer in the order they take their shifts; one person has no order.
-}
order : Context -> Model -> LayerFields -> Html Msg
order ctx model row =
    let
        l =
            Settings.locale ctx.settings

        members =
            Form.get row.members model.form

        nameOf id =
            Preview.nameOf (known model) id
    in
    if List.length members < 2 then
        Html.text ""

    else
        Layout.stack [ Layout.gap 1 ]
            [ Text.text (Copy.order l ++ ". " ++ Copy.orderHint l)
            , Sortable.view (OrderMsg row)
                [ Sortable.ariaLabel (Copy.order l), Sortable.moveButtons, Sortable.settings ctx.settings ]
                (sortable row model)
                (List.map (\id -> Sortable.item Ids.int id (nameOf id) (Text.text (nameOf id))) members)
            ]
