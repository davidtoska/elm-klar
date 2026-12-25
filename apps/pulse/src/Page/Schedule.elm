module Page.Schedule exposing (Model, Msg, init, update, view)

{-| Screen 23: one schedule. A TimeGrid of a week with a column per layer, Overrides and Final (the
shifts cut per day by `Shifts.toEvents`), or a month of the final schedule alone; the gaps as red events
and an alert; "New override" in a modal; an override moved or resized in the grid (pointer or keys) is
saved at once, drawn `pending` until the server answers, and springs back when it refuses.
-}

import Api
import Api.OnCall as OnCall exposing (Schedule, Shifts)
import Context exposing (Context, Out(..))
import Copy.OnCall as Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Route
import Shifts
import Teams
import Time
import Ui
import Ui.Signals as Signals


type alias Fields =
    { person : Form.Field (Maybe Int)
    , startsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , endsAt : Form.Field (Maybe DateTimePicker.DateTime)
    , reason : Form.Field String
    }


type alias Values =
    { person : Int
    , startsAt : DateTimePicker.DateTime
    , endsAt : DateTimePicker.DateTime
    , reason : Maybe String
    }


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


form : Form.Form () Fields Values
form =
    Spec.define "override" Fields Values
        |> Spec.with (Spec.choice Ids.int "Person" |> Spec.label (named "Person on call" "Person på vakt") |> Spec.required |> Spec.serverKey "userId")
        |> Spec.with (Spec.dateTime "Starts" |> Spec.label (named "Starts" "Starter") |> Spec.required |> Spec.serverKey "startsAt")
        |> Spec.with (Spec.dateTime "Ends" |> Spec.label (named "Ends" "Slutter") |> Spec.required |> Spec.serverKey "endsAt")
        |> Spec.with (Spec.text "Reason" |> Spec.label (named "Reason" "Begrunnelse") |> Spec.serverKey "reason")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type View
    = Week
    | Month


type alias Model =
    { id : Int
    , schedule : Remote Schedule
    , shifts : Remote Shifts
    , grid : TimeGrid.State
    , table : Table.State String
    , view : View
    , dialog : Modal.State
    , form : Form.State ()
    , saving : Maybe ( Int, TimeGrid.When )
    , counter : Int
    }


type Msg
    = GotSchedule (Result Api.Failure Schedule)
    | GotShifts (Result Api.Failure Shifts)
    | GridMsg TimeGrid.Msg
    | TableMsg Table.Msg
    | SetView View
    | Previous
    | Next
    | Today
    | OpenForm
    | DialogMsg Modal.Msg
    | CloseForm
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure OnCall.Override)
    | Moved (Result Api.Failure OnCall.Override)
    | Retry


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    let
        zone =
            Settings.zone ctx.settings

        grid =
            TimeGrid.init "schedule-grid"
                |> TimeGrid.setSpan sevenDays
                |> TimeGrid.showDate (Date.fromPosix zone (Signals.nowOf ctx.settings))

        model =
            { id = id
            , schedule = Remote.Loading
            , shifts = Remote.Loading
            , grid = grid
            , table = Table.init "schedule-shifts"
            , view = Week
            , dialog = Modal.init "override-dialog"
            , form = Form.init form
            , saving = Nothing
            , counter = 0
            }
    in
    ( model
    , Cmd.batch [ OnCall.fetchSchedule (Settings.locale ctx.settings) id GotSchedule, fetch ctx model ]
    , []
    )


{-| Seven days from the one shown, so that today is the first column on a phone too: a week from Monday hides a Sunday.
The grid is as tall as its hours: with its own scroll, the row of whole days with the shift of today would leave the view.
-}
sevenDays : TimeGrid.Span
sevenDays =
    TimeGrid.days 7


range : Context -> TimeGrid.State -> { from : Time.Posix, to : Time.Posix }
range ctx grid =
    let
        zone =
            Settings.zone ctx.settings

        r =
            TimeGrid.visibleRange grid
    in
    { from = Date.toPosix zone r.from, to = Date.toPosix zone (Date.addDays 1 r.to) }


fetch : Context -> Model -> Cmd Msg
fetch ctx model =
    OnCall.fetchShifts (Settings.locale ctx.settings) model.id (range ctx model.grid) GotShifts


refetch : Context -> Model -> ( Model, Cmd Msg, List Out )
refetch ctx model =
    ( { model | shifts = Remote.refresh model.shifts }, fetch ctx model, [] )


