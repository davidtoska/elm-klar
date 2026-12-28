module Page.Schedule.Override exposing (Changed, Model, Msg, Place, init, isDirty, openEntry, openNew, overlays, update)

{-| The dialogs of a schedule's shifts. "New override" and an override that is opened share one form; the opened one
also has Delete, behind a question. A shift of the rotation, a gap, and an override the person may not change (the
server's rule for an engineer, or one that is over) open as facts to read.
-}

import Api.OnCall as OnCall exposing (Override, Schedule)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DateTimePicker as DateTimePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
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


{-| What the dialog is about: a new override, one to change, or something to read.
-}
type Subject
    = New
    | Change Override
    | Read Shifts.Entry


type alias Model =
    { subject : Subject
    , dialog : Modal.State
    , form : Form.State ()
    , theirs : Maybe Override
    , ask : ConfirmDialog.State
    , keys : KlarApi.Keys
    }


type Msg
    = DialogMsg Modal.Msg
    | Close
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Override)
    | UseTheirs
    | KeepMine
    | AskDelete
    | AskMsg ConfirmDialog.Msg
    | DeleteConfirmed Int
    | Deleted (KlarApi.Reply ())
    | Focused


{-| True when the shifts are no longer what the page has, so that it asks for them again.
-}
type alias Changed =
    Bool


{-| The schedule the dialogs stand on; `mine` when its team is the person's own.
-}
type alias Place =
    { id : Int, schedule : Remote Schedule, mine : Bool }


init : String -> Model
init seed =
    { subject = New
    , dialog = Modal.init "override-dialog"
    , form = Form.init form
    , theirs = Nothing
    , ask = ConfirmDialog.init "override-delete"
    , keys = KlarApi.keys (seed ++ "-override")
    }


{-| Unsaved work in the open dialog; a dialog that was closed has let go of it.
-}
isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.dialog && Form.isDirty model.form


openNew : Context -> Model -> ( Model, Cmd Msg )
openNew ctx model =
    let
        hourMs =
            3600000

        start =
            (Time.posixToMillis (Signals.nowOf ctx.settings) // hourMs + 1) * hourMs
    in
    Form.init form
        |> times ctx { startsAt = Time.millisToPosix start, endsAt = Time.millisToPosix (start + 4 * hourMs) }
        |> Form.markClean
        |> show ctx "new-override" New model


{-| An event of the grid; `opener` is its DOM id, for the focus when the dialog closes.
-}
openEntry : Context -> Place -> String -> Shifts.Entry -> Model -> ( Model, Cmd Msg )
openEntry ctx place opener entry model =
    case entry of
        Shifts.OverrideEntry o ->
            if mayChange ctx place o then
                show ctx opener (Change o) model (fill ctx o)

            else
                show ctx opener (Read entry) model (Form.init form)

        _ ->
            show ctx opener (Read entry) model (Form.init form)


show : Context -> String -> Subject -> Model -> Form.State () -> ( Model, Cmd Msg )
show ctx opener subject model state =
    let
        ( dialog, cmd ) =
            Modal.open opener model.dialog
    in
    ( { model | subject = subject, keys = KlarApi.keys (ctx.keySeed ++ "-override"), dialog = dialog, form = state, theirs = Nothing }, Cmd.map DialogMsg cmd )


times : Context -> { time | startsAt : Time.Posix, endsAt : Time.Posix } -> Form.State () -> Form.State ()
times ctx o state =
    let
        at =
            DateTimePicker.fromPosix (Settings.zone ctx.settings) >> Just
    in
    state |> Form.set fields.startsAt (at o.startsAt) |> Form.set fields.endsAt (at o.endsAt)


fill : Context -> Override -> Form.State ()
fill ctx o =
    Form.init form
        |> Form.set fields.person (Maybe.map .id o.user)
        |> times ctx o
        |> Form.set fields.reason o.reason
        |> Form.markClean


{-| The server's rule (`mayOverride`): the team's own; an engineer only one they take or made. One that is over is history.
-}
mayChange : Context -> Place -> Override -> Bool
mayChange ctx place o =
    ctx.can "oncall.override"
        && place.mine
        && not (over ctx o)
        && (ctx.user.role /= "engineer" || List.member (Just ctx.user.id) [ Maybe.map .id o.user, Maybe.map .id o.createdBy ])


over : Context -> Override -> Bool
over ctx o =
    Time.posixToMillis o.endsAt <= Time.posixToMillis (Signals.nowOf ctx.settings)


update : Context -> Place -> Msg -> Model -> ( Model, Cmd Msg, ( List Out, Changed ) )
update ctx place msg model =
    let
        l =
            Settings.locale ctx.settings

        quiet ( m, c ) =
            ( m, c, ( [], False ) )
    in
    case msg of
        DialogMsg inner ->
            Modal.update inner model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg) |> quiet

        Close ->
            close model |> quiet

        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\f -> { model | form = f }) (Cmd.map FormMsg) |> quiet

        Save ->
            save ctx place model |> quiet

        Saved ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> wasSaved l ticket result { model | keys = keys })

        UseTheirs ->
            quiet
                ( Maybe.map (\o -> { model | subject = Change o, form = fill ctx o, theirs = Nothing }) model.theirs |> Maybe.withDefault model
                , Cmd.none
                )

        KeepMine ->
            case model.theirs of
                Just o ->
                    save ctx place { model | subject = Change o, theirs = Nothing } |> quiet

                Nothing ->
                    quiet ( model, Cmd.none )

        AskDelete ->
            ConfirmDialog.open "override-delete-open" model.ask |> Tuple.mapBoth (\c -> { model | ask = c }) (Cmd.map AskMsg) |> quiet

        AskMsg inner ->
            ConfirmDialog.update inner model.ask |> Tuple.mapBoth (\c -> { model | ask = c }) (Cmd.map AskMsg) |> quiet

        DeleteConfirmed id ->
            let
                ( keys, cmd ) =
                    OnCall.deleteOverride l id Deleted model.keys
            in
            quiet ( { model | ask = ConfirmDialog.setBusy model.ask, keys = keys }, cmd )

        Deleted reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> deleted l result { model | keys = keys })

        Focused ->
            quiet ( model, Cmd.none )


