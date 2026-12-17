module Page.EventEdit exposing
    ( Model, Msg, Target, Fields, Values
    , init, giveUp, enter, update, view, isDirty
    , form, fields, fill, toBody
    )

{-| The event editor (screen 6, N9), the pattern for forms: a routed `Klar.Form` page that
creates (`#/event/new`) or edits (`#/event/<cal>/<id>/edit`) an event. The server's 422 lands
on the fields through `Spec.serverKey`, a 409 opens `ConflictResolver` with the stored
version, and a save sent twice keeps its Idempotency-Key (`WriteKey`), so it makes one event.

@docs Model, Msg, Target, Fields, Values
@docs init, giveUp, enter, update, view, isDirty
@docs form, fields, fill, toBody

-}

import Api exposing (Failure)
import Api.EventEdit as EventEdit exposing (Editor)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Autocomplete as Autocomplete
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.PageHeader as PageHeader
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Page.EventEdit.Rooms as Rooms
import Page.EventEdit.Scope as Scope
import Page.EventEdit.Wall exposing (FieldId(..), dateOf, endOf, fieldIds, orHour, orTime, queryPairs, repeatFor, startOf, timeOf, timedText, wallOf, windowOf, withRule)
import Route
import Time
import Url
import WriteKey


{-| Unsaved changes in the form: the leave guard and the sign-in after a lost session ask.
-}
isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form || model.repeatEdited


{-| `Nothing` is a new event.
-}
type alias Target =
    Maybe { calendarId : String, eventId : String }


type alias Fields =
    { title : Form.Field String
    , allDay : Form.Field Bool
    , startDate : Form.Field (Maybe Date)
    , startTime : Form.Field (Maybe TimePicker.Time)
    , endDate : Form.Field (Maybe Date)
    , endTime : Form.Field (Maybe TimePicker.Time)
    , zone : Form.Field (Maybe String)
    , guests : Form.Field (List String)
    , location : Form.Field String
    , visibility : Form.Field (Maybe String)
    , description : Form.Field String
    }


type alias Values =
    { title : String
    , allDay : Bool
    , startDate : Date
    , startTime : Maybe TimePicker.Time
    , endDate : Date
    , endTime : Maybe TimePicker.Time
    , zone : String
    , guests : List String
    , location : Maybe String
    , visibility : String
    , description : Maybe String
    }


type alias Model =
    { target : Target
    , form : Form.State ()
    , base : Remote Editor
    , latest : Remote Editor
    , conflict : ConflictResolver.State
    , keys : WriteKey.State
    , zones : Remote (List String)
    , found : Remote (List (Select.Option String))
    , location : Autocomplete.State String
    , sites : Remote (List (Select.Option String))
    , repeat : RecurrencePicker.State
    , repeatEdited : Bool
    , warnings : List String
    , at : Maybe Int
    , query : String
    , scope : String
    , rooms : Rooms.State
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure EventEdit.Saved)
    | GotBase (Result Failure Editor)
    | GotLatest (Result Failure Editor)
    | GotZones (Result Failure (List String))
    | GotGuests String (Result Failure (List (Select.Option String)))
    | RetryGuests
    | LocationMsg (Autocomplete.Msg String)
    | GotSites (Result Failure (List (Select.Option String)))
    | RepeatMsg RecurrencePicker.Msg
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( FieldId, Maybe String ))
    | Retry
    | SetScope String
    | RoomsMsg Rooms.Msg