failed : Api.Failure -> List Out
failed failure =
    if Api.endsSession failure then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings

        zone =
            Settings.zone ctx.settings
    in
    case msg of
        GotSchedule result ->
            let
                ( schedule, ended ) =
                    Api.settle model.schedule result
            in
            ( { model | schedule = schedule }, Cmd.none, endedOut ended )

        GotShifts result ->
            let
                ( shifts, ended ) =
                    Api.settle model.shifts result
            in
            ( { model | shifts = shifts }, Cmd.none, endedOut ended )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                gridCmd =
                    Cmd.map GridMsg cmd

                moved =
                    { model | grid = grid }
            in
            case TimeGrid.change Ids.string model.grid grid |> Maybe.andThen (\c -> Maybe.map (\e -> ( e, TimeGrid.changeWhen c )) (TimeGrid.changeEvent c)) of
                Just ( eventId, when ) ->
                    case ( overrideOf model eventId, when ) of
                        ( Just o, TimeGrid.Timed t ) ->
                            ( { moved | saving = Just ( o.id, when ), counter = model.counter + 1 }
                            , Cmd.batch
                                [ gridCmd
                                , OnCall.updateOverride l
                                    (ctx.keySeed ++ "-move-" ++ String.fromInt model.counter)
                                    o.id
                                    { userId = Maybe.map .id o.user |> Maybe.withDefault 0, startsAt = t.start, endsAt = t.end, reason = o.reason, version = o.version }
                                    Moved
                                ]
                            , []
                            )

                        _ ->
                            ( moved, gridCmd, [] )

                Nothing ->
                    if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                        refetch ctx moved |> (\( m, c, o ) -> ( m, Cmd.batch [ gridCmd, c ], o ))

                    else
                        ( moved, gridCmd, [] )

        Moved (Ok _) ->
            refetch ctx { model | saving = Nothing } |> addOut (Notify Theme.Success (named "Override moved." "Vaktbyttet er flyttet." l))

        Moved (Err failure) ->
            ( { model | saving = Nothing }
            , Cmd.none
            , Notify Theme.Danger (problemText l failure) :: failed failure
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        SetView v ->
            refetch ctx
                { model
                    | view = v
                    , grid =
                        TimeGrid.setSpan
                            (if v == Month then
                                TimeGrid.month Time.Mon

                             else
                                sevenDays
                            )
                            model.grid
                }

        Previous ->
            refetch ctx { model | grid = TimeGrid.showPrevious model.grid }

        Next ->
            refetch ctx { model | grid = TimeGrid.showNext model.grid }

        Today ->
            refetch ctx { model | grid = TimeGrid.showDate (Date.fromPosix zone (Signals.nowOf ctx.settings)) model.grid }

        Retry ->
            refetch ctx model

        OpenForm ->
            let
                ( dialog, cmd ) =
                    Modal.open "new-override" model.dialog
            in
            ( { model | dialog = dialog, form = freshForm ctx }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CloseForm ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        Save ->
            let
                attempt =
                    Form.submit l form model.form
            in
            ( { model | form = attempt.state, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , case attempt.request of
                    Just request ->
                        OnCall.createOverride l
                            (ctx.keySeed ++ "-override-" ++ String.fromInt model.counter)
                            model.id
                            { userId = request.values.person
                            , startsAt = DateTimePicker.toPosix zone request.values.startsAt
                            , endsAt = DateTimePicker.toPosix zone request.values.endsAt
                            , reason = Maybe.withDefault "" request.values.reason
                            , version = 0
                            }
                            (Saved request.ticket)

                    Nothing ->
                        Cmd.none
                ]
            , []
            )

        Saved ticket (Ok saved) ->
            let
                text =
                    named "Override saved for " "Vaktbytte lagret for " l ++ (Maybe.map .name saved.user |> Maybe.withDefault "")

                ( state, cmd ) =
                    Form.finish ticket (Ok text) form model.form

                ( dialog, dialogCmd ) =
                    Modal.close model.dialog

                ( next, fetchCmd, outs ) =
                    refetch ctx { model | form = state, dialog = dialog }
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DialogMsg dialogCmd, fetchCmd ], Notify Theme.Success text :: outs )

        Saved ticket (Err failure) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (Api.toSubmission failure)) form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, failed failure )


endedOut : Bool -> List Out
endedOut ended =
    if ended then
        [ SessionEnded ]

    else
        []


addOut : Out -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
addOut out ( m, c, outs ) =
    ( m, c, out :: outs )


