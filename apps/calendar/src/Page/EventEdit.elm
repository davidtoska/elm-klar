module Page.EventEdit exposing
    ( Model, Msg, Target
    , init, giveUp, enter, setFinding, update, view, isDirty
    , toBody
    , left
    )

{-| The event editor (screen 6, N9), the pattern for forms: a routed `Klar.Form` page that
creates (`#/event/new`) or edits (`#/event/<cal>/<id>/edit`) an event. The server's 422 lands
on the fields through `Spec.serverKey`, a 409 shows the stored version beside the draft
(`Page.EventEdit.Merge`), and a save sent twice keeps its Idempotency-Key (`Klar.Api`), so it makes one event.

@docs Model, Msg, Target
@docs init, giveUp, enter, setFinding, update, view, isDirty
@docs toBody

-}

import Api
import Api.EventEdit as EventEdit exposing (Editor)
import Context exposing (Context, Out(..))
import Copy.FindTime
import Copy.Schedule as Copy
import Dict
import Html exposing (Html)
import Html.Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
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
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.EventEdit.Availability as Availability
import Page.EventEdit.Choices as Choices
import Page.EventEdit.Fields as Fields exposing (Values, fields, fill, follow, form, newForm, prefill, startWall)
import Page.EventEdit.FindTime as FindTime
import Page.EventEdit.FindTimeView as FindTimeView
import Page.EventEdit.Guests as Guests
import Page.EventEdit.Merge as Merge
import Page.EventEdit.Rooms as Rooms
import Page.EventEdit.Scope as Scope
import Page.EventEdit.Wall exposing (dateOf, queryPairs, repeatFor, repeatOn, ruleOf, timeOf, windowOf)
import Page.Left as Left
import Page.People.Hours as Hours
import Page.Status as Status
import Route
import Url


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
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    , zones : Remote (List String)
    , found : Remote (List (Select.Option String))
    , names : Guests.Names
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
    | Saved Submission.Ticket (KlarApi.Reply EventEdit.Saved)
    | GotBase (Result Problem Editor)
    | GotLatest (Result Problem Editor)
    | GotZones (Result Problem (List String))
    | GotGuests String (Result Problem (List (Select.Option String)))
    | GotNames (Result Problem (List (Select.Option String)))
    | RetryGuests
    | LocationMsg (Autocomplete.Msg String)
    | GotSites (Result Problem (List (Select.Option String)))
    | RepeatMsg RecurrencePicker.Msg
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))
    | ReadLatest
    | Told
    | Retry
    | SetScope String
    | RoomsMsg Rooms.Msg
    | AvailabilityMsg Availability.Msg
    | FindMsg FindTime.Msg


