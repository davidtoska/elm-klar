module Page.EventEdit exposing
    ( Model, Msg, Target
    , init, giveUp, enter, setFinding, update, view, isDirty
    , toBody
    )

{-| The event editor (screen 6, N9), the pattern for forms: a routed `Klar.Form` page that
creates (`#/event/new`) or edits (`#/event/<cal>/<id>/edit`) an event. The server's 422 lands
on the fields through `Spec.serverKey`, a 409 opens `ConflictResolver` with the stored
version, and a save sent twice keeps its Idempotency-Key (`WriteKey`), so it makes one event.

@docs Model, Msg, Target
@docs init, giveUp, enter, setFinding, update, view, isDirty
@docs toBody

-}

import Api exposing (Failure)
import Api.EventEdit as EventEdit exposing (Editor)
import Context exposing (Context, Out(..))
import Copy.FindTime
import Copy.Schedule as Copy
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Autocomplete as Autocomplete
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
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
import Page.EventEdit.Availability as Availability
import Page.EventEdit.Fields as Fields exposing (Values, fields, fill, follow, form, newForm, prefill, startWall)
import Page.EventEdit.FindTime as FindTime
import Page.EventEdit.FindTimeView as FindTimeView
import Page.EventEdit.Merge as Merge
import Page.EventEdit.Rooms as Rooms
import Page.EventEdit.Scope as Scope
import Page.EventEdit.Wall exposing (FieldId, dateOf, fieldIds, repeatFor, timeOf, windowOf, withRule)
import Page.Status as Status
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
    , told : Maybe { target : Target, warnings : List String }
    , start : Maybe Int
    , at : Maybe Int
    , query : String
    , scope : String
    , rooms : Rooms.State
    , availability : Availability.State
    , finding : Bool
    , find : FindTime.State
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
    | AvailabilityMsg Availability.Msg
    | FindMsg FindTime.Msg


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
    , told = Nothing
    , start = Nothing
    , at = Nothing
    , query = ""
    , scope = "this"
    , rooms = Rooms.init
    , availability = Availability.init
    , finding = False
    , find = FindTime.init
    }


{-| The draft given up (Leave): the form starts again, but the write keys go on counting, so
the next create, made within the same clock minute, does not send a key the server already
holds for another request.
-}
giveUp : Model -> Model
giveUp model =
    { init | keys = model.keys, zones = model.zones, sites = model.sites }


{-| The page opened on an address: a new event starts at the next full hour in the person's
zone; an edit asks the server for the stored event. After a save that came with warnings the page
is the editor of the saved event, and the warnings (`told`) are shown there once.
-}
enter : Context -> String -> Target -> Model -> ( Model, Cmd Msg )
enter ctx query target model =
    let
        fresh =
            { init | target = target, keys = WriteKey.start (millisOf ctx) model.keys, zones = model.zones, sites = sitesNow, at = Scope.atOf query, query = query, warnings = warnings }

        warnings =
            case model.told of
                Just told ->
                    if told.target == target then
                        told.warnings

                    else
                        []

                Nothing ->
                    []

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


{-| "Find a time" is a mode of this page (`.../find`): the same draft, another view.
-}
setFinding : Context -> Bool -> Model -> ( Model, Cmd Msg )
setFinding ctx on model =
    if on then
        FindTime.enter ctx (needOf ctx model) model.find
            |> Tuple.mapBoth (\find -> { model | finding = True, find = find }) (Cmd.map FindMsg)

    else
        ( { model | finding = False }, Cmd.none )


{-| What "Find a time" reads from the draft.
-}
needOf : Context -> Model -> FindTime.Need
needOf ctx model =
    let
        ask =
            askOf ctx model

        wall date time =
            windowOf ask.allDay (Form.get date model.form) (Form.get time model.form)
    in
    { title = Form.get fields.title model.form
    , guests = Form.get fields.guests model.form
    , people = ask.people
    , allDay = ask.allDay
    , start = wall fields.startDate fields.startTime
    , end = wall fields.endDate fields.endTime
    , zone = ask.zone
    , room = List.head (Rooms.chosen model.rooms)
    , sites = Rooms.sites model.rooms
    , exclude = ask.exclude
    , back = address Route.EventEdit model
    }


{-| The editor's address, or that of its "Find a time", with the query it was opened with.
-}
address : (Target -> Route.Route) -> Model -> String
address route model =
    Route.href (route model.target)
        ++ (if model.query == "" then
                ""

            else
                "?" ++ model.query
           )


{-| A time chosen in "Find a time" goes into the form.
-}
withChoice : FindTime.Choice -> Model -> Model
withChoice choice model =
    { model
        | form =
            model.form
                |> Form.set fields.startDate (dateOf choice.start)
                |> Form.set fields.startTime (timeOf choice.start)
                |> Form.set fields.endDate (dateOf choice.end)
                |> Form.set fields.endTime (timeOf choice.end)
        , rooms =
            case choice.room of
                Just id ->
                    Rooms.setChosen [ id ] model.rooms

                Nothing ->
                    model.rooms
    }


millisOf : Context -> Int
millisOf ctx =
    Time.posixToMillis ctx.now


{-| The body of a save (`Page.EventEdit.Fields`).
-}
toBody : Maybe Editor -> String -> Values -> EventEdit.Body
toBody =
    Fields.toBody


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