problemText : Locale -> Api.Failure -> String
problemText l failure =
    case Dict.values failure.fields of
        first :: _ ->
            first

        [] ->
            if String.isEmpty failure.message then
                named "The override was not moved." "Vaktbyttet ble ikke flyttet." l

            else
                failure.message


overrideOf : Model -> String -> Maybe OnCall.Override
overrideOf model eventId =
    case ( String.startsWith "o-" eventId, Remote.toMaybe model.shifts ) of
        ( True, Just data ) ->
            String.toInt (String.dropLeft 2 eventId)
                |> Maybe.andThen (\id -> List.filter (\o -> o.id == id) data.overrides |> List.head)

        _ ->
            Nothing


freshForm : Context -> Form.State ()
freshForm ctx =
    let
        zone =
            Settings.zone ctx.settings

        now =
            Time.posixToMillis (Signals.nowOf ctx.settings)

        hourMs =
            3600000

        start =
            Time.millisToPosix ((now // hourMs + 1) * hourMs)

        at posix =
            Just (DateTimePicker.fromPosix zone posix)
    in
    Form.init form
        |> Form.set fields.startsAt (at start)
        |> Form.set fields.endsAt (at (Time.millisToPosix (Time.posixToMillis start + 4 * hourMs)))
        |> Form.markClean



-- VIEW


columnsOf : Locale -> Model -> List { id : Shifts.Column, label : String }
columnsOf l model =
    let
        layers =
            case Remote.toMaybe model.shifts of
                Just data ->
                    List.map (\layer -> { id = Shifts.LayerColumn layer.id, label = layer.name }) data.layers

                Nothing ->
                    []
    in
    layers ++ [ { id = Shifts.Overrides, label = named "Overrides" "Vaktbytter" l }, { id = Shifts.Final, label = named "Final" "Endelig" l } ]


events : Context -> Model -> Remote (List (TimeGrid.Event String))
events ctx model =
    let
        l =
            Settings.locale ctx.settings

        words =
            { gapTitle = named "Nobody on call" "Ingen på vakt" l
            , overrideDetail = named "override" "vaktbytte" l
            , saving = model.saving
            }

        -- the month shows the final schedule and its gaps alone
        shown data =
            if model.view == Month then
                { data | layers = [], overrides = [] }

            else
                data
    in
    Remote.map (shown >> Shifts.toEvents (Settings.zone ctx.settings) words) model.shifts


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        title =
            Remote.toMaybe model.schedule |> Maybe.map .name |> Maybe.withDefault (named "Schedule" "Vaktplan" l)

        gaps =
            Remote.toMaybe model.shifts |> Maybe.map .gaps |> Maybe.withDefault []

        button attrs id text msg =
            Button.view ([ Button.id id, Button.onClick msg, Button.settings ctx.settings ] ++ attrs) text

        visible =
            TimeGrid.visibleRange model.grid

        rangeAttrs =
            { from = visible.from, to = visible.to }

        mine =
            Remote.toMaybe model.schedule |> Maybe.map (.teamId >> Teams.owns ctx) |> Maybe.withDefault False
    in
    { header =
        PageHeader.view
            [ PageHeader.title title
            , PageHeader.subtitle (Remote.toMaybe model.schedule |> Maybe.map (\s -> s.teamName ++ " · " ++ s.timeZone) |> Maybe.withDefault "")
            , PageHeader.backLink { href = Route.href Route.OnCall, label = Copy.back l }
            , PageHeader.actions
                (case Remote.toMaybe model.schedule of
                    Just s ->
                        if ctx.can "oncall.edit" || ctx.can "oncall.override" then
                            Teams.ownedActions ctx
                                { id = s.teamId, name = s.teamName }
                                (\enabled ->
                                    (if ctx.can "oncall.edit" then
                                        [ Button.view [ Button.id "edit-schedule", Button.href (Link.internal (Route.href (Route.ScheduleEdit model.id))), Button.disabled (not enabled), Button.settings ctx.settings ] (Copy.edit l) ]

                                     else
                                        []
                                    )
                                        ++ (if ctx.can "oncall.override" then
                                                [ Button.view [ Button.primary, Button.id "new-override", Button.disabled (not enabled), Button.onClick OpenForm, Button.settings ctx.settings ] (named "New override" "Nytt vaktbytte" l) ]

                                            else
                                                []
                                           )
                                )

                        else
                            []

                    Nothing ->
                        []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ if List.isEmpty gaps then
                Html.text ""

              else
                Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings, Alert.title (named "Nobody is on call for part of this period" "Ingen har vakt i deler av perioden" l) ]
                    (String.join ", " (List.map (\g -> Ui.timeText ctx.settings g.startsAt ++ " – " ++ Ui.timeText ctx.settings g.endsAt) gaps))
            , Layout.row [ Layout.gap 2 ]
                [ button [] "schedule-previous" (named "Previous" "Forrige" l) Previous
                , button [] "schedule-today" (named "Today" "I dag" l) Today
                , button [] "schedule-next" (named "Next" "Neste" l) Next
                , Layout.spacer
                , SegmentedControl.view
                    [ SegmentedControl.id "schedule-view"
                    , SegmentedControl.label (named "View" "Visning" l)
                    , SegmentedControl.labelHidden
                    , SegmentedControl.options [ SegmentedControl.option Week (named "Week" "Uke" l), SegmentedControl.option Month (named "Month" "Måned" l) ]
                    , SegmentedControl.selected model.view
                    , SegmentedControl.onChange SetView
                    , SegmentedControl.settings ctx.settings
                    ]
                ]
            , TimeGrid.view GridMsg
                ([ TimeGrid.ariaLabel (named "Shifts of " "Vakter i " l ++ title)
                 , TimeGrid.settings ctx.settings
                 , TimeGrid.remote Ids.string rangeAttrs (events ctx model)
                 , TimeGrid.slotMinutes 15
                 , TimeGrid.onRetry Retry
                 , TimeGrid.readOnly (not (ctx.can "oncall.override" && mine))
                 ]
                    ++ (if model.view == Week then
                            [ TimeGrid.resources Shifts.columnIds (columnsOf l model) ]

                        else
                            []
                       )
                )
                model.grid
            , Table.view TableMsg
                [ Table.columns (tableColumns ctx)
                , Table.rowId Ids.string (\s -> String.fromInt (Time.posixToMillis s.startsAt))
                , Table.remote (Remote.map .final model.shifts)
                , Table.ariaLabel (named "Final schedule" "Endelig vaktplan" l)
                , Table.settings ctx.settings
                ]
                model.table
            ]
    , overlays = [ formDialog ctx model ]
    }


tableColumns : Context -> List (Table.Column OnCall.Span Msg)
tableColumns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.text (id "person") (named "On call" "På vakt" l) (\s -> Maybe.map .name s.user |> Maybe.withDefault "—") [ Table.minWidth 160 ]
    , Table.text (id "startsAt") (named "Starts" "Starter" l) (.startsAt >> Ui.timeText ctx.settings) [ Table.width 180 ]
    , Table.text (id "endsAt") (named "Ends" "Slutter" l) (.endsAt >> Ui.timeText ctx.settings) [ Table.width 180 ]
    , Table.text (id "source")
        (named "From" "Fra" l)
        (\s ->
            if s.overrideId /= Nothing then
                named "Override" "Vaktbytte" l

            else
                s.layerName
        )
        [ Table.width 160 ]
    ]


formDialog : Context -> Model -> Overlay Msg
formDialog ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        people =
            Remote.map (\s -> s.layers |> List.concatMap .members |> unique |> List.map (\p -> Select.option p.id p.name)) model.schedule
    in
    Modal.view DialogMsg
        [ Modal.onRequestClose CloseForm, Modal.settings ctx.settings ]
        model.dialog
        (named "New override" "Nytt vaktbytte" l)
        [ FormLayout.view [ FormLayout.id "override-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
            [ Form.summary v
            , FormLayout.grid 2
                [ FormLayout.fullRow (Form.select v fields.person people [])
                , Form.dateTimePicker v fields.startsAt [ DateTimePicker.settings ctx.settings ]
                , Form.dateTimePicker v fields.endsAt [ DateTimePicker.settings ctx.settings ]
                , FormLayout.fullRow (Form.textArea v fields.reason [ TextArea.rows 2 ])
                ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.onClick CloseForm, Button.settings ctx.settings ] (named "Cancel" "Avbryt" l)
                , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "override-save", Button.settings ctx.settings ] (named "Save override" "Lagre vaktbytte" l)
                ]
            ]
        ]


unique : List OnCall.Person -> List OnCall.Person
unique people =
    List.foldl
        (\p acc ->
            if List.any (\q -> q.id == p.id) acc then
                acc

            else
                acc ++ [ p ]
        )
        []
        people