init : String -> Model
init seed =
    { target = Nothing
    , form = Form.init form
    , base = Remote.NotAsked
    , latest = Remote.NotAsked
    , conflict = ConflictResolver.init "event-conflict"
    , keys = KlarApi.keys (seed ++ "-event-editor")
    , openings = KlarApi.keys (seed ++ "-event-editor-opened")
    , zones = Remote.Loading
    , found = Remote.NotAsked
    , names = Guests.none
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


{-| The draft given up (Leave): the form starts again, and what is saved from it is a new wish, with keys that
no write has had.
-}
giveUp : Model -> Model
giveUp model =
    let
        blank =
            init ""

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    { blank | openings = openings, keys = keys, zones = model.zones, sites = model.sites }


{-| The page opened on an address: a new event starts at the next full hour in the person's
zone; an edit asks the server for the stored event. After a save that came with warnings the page
is the editor of the saved event, and the warnings (`told`) are shown there once.
-}
enter : Context -> String -> Target -> Model -> ( Model, Cmd Msg )
enter ctx query target model =
    let
        blank =
            giveUp model

        fresh =
            { blank | target = target, sites = sitesNow, at = Scope.atOf query, query = query, warnings = warnings }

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
            let
                filled =
                    prefill query (newForm ctx)

                rrule =
                    queryPairs query |> List.filter (\( key, _ ) -> key == "rrule") |> List.map Tuple.second |> String.concat

                next =
                    synced (Settings.locale ctx.settings) { fresh | form = filled, repeat = repeatOn (Form.get fields.startDate filled) rrule, repeatEdited = rrule /= "" }
            in
            -- The guests of the address are addresses.
            ( next, Cmd.batch (zonesCmd :: List.map (\guest -> EventEdit.colleagues guest GotNames) (Form.get fields.guests next.form)) )

        Just t ->
            ( { fresh | base = Remote.Loading }, Cmd.batch [ zonesCmd, EventEdit.get t.calendarId t.eventId GotBase ] )


{-| The answer to a save of a form that was left before it came. The keys are new since (`giveUp`).
-}
left : Locale -> Msg -> List Out
left l msg =
    case msg of
        Saved _ reply ->
            KlarApi.settle reply (KlarApi.keys "")
                |> Tuple.second
                |> Left.answered l (\saved -> Copy.savedEvent l saved.event.title)

        _ ->
            []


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


{-| The body of a save (`Page.EventEdit.Fields`).
-}
toBody : Maybe Editor -> Values -> EventEdit.Body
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
            Form.get fields.calendar model.form |> Maybe.withDefault ctx.user.email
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


{-| The room and the rule stand beside the form, not in it.
-}
withOwn : Model -> EventEdit.Body -> EventEdit.Body
withOwn model body =
    { body | rooms = Rooms.chosen model.rooms, skipRoomOn = Rooms.skipDates model.rooms, rrule = ruleOf model.repeat (Remote.toMaybe model.base) }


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
            ( { model | sites = Remote.settle model.sites result }, Cmd.none, [] )

        RetryGuests ->
            searchGuests (Form.query fields.guests model.form) model |> (\( m, c ) -> ( m, c, [] ))

        GotGuests text result ->
            if text /= Form.query fields.guests model.form then
                ( model, Cmd.none, [] )

            else
                ( { model | found = Remote.settle model.found result } |> Guests.learn result, Cmd.none, [] )

        GotNames result ->
            Guests.learn result model |> (\m -> ( { m | form = Fields.withNames m.names m.form }, Cmd.none, [] ))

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
                                EventEdit.encodeWith (scopeFields model) (toBody (Remote.toMaybe model.base) r.values |> withOwn model)

                            ( keys, cmd ) =
                                Api.write (EventEdit.save model.target body) (Saved r.ticket) model.keys
                        in
                        ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                said =
                    Locale.pick (Settings.locale ctx.settings) { en = "Saved.", nb = "Lagret." }

                changed =
                    \f -> Remote.kind f == Remote.conflict && KlarApi.code f == "conflict" && model.target /= Nothing

                refused f =
                    if KlarApi.code f == "roomBusy" then
                        -- The room is a choice of the form, so its refusal is an error in it.
                        if Dict.isEmpty (KlarApi.fields f) then
                            Submission.Rejected [ { field = "", message = Api.message (Settings.locale ctx.settings) f } ]

                        else
                            KlarApi.submissionError f

                    else if changed f then
                        -- The page says it, above the form.
                        Hours.refused True (Settings.locale ctx.settings) f

                    else
                        KlarApi.submissionError f

                ( state, cmd ) =
                    Form.finish ticket (Result.map (\_ -> said) result |> Result.mapError refused) form model.form
            in
            case result of
                Ok saved ->
                    let
                        id =
                            { calendarId = saved.event.calendarId, eventId = saved.event.id }

                        next =
                            { model | form = Form.markClean state, repeatEdited = False, keys = keys }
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
                    if KlarApi.sessionEnded failure then
                        -- The session ended with the draft open: the shell asks for a sign-in and keeps this page.
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, [ SessionLost ] )

                    else if KlarApi.code failure == "roomBusy" then
                        ( { model | form = state, keys = keys, rooms = Rooms.withClash failure model.rooms }, Cmd.map FormMsg cmd, [] )

                    else if changed failure then
                        readLatest { model | form = state, keys = keys }
                            |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map FormMsg cmd, c, Klar.focus "event-elsewhere" Told ], [] ))

                    else
                        ( { model | form = state, keys = keys }, Cmd.map FormMsg cmd, [] )

        GotBase result ->
            case result of
                Ok stored ->
                    ( synced (Settings.locale ctx.settings) { model | base = Remote.Loaded stored, form = fillAt model stored, repeat = repeatFor stored, repeatEdited = False, rooms = Rooms.setChosen stored.rooms model.rooms } |> Guests.learn (Ok stored.named), Cmd.none, [] )

                Err failure ->
                    ( { model | base = Remote.Failed failure }, Cmd.none, [] )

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
            ( { model | latest = Remote.settle model.latest result } |> Guests.learn (Result.map .named result), Cmd.none, [] )

        GotZones result ->
            ( { model | zones = Remote.settle model.zones result }, Cmd.none, [] )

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
                        (Merge.apply (Settings.locale ctx.settings) theirs pairs { model | latest = Remote.NotAsked, conflict = ConflictResolver.reset model.conflict })
                    , Cmd.map FormMsg (Form.focus fields.title)
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        ReadLatest ->
            readLatest model |> (\( m, c ) -> ( m, c, [] ))

        Told ->
            ( model, Cmd.none, [] )

        Retry ->
            enter ctx "" model.target model |> (\( m, c ) -> ( m, c, [] ))