{-| Every message may change the time or the guests the form shows; the rooms and the guests' own
time are asked for again when it did.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    step ctx msg model
        |> (\( m, cmd, out ) ->
                let
                    ( m2, c2 ) =
                        syncRooms m

                    ( availability, c3 ) =
                        Availability.sync (askOf ctx m2) m2.availability

                    ( find, c4 ) =
                        if m2.finding then
                            FindTime.sync ctx (needOf ctx m2) m2.find

                        else
                            ( m2.find, Cmd.none )
                in
                ( { m2 | availability = availability, find = find }, Cmd.batch [ cmd, c2, Cmd.map AvailabilityMsg c3, Cmd.map FindMsg c4 ], out )
           )


{-| Who is asked for when: the organiser (when that is me) and the guests, without this event itself.
-}
askOf : Context -> Model -> Availability.Ask
askOf ctx model =
    let
        -- A typed name that is neither an address nor a group has no calendar to ask for; the
        -- server says so on the field when the event is saved.
        guests =
            List.filter (\g -> String.contains "@" g || String.contains ":" g) (Form.get fields.guests model.form)

        own =
            Maybe.map .calendarId model.target |> Maybe.withDefault ctx.user.email
    in
    { people =
        if List.isEmpty guests then
            []

        else if own == ctx.user.email then
            own :: guests

        else
            guests
    , window =
        Availability.windowOf (Form.get fields.allDay model.form)
            ( Form.get fields.startDate model.form, Form.get fields.startTime model.form )
            ( Form.get fields.endDate model.form, Form.get fields.endTime model.form )
    , allDay = Form.get fields.allDay model.form
    , zone = Maybe.withDefault "" (Form.get fields.zone model.form)
    , exclude = Maybe.map (\t -> t.calendarId ++ "/" ++ t.eventId) model.target
    }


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
                ( synced (Settings.locale ctx.settings) { model | form = follow model.start state }, Cmd.map FormMsg cmd, [] )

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
                    let
                        id =
                            { calendarId = saved.event.calendarId, eventId = saved.event.id }

                        next =
                            { model | form = Form.markClean state, repeatEdited = False, keys = WriteKey.confirm model.keys }
                    in
                    if List.isEmpty saved.warnings then
                        ( next, Cmd.map FormMsg cmd, [ Notify Theme.Success said, Go (Route.href (Route.EventDetail { calendarId = id.calendarId, eventId = id.eventId, at = Nothing })) ] )

                    else
                        -- The event is made: from here on Save changes it, and never makes it once more.
                        let
                            told =
                                { next | told = Just { target = Just id, warnings = saved.warnings } }
                        in
                        if model.target == Just id && model.query == "" then
                            enter ctx "" (Just id) told |> (\( m, c ) -> ( m, c, [ Notify Theme.Success said ] ))

                        else
                            ( told, Cmd.map FormMsg cmd, [ Notify Theme.Success said, Go (Route.href (Route.EventEdit (Just id))) ] )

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

        AvailabilityMsg inner ->
            ( { model | availability = Availability.update inner model.availability }, Cmd.none, [] )

        FindMsg inner ->
            let
                ( find, cmd, choice ) =
                    FindTime.update ctx (needOf ctx model) inner model.find

                next =
                    { model | find = find }
            in
            ( case choice of
                Just c ->
                    synced (Settings.locale ctx.settings) (withChoice c next)

                Nothing ->
                    next
            , Cmd.map FindMsg cmd
            , []
            )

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
                            | form = List.foldl Merge.apply model.form pairs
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
    { model
        | repeat = picker
        , form = Form.outside form problems model.form
        , location = shownLocation model
        , start =
            case startWall model.form of
                Just start ->
                    Just start

                Nothing ->
                    -- Half typed: the end follows from the last whole start.
                    model.start
    }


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


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = "#/events", label = Copy.goToEvents (Context.locale ctx) } model.base (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    let
        locale =
            Settings.locale ctx.settings

        heading =
            Copy.pageTitle locale (model.target == Nothing)
    in
    if model.finding && (model.target == Nothing || Remote.isLoaded model.base) then
        Html.map FindMsg (FindTimeView.view ctx (needOf ctx model) model.find)

    else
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
            Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (String.join " " (Copy.savedWith locale :: model.warnings))
        , if Remote.isNotAsked model.latest then
            Html.text ""

          else
            ConflictResolver.view ConflictMsg
                [ ConflictResolver.onApply Merged, ConflictResolver.settings ctx.settings ]
                { label = Locale.pick locale { en = "Someone changed this event", nb = "Noen endret denne hendelsen" }
                , ids = fieldIds
                , fields = Remote.map (Merge.fields (Context.locale ctx) (Remote.toMaybe model.base) model.form) model.latest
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
            , Form.multiSelect bound fields.guests model.found [ MultiSelect.serverSearch, MultiSelect.onRetry RetryGuests, MultiSelect.creatable identity, MultiSelect.hint (Copy.guestHint locale) ]

            -- Above the availability: that list grows when its answer comes, and would push the button away.
            , Layout.row []
                [ Button.view [ Button.id "find-time", Button.icon Icon.search, Button.settings ctx.settings, Button.href (Link.internal (address Route.EventFind model)) ] (Copy.FindTime.find locale) ]
            , Html.map AvailabilityMsg (Availability.view ctx.settings model.availability)
            , Html.map RoomsMsg (Rooms.view ctx.settings locale ctx.zone Nothing model.rooms)
            , Html.div [ Html.Events.on "focusout" (Decode.succeed (FormMsg (Form.left fields.location))) ]
                [ Autocomplete.view LocationMsg
                    [ Autocomplete.label (Locale.pick locale { en = "Location", nb = "Sted" })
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
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.settings ctx.settings ] (Locale.pick locale { en = "Save", nb = "Lagre" })
                ]
            ]
        ]