form : Form.Form () Fields Values
form =
    Spec.define "event-editor" Fields Values
        |> Spec.with (Spec.text "Title" |> Spec.required |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.toggle "All day" |> Spec.serverKey "allDay")
        |> Spec.with (Spec.date "Starts on" |> Spec.required |> Spec.serverKey "from")
        |> Spec.with (Spec.time "Start time" |> Spec.serverKey "start")
        |> Spec.with (Spec.date "Ends on" |> Spec.required |> Spec.serverKey "to")
        |> Spec.with (Spec.time "End time" |> Spec.serverKey "end")
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.required |> Spec.serverKey "zone")
        |> Spec.with (Spec.choices Ids.string "Guests" |> Spec.serverKey "guests" |> Spec.hint "Search a person by name or address, or a whole team or department; an outside address is added as typed.")
        |> Spec.with (Spec.text "Location" |> Spec.serverKey "location")
        |> Spec.with (Spec.choice Ids.string "Visibility" |> Spec.required |> Spec.serverKey "visibility" |> Spec.initial (Just "default"))
        |> Spec.with (Spec.text "Description" |> Spec.serverKey "description")
        |> Spec.shownWhen timed .startTime
        |> Spec.requiredWhen timed .startTime
        |> Spec.shownWhen timed .endTime
        |> Spec.requiredWhen timed .endTime
        |> Spec.build


{-| An all-day event has dates only: the times are hidden and not sent.
-}
timed : Fields -> Form.State () -> Bool
timed handles state =
    not (Form.get handles.allDay state)


fields : Fields
fields =
    Form.fields form


init : Model
init =
    { target = Nothing
    , form = Form.init form
    , base = Remote.NotAsked
    , latest = Remote.NotAsked
    , conflict = ConflictResolver.init "event-conflict"
    , keys = WriteKey.init "event-editor"
    , zones = Remote.Loading
    , found = Remote.NotAsked
    , location = Autocomplete.init (Form.domId fields.location)
    , sites = Remote.NotAsked
    , repeat = RecurrencePicker.init "event-repeat" (Date.fromEpochDay 0)
    , repeatEdited = False
    , warnings = []
    , at = Nothing
    , query = ""
    , scope = "this"
    , rooms = Rooms.init
    }


{-| The draft given up (Leave): the form starts again, but the write keys go on counting, so
the next create, made within the same clock minute, does not send a key the server already
holds for another request.
-}
giveUp : Model -> Model
giveUp model =
    { init | keys = model.keys, zones = model.zones, sites = model.sites }


{-| The page opened on an address: a new event starts at the next full hour in the person's
zone; an edit asks the server for the stored event.
-}
enter : Context -> String -> Target -> Model -> ( Model, Cmd Msg )
enter ctx query target model =
    let
        fresh =
            { init | target = target, keys = WriteKey.start (millisOf ctx) model.keys, zones = model.zones, sites = sitesNow, at = Scope.atOf query, query = query }

        sitesNow =
            if Remote.isLoaded model.sites then
                model.sites

            else
                Remote.Loading

        zonesCmd =
            Cmd.batch
                [ if Remote.isLoaded model.zones then
                    Cmd.none

                  else
                    EventEdit.zones GotZones
                , if Remote.isLoaded model.sites then
                    Cmd.none

                  else
                    EventEdit.sites GotSites
                ]
    in
    case target of
        Nothing ->
            ( synced (Settings.locale ctx.settings) { fresh | form = prefill query (newForm ctx), base = Remote.NotAsked }, zonesCmd )

        Just t ->
            ( { fresh | base = Remote.Loading }, Cmd.batch [ zonesCmd, EventEdit.get t.calendarId t.eventId GotBase ] )


{-| The values the quick dialog had (`More options`): `title`, `start` and `end` as a wall clock,
`location` and `description`, in the query of `#/event/new`. The form stays dirty with them.
-}
prefill : String -> Form.State () -> Form.State ()
prefill query state =
    let
        pairs =
            queryPairs query

        apply ( key, value ) s =
            case key of
                "title" ->
                    Form.set fields.title value s

                "start" ->
                    s |> Form.set fields.startDate (dateOf value) |> Form.set fields.startTime (timeOf value)

                "end" ->
                    s |> Form.set fields.endDate (dateOf value) |> Form.set fields.endTime (timeOf value)

                "location" ->
                    Form.set fields.location value s

                "description" ->
                    Form.set fields.description value s

                _ ->
                    s
    in
    List.foldl apply state pairs


millisOf : Context -> Int
millisOf ctx =
    Time.posixToMillis ctx.now