deleted : Locale -> Result Remote.Problem () -> Model -> ( Model, Cmd Msg, ( List Out, Changed ) )
deleted l result model =
    case result of
        Ok () ->
            let
                ( ask, askCmd ) =
                    ConfirmDialog.close model.ask

                ( closed, closeCmd ) =
                    close { model | ask = ask }
            in
            -- the event that opened the dialog is gone
            ( closed
            , Cmd.batch [ Cmd.map AskMsg askCmd, closeCmd, Klar.focus "new-override" Focused ]
            , ( [ Notify Theme.Success (named "Override deleted." "Vaktbyttet er slettet." l) ], True )
            )

        Err failure ->
            ( { model | ask = ConfirmDialog.setFailed failure model.ask }, Cmd.none, ( Teams.ended failure, False ) )


wasSaved : Locale -> Submission.Ticket -> Result Remote.Problem Override -> Model -> ( Model, Cmd Msg, ( List Out, Changed ) )
wasSaved l ticket result model =
    case result of
        Ok saved ->
            let
                text =
                    named "Override saved for " "Vaktbytte lagret for " l ++ personOf saved.user

                ( state, cmd ) =
                    Form.finish ticket (Ok text) form model.form

                ( closed, closeCmd ) =
                    close { model | form = state, theirs = Nothing }
            in
            ( closed, Cmd.batch [ Cmd.map FormMsg cmd, closeCmd ], ( [ Notify Theme.Success text ], True ) )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form

                theirs =
                    if KlarApi.code failure == "conflict" then
                        Remote.extension "current" OnCall.overrideDecoder failure

                    else
                        Nothing
            in
            ( { model | form = state, theirs = theirs }, Cmd.batch [ Cmd.map FormMsg cmd, Teams.showConflict "override-conflict" Focused theirs ], ( Teams.ended failure, theirs /= Nothing ) )


close : Model -> ( Model, Cmd Msg )
close model =
    Modal.close model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)


save : Context -> Place -> Model -> ( Model, Cmd Msg )
save ctx place model =
    let
        l =
            Settings.locale ctx.settings

        zone =
            Settings.zone ctx.settings

        attempt =
            Form.submit l form model.form

        send request =
            let
                draft version =
                    { userId = request.values.person
                    , startsAt = DateTimePicker.toPosix zone request.values.startsAt
                    , endsAt = DateTimePicker.toPosix zone request.values.endsAt
                    , reason = Maybe.withDefault "" request.values.reason
                    , version = version
                    }
            in
            case model.subject of
                Change o ->
                    OnCall.updateOverride l o.id (draft o.version) (Saved request.ticket)

                _ ->
                    OnCall.createOverride l place.id (draft 0) (Saved request.ticket)

        ( keys, cmd ) =
            attempt.request |> Maybe.map (\request -> send request model.keys) |> Maybe.withDefault ( model.keys, Cmd.none )
    in
    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ] )


personOf : Maybe OnCall.Person -> String
personOf =
    Maybe.map .name >> Maybe.withDefault "–"



-- VIEW


overlays : Context -> Place -> Model -> List (Overlay Msg)
overlays ctx place model =
    let
        l =
            Settings.locale ctx.settings

        ( title, body ) =
            case model.subject of
                New ->
                    ( named "New override" "Nytt vaktbytte" l, formView ctx place model )

                Change _ ->
                    ( named "Override" "Vaktbytte" l, formView ctx place model )

                Read entry ->
                    ( entryTitle l entry, facts ctx entry )
    in
    [ Modal.view DialogMsg [ Modal.onRequestClose Close, Modal.settings ctx.settings ] model.dialog title body
    , question ctx model
    ]