{-| The event as it is stored now, for the two versions side by side.
-}
readLatest : Model -> ( Model, Cmd Msg )
readLatest model =
    ( { model | latest = Remote.refresh model.latest }
    , model.target |> Maybe.map (\t -> EventEdit.get t.calendarId t.eventId GotLatest) |> Maybe.withDefault Cmd.none
    )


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
        , location = Fields.shownLocation model.form model.location
        , start =
            case startWall model.form of
                Just start ->
                    Just start

                Nothing ->
                    -- Half typed: the end follows from the last whole start.
                    model.start
    }


searchGuests : String -> Model -> ( Model, Cmd Msg )
searchGuests text model =
    if String.length text < 2 then
        ( { model | found = Remote.NotAsked }, Cmd.none )

    else
        ( { model | found = Remote.refresh model.found }, EventEdit.people text (GotGuests text) )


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
    in
    Layout.stack [ Layout.gap 4 ]
        [ if List.isEmpty model.warnings then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (String.join " " (Copy.savedWith locale :: model.warnings))
        , Merge.view ctx { toMsg = ConflictMsg, apply = Merged, retry = ReadLatest } model model.latest model.conflict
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
            , Choices.calendarAndColor ctx (model.target == Nothing) bound
            , Form.multiSelect bound fields.guests model.found [ MultiSelect.serverSearch, MultiSelect.onRetry RetryGuests, MultiSelect.creatable identity, MultiSelect.hint (Copy.guestHint locale) ]

            -- Above the availability: that list grows when its answer comes, and would push the button away.
            , Layout.row []
                [ Button.view [ Button.id "find-time", Button.icon Icon.search, Button.settings ctx.settings, Button.href (Link.internal (address Route.EventFind model)) ] (Copy.FindTime.find locale) ]
            , Html.map AvailabilityMsg (Availability.view ctx.settings model.availability)
            , Html.map RoomsMsg (Rooms.view ctx.settings locale ctx.zone Nothing model.rooms)

            -- Only for focus that goes to another element: Chrome also fires it when the page is replaced, and the next page cannot read the message.
            , Html.div [ Html.Events.on "focusout" (Decode.at [ "relatedTarget", "id" ] Decode.string |> Decode.map (\_ -> FormMsg (Form.left fields.location))) ]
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
            , Choices.visibility ctx bound
            , Form.textArea bound fields.description [ TextArea.rows 4 ]
            , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.settings ctx.settings ] (Locale.pick locale { en = "Save", nb = "Lagre" })
                ]
            ]
        ]