newForm : Context -> Form.State ()
newForm ctx =
    Form.init form
        |> Form.set fields.startDate (Just ctx.today)
        |> Form.set fields.startTime (Just { hour = 9, minute = 0 })
        |> Form.set fields.endDate (Just ctx.today)
        |> Form.set fields.endTime (Just { hour = 10, minute = 0 })
        |> Form.set fields.zone (Just ctx.zoneName)
        |> Form.set fields.visibility (Just "default")
        |> Form.markClean


{-| The form filled from a stored event, clean. An all-day event keeps 09:00 to 10:00 behind
its hidden times, so turning "All day" off gives an hour.
-}
fill : Editor -> Form.State () -> Form.State ()
fill e state =
    state
        |> Form.set fields.title e.title
        |> Form.set fields.allDay e.allDay
        |> Form.set fields.startDate (dateOf (startOf e))
        |> Form.set fields.startTime (orHour 9 (timeOf e.start))
        |> Form.set fields.endDate (dateOf (endOf e))
        |> Form.set fields.endTime (orHour 10 (timeOf e.end))
        |> Form.set fields.zone (Just e.zone)
        |> Form.setOptions fields.guests (List.map (\g -> Select.option g g) e.guests)
        |> Form.set fields.location e.location
        |> Form.set fields.visibility (Just e.visibility)
        |> Form.set fields.description e.description
        |> Form.markClean


{-| The body of a save: the stored rule and calendar are kept, the version is the one the
form was loaded at.
-}
toBody : Maybe Editor -> String -> Values -> EventEdit.Body
toBody base ownCalendar v =
    { calendarId = base |> Maybe.map .calendarId |> Maybe.withDefault ownCalendar
    , title = v.title
    , allDay = v.allDay
    , start = timedText v.allDay v.startDate v.startTime
    , end = timedText v.allDay v.endDate v.endTime
    , from = Date.toIso v.startDate
    , to = Date.toIso v.endDate
    , zone = v.zone
    , rrule = base |> Maybe.map .rrule |> Maybe.withDefault ""
    , guests = v.guests
    , rooms = base |> Maybe.map .rooms |> Maybe.withDefault []
    , skipRoomOn = []
    , location = Maybe.withDefault "" v.location
    , visibility = v.visibility
    , description = Maybe.withDefault "" v.description
    , version = base |> Maybe.map .version
    }


{-| An occurrence of a series named in the address: the form shows that date's time.
-}
fillAt : Model -> Editor -> Form.State ()
fillAt model stored =
    if Scope.applies model.at stored.rrule then
        fill stored (Form.init form) |> prefill model.query |> Form.markClean

    else
        fill stored (Form.init form)


baseRule : Model -> String
baseRule model =
    Remote.toMaybe model.base |> Maybe.map .rrule |> Maybe.withDefault ""


scopeFields : Model -> List ( String, Encode.Value )
scopeFields model =
    Scope.fields model.at (baseRule model) model.scope


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| Every message may change the time the form shows, and the rooms are asked for that time.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    step ctx msg model
        |> (\( m, cmd, out ) -> syncRooms m |> (\( m2, c2 ) -> ( m2, Cmd.batch [ cmd, c2 ], out )))


syncRooms : Model -> ( Model, Cmd Msg )
syncRooms model =
    let
        at date time =
            windowOf (Form.get fields.allDay model.form) (Form.get date model.form) (Form.get time model.form)

        ( rooms, cmd ) =
            Rooms.sync (at fields.startDate fields.startTime) (at fields.endDate fields.endTime) (Maybe.withDefault "" (Form.get fields.zone model.form)) model.rooms
    in
    ( { model | rooms = rooms }, Cmd.map RoomsMsg cmd )


withRooms : Model -> EventEdit.Body -> EventEdit.Body
withRooms model body =
    { body | rooms = Rooms.chosen model.rooms, skipRoomOn = Rooms.skipDates model.rooms }


step : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
step ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.guests state
            in
            if text == Form.query fields.guests model.form then
                ( synced (Settings.locale ctx.settings) { model | form = state }, Cmd.map FormMsg cmd, [] )

            else
                searchGuests text (synced (Settings.locale ctx.settings) { model | form = state })
                    |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map FormMsg cmd, c ], [] ))

        RepeatMsg inner ->
            let
                ( picker, cmd ) =
                    RecurrencePicker.update inner model.repeat

                changed =
                    Maybe.map Recurrence.toRRule (RecurrencePicker.value picker) /= Maybe.map Recurrence.toRRule (RecurrencePicker.value model.repeat)
            in
            ( synced (Settings.locale ctx.settings) { model | repeat = picker, repeatEdited = model.repeatEdited || changed }, Cmd.map RepeatMsg cmd, [] )

        LocationMsg inner ->
            -- Free text with suggestions (Form.autocomplete docs): the text is the field's value.
            let
                ( location, cmd ) =
                    Autocomplete.update inner model.location

                ( state, formCmd ) =
                    if Autocomplete.text location == Autocomplete.text model.location then
                        ( model.form, Cmd.none )

                    else
                        Form.update form (Form.edit fields.location (Autocomplete.text location)) model.form
            in
            ( { model | location = location, form = state }, Cmd.batch [ Cmd.map LocationMsg cmd, Cmd.map FormMsg formCmd ], [] )

        GotSites result ->
            ( { model | sites = Remote.settle model.sites (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        RetryGuests ->
            searchGuests (Form.query fields.guests model.form) model |> (\( m, c ) -> ( m, c, [] ))

        GotGuests text result ->
            if text /= Form.query fields.guests model.form then
                ( model, Cmd.none, [] )

            else
                ( { model | found = Remote.settle model.found (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        Save ->
            if saving model then
                ( model, Cmd.none, [] )

            else
                let
                    attempt =
                        Form.submit (Settings.locale ctx.settings) form model.form
                in
                case attempt.request of
                    Just r ->
                        let
                            body =
                                EventEdit.encodeWith (scopeFields model) (withRule model.repeat (Remote.toMaybe model.base) (toBody (Remote.toMaybe model.base) ctx.user.email r.values) |> withRooms model)

                            ( keys, key ) =
                                WriteKey.for (targetPath model.target) body model.keys
                        in
                        ( { model | form = attempt.state, keys = keys }
                        , Cmd.batch [ Cmd.map FormMsg attempt.cmd, EventEdit.save model.target key body (Saved r.ticket) ]
                        , []
                        )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket result ->
            let
                said =
                    Locale.pick (Settings.locale ctx.settings) { en = "Saved.", nb = "Lagret." }

                ( state, cmd ) =
                    Form.finish ticket
                        (Result.map (\_ -> said) result
                            |> Result.mapError
                                (\f ->
                                    Api.toSubmission
                                        (if f.code == "roomBusy" then
                                            { f | status = 422 }

                                         else
                                            f
                                        )
                                )
                        )
                        form
                        model.form
            in
            case result of
                Ok saved ->
                    ( { model | form = Form.markClean state, repeatEdited = False, keys = WriteKey.confirm model.keys, warnings = saved.warnings }
                    , Cmd.map FormMsg cmd
                    , Notify Theme.Success said
                        :: (if List.isEmpty saved.warnings then
                                [ Go (Route.href (Route.EventDetail { calendarId = saved.event.calendarId, eventId = saved.event.id, at = Nothing })) ]

                            else
                                []
                           )
                    )

                Err failure ->
                    if failure.status == 401 then
                        -- The session ended with the draft open: the shell asks for a sign-in and keeps this page.
                        ( { model | form = state }, Cmd.map FormMsg cmd, [ SessionLost ] )

                    else if failure.code == "roomBusy" then
                        ( { model | form = state, rooms = Rooms.withClash failure model.rooms }, Cmd.map FormMsg cmd, [] )

                    else if failure.status == 409 then
                        case model.target of
                            Just t ->
                                ( { model | form = state, latest = Remote.refresh model.latest }
                                , Cmd.batch [ Cmd.map FormMsg cmd, EventEdit.get t.calendarId t.eventId GotLatest ]
                                , []
                                )

                            Nothing ->
                                ( { model | form = state }, Cmd.map FormMsg cmd, [] )

                    else
                        ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        GotBase result ->
            case result of
                Ok stored ->
                    ( synced (Settings.locale ctx.settings) { model | base = Remote.Loaded stored, form = fillAt model stored, repeat = repeatFor stored, repeatEdited = False, rooms = Rooms.setChosen stored.rooms model.rooms }, Cmd.none, [] )

                Err failure ->
                    ( { model | base = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )

        SetScope scope ->
            ( { model | scope = scope }, Cmd.none, [] )

        RoomsMsg inner ->
            let
                ( rooms, cmd, action ) =
                    Rooms.update inner model.rooms
            in
            case action of
                Rooms.Resend ->
                    step ctx Save { model | rooms = rooms } |> (\( m, c, o ) -> ( m, Cmd.batch [ Cmd.map RoomsMsg cmd, c ], o ))

                Rooms.Stay ->
                    ( { model | rooms = rooms }, Cmd.map RoomsMsg cmd, [] )

        GotLatest result ->
            ( { model | latest = Remote.settle model.latest (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        GotZones result ->
            ( { model | zones = Remote.settle model.zones (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        Merged pairs ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( synced (Settings.locale ctx.settings)
                        { model
                            | form = List.foldl applyMerged model.form pairs
                            , base = Remote.Loaded theirs
                            , latest = Remote.NotAsked
                            , conflict = ConflictResolver.reset model.conflict
                        }
                    , Cmd.none
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Retry ->
            enter ctx "" model.target model |> (\( m, c ) -> ( m, c, [] ))


{-| The picker follows the start date, and its problem is the form's (`Form.outside`), so a
rule that cannot be saved stops Save and lands in the summary.
-}
synced : Locale -> Model -> Model
synced locale model =
    let
        picker =
            case Form.get fields.startDate model.form of
                Just day ->
                    RecurrencePicker.setStart day model.repeat

                Nothing ->
                    model.repeat

        problems =
            case RecurrencePicker.problem picker of
                Just problem ->
                    [ { field = "event-repeat", label = Locale.pick locale { en = "Repeats", nb = "Gjentas" }, message = RecurrencePicker.problemText locale problem, step = Nothing } ]

                Nothing ->
                    []
    in
    { model | repeat = picker, form = Form.outside form problems model.form, location = shownLocation model }


{-| The location field shows the form's text when it was set from outside (a stored event, the
quick dialog, a merge); while the user types, the two are already the same.
-}
shownLocation : Model -> Autocomplete.State String
shownLocation model =
    if Autocomplete.text model.location == Form.get fields.location model.form then
        model.location

    else
        Autocomplete.setText (Form.get fields.location model.form) model.location


searchGuests : String -> Model -> ( Model, Cmd Msg )
searchGuests text model =
    if String.length text < 2 then
        ( { model | found = Remote.NotAsked }, Cmd.none )

    else
        ( { model | found = Remote.refresh model.found }, EventEdit.people text (GotGuests text) )


targetPath : Target -> String
targetPath target =
    case target of
        Nothing ->
            "api/events"

        Just t ->
            EventEdit.editPath t.calendarId t.eventId


applyMerged : ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
applyMerged ( id, value ) state =
    let
        text =
            Maybe.withDefault "" value
    in
    case id of
        TitleField ->
            Form.set fields.title text state

        StartField ->
            state |> Form.set fields.startDate (dateOf text) |> Form.set fields.startTime (orTime (timeOf text) (Form.get fields.startTime state))

        EndField ->
            state |> Form.set fields.endDate (dateOf text) |> Form.set fields.endTime (orTime (timeOf text) (Form.get fields.endTime state))

        ZoneField ->
            Form.set fields.zone (Just text) state

        LocationField ->
            Form.set fields.location text state

        DescriptionField ->
            Form.set fields.description text state


conflictFields : Model -> Editor -> List (ConflictResolver.Field FieldId)
conflictFields model theirs =
    let
        base =
            Remote.toMaybe model.base

        wall date time =
            if Form.get fields.allDay model.form then
                Maybe.map Date.toIso (Form.get date model.form)

            else
                Maybe.map2 wallOf (Form.get date model.form) (Form.get time model.form)

        one id label get yours =
            ConflictResolver.field id label { base = Maybe.map get base, yours = yours, theirs = Just (get theirs) }
    in
    [ one TitleField "Title" .title (Just (Form.get fields.title model.form))
    , one StartField "Starts" startOf (wall fields.startDate fields.startTime)
    , one EndField "Ends" endOf (wall fields.endDate fields.endTime)
    , one ZoneField "Time zone" .zone (Form.get fields.zone model.form)
    , one LocationField "Location" .location (Just (Form.get fields.location model.form))
    , one DescriptionField "Description" .description (Just (Form.get fields.description model.form))
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            Settings.locale ctx.settings

        heading =
            case model.target of
                Nothing ->
                    Locale.pick locale { en = "New event", nb = "Ny hendelse" }

                Just _ ->
                    Locale.pick locale { en = "Edit event", nb = "Rediger hendelse" }
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title heading ]
        , case model.target of
            Nothing ->
                editor ctx locale model

            Just _ ->
                Layout.stack [] <|
                    RemoteView.view
                        [ RemoteView.settings ctx.settings, RemoteView.onRetry Retry ]
                        model.base
                        (\_ -> [ editor ctx locale model ])
        ]


editor : Context -> Locale -> Model -> Html Msg
editor ctx locale model =
    let
        bound =
            Form.bind locale FormMsg form model.form

        zoneOptions =
            Remote.map (List.map (\name -> Select.option name name)) model.zones

        visibilities =
            Remote.Loaded
                [ Select.option "default" (Locale.pick locale { en = "Calendar default", nb = "Kalenderens standard" })
                , Select.option "public" (Locale.pick locale { en = "Public", nb = "Offentlig" })
                , Select.option "private" (Locale.pick locale { en = "Private", nb = "Privat" })
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ if List.isEmpty model.warnings then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (String.join " " model.warnings)
        , if Remote.isNotAsked model.latest then
            Html.text ""

          else
            ConflictResolver.view ConflictMsg
                [ ConflictResolver.onApply Merged, ConflictResolver.settings ctx.settings ]
                { label = Locale.pick locale { en = "Someone changed this event", nb = "Noen endret denne hendelsen" }
                , ids = fieldIds
                , fields = Remote.map (conflictFields model) model.latest
                }
                model.conflict
        , FormLayout.view [ FormLayout.id "event-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings ctx.settings ]
            [ Form.summary bound
            , Form.textInput bound fields.title []
            , Form.switch bound fields.allDay []
            , FormLayout.grid 2
                [ Form.datePicker bound fields.startDate []
                , Form.timePicker bound fields.startTime []
                , Form.datePicker bound fields.endDate []
                , Form.timePicker bound fields.endTime []
                ]
            , Form.select bound fields.zone zoneOptions []
            , Form.multiSelect bound fields.guests model.found [ MultiSelect.serverSearch, MultiSelect.onRetry RetryGuests, MultiSelect.creatable identity ]
            , Html.map RoomsMsg (Rooms.view ctx.settings locale ctx.zone Nothing model.rooms)
            , Html.div [ Html.Events.on "focusout" (Decode.succeed (FormMsg (Form.left fields.location))) ]
                [ Autocomplete.view LocationMsg
                    [ Autocomplete.label "Location"
                    , Autocomplete.remote model.sites
                    , Autocomplete.errorMaybe (Form.problemText bound fields.location)
                    , Autocomplete.settings ctx.settings
                    ]
                    model.location
                ]
            , if Scope.applies model.at (baseRule model) then
                Scope.view ctx.settings locale SetScope model.scope

              else
                Html.text ""
            , RecurrencePicker.view RepeatMsg [ RecurrencePicker.label (Locale.pick locale { en = "Repeats", nb = "Gjentas" }), RecurrencePicker.settings ctx.settings ] model.repeat
            , Form.select bound fields.visibility visibilities []
            , Form.textArea bound fields.description [ TextArea.rows 4 ]
            , FormLayout.unsavedFlag [] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.settings ctx.settings ] (Locale.pick locale { en = "Save", nb = "Lagre" })
                ]
            ]
        ]