question : Context -> Model -> Overlay Msg
question ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case model.subject of
        Change o ->
            ConfirmDialog.view AskMsg
                [ ConfirmDialog.message
                    (personOf o.user
                        ++ named " no longer takes " " har ikke lenger vakten " l
                        ++ span ctx o
                        ++ named ". Whoever the rotation names for those hours is on call." ". Den som står i rotasjonen for disse timene, har vakten." l
                    )
                , ConfirmDialog.confirmLabel (named "Delete override" "Slett vaktbyttet" l)
                , ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.onConfirm (DeleteConfirmed o.id)
                , ConfirmDialog.settings ctx.settings
                ]
                model.ask
                (named "Delete the override?" "Slette vaktbyttet?" l)

        _ ->
            ConfirmDialog.view AskMsg [ ConfirmDialog.settings ctx.settings ] model.ask ""


span : Context -> { time | startsAt : Time.Posix, endsAt : Time.Posix } -> String
span ctx o =
    Ui.timeText ctx.settings o.startsAt ++ " – " ++ Ui.timeText ctx.settings o.endsAt


entryTitle : Locale -> Shifts.Entry -> String
entryTitle l entry =
    case entry of
        Shifts.OverrideEntry _ ->
            named "Override" "Vaktbytte" l

        Shifts.ShiftEntry _ ->
            named "Shift" "Vakt" l

        Shifts.GapEntry _ ->
            named "Nobody on call" "Ingen på vakt" l


facts : Context -> Shifts.Entry -> List (Html Msg)
facts ctx entry =
    let
        l =
            Settings.locale ctx.settings

        list more o =
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                (DescriptionList.text (named "Starts" "Starter" l) (Ui.timeText ctx.settings o.startsAt)
                    :: DescriptionList.text (named "Ends" "Slutter" l) (Ui.timeText ctx.settings o.endsAt)
                    :: more
                )

        person user =
            DescriptionList.text (named "Person on call" "Person på vakt" l) (personOf user)
    in
    case entry of
        Shifts.OverrideEntry o ->
            [ Layout.stack [ Layout.gap 3 ]
                [ list
                    [ person o.user
                    , DescriptionList.text (named "Made by" "Laget av" l) (personOf o.createdBy)
                    , DescriptionList.fullWidth
                        (DescriptionList.text (named "Reason" "Begrunnelse" l)
                            (if String.isEmpty o.reason then
                                "–"

                             else
                                o.reason
                            )
                        )
                    ]
                    o
                , Text.muted
                    (if over ctx o then
                        named "This override has ended and cannot be changed." "Dette vaktbyttet er over og kan ikke endres." l

                     else
                        named "Only the person who takes it, whoever made it, a lead of the team or an administrator can change it." "Bare den som tar vakten, den som laget byttet, en leder i teamet eller en administrator kan endre det." l
                    )
                ]
            ]

        Shifts.ShiftEntry s ->
            [ list [ person s.user, DescriptionList.text (named "Layer" "Lag" l) s.layerName ] s ]

        Shifts.GapEntry g ->
            [ list [] g ]


formView : Context -> Place -> Model -> List (Html Msg)
formView ctx place model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        -- whoever takes the override already may have left the rotation
        taker =
            case model.subject of
                Change o ->
                    Maybe.map List.singleton o.user |> Maybe.withDefault []

                _ ->
                    []

        people =
            Remote.map (\s -> List.concatMap .members s.layers ++ taker |> unique |> List.map (\p -> Select.option p.id p.name)) place.schedule

        button attrs id msg text =
            Button.view ([ Button.id id, Button.onClick msg, Button.settings ctx.settings ] ++ attrs) text
    in
    [ FormLayout.view [ FormLayout.id "override-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , case model.theirs of
            Just o ->
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.id "override-conflict"
                    , Alert.title (named "Someone else changed this override first" "Noen andre endret dette vaktbyttet først" l)
                    , Alert.actions
                        [ button [ Button.small ] "override-use-theirs" UseTheirs (named "Use the other version" "Bruk den andre versjonen" l)
                        , button [ Button.small ] "override-keep-mine" KeepMine (named "Save mine" "Lagre min" l)
                        ]
                    , Alert.settings ctx.settings
                    ]
                    (named "It is now " "Nå er det " l ++ personOf o.user ++ ", " ++ span ctx o ++ ".")

            Nothing ->
                Html.text ""
        , FormLayout.grid 2
            [ FormLayout.fullRow (Form.select v fields.person people [])
            , Form.dateTimePicker v fields.startsAt [ DateTimePicker.settings ctx.settings ]
            , Form.dateTimePicker v fields.endsAt [ DateTimePicker.settings ctx.settings ]
            , FormLayout.fullRow (Form.textArea v fields.reason [ TextArea.rows 2 ])
            ]
        , FormLayout.actions
            [ case model.subject of
                Change _ ->
                    button [ Button.danger ] "override-delete-open" AskDelete (named "Delete" "Slett" l)

                _ ->
                    Html.text ""
            , if model.theirs == Nothing then
                Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)

              else
                Html.text ""
            , Layout.spacer
            , button [] "override-cancel" Close (named "Cancel" "Avbryt" l)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "override-save", Button.settings ctx.settings ] (named "Save override" "Lagre vaktbytte" l)
            ]
        ]
    ]


unique : List OnCall.Person -> List OnCall.Person
unique =
    List.foldl
        (\p acc ->
            if List.any (\q -> q.id == p.id) acc then
                acc

            else
                acc ++ [ p ]
        )
        []
