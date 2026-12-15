port module Main exposing (main)

{-| A calendar in the manner of Google Calendar: people sign in, keep several
calendars, share them, invite one another, and import from Google Calendar and
from calendar files and invitations (`.ics`).
-}

import Agenda
import Api exposing (User)
import Browser
import Browser.Navigation as Nav
import CalendarSettings
import Connections
import Context exposing (Context, Out(..))
import Copy
import Dict exposing (Dict)
import Editor exposing (Editor, editorFor, fromWall, newEditor, toWall)
import EventDetails
import Gcal exposing (AccessRole(..), CalendarEntry, Event, EventTime(..), ResponseStatus(..))
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.AppShell as AppShell
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Color as Color
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.EmptyState as EmptyState
import Klar.FileDrop as FileDrop
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Radio as Radio
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.SideNav as SideNav
import Klar.Spinner as Spinner
import Klar.Switch as Switch
import Klar.TagInput as TagInput
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Occurrence exposing (Occurrence)
import Page.Import as Import
import Page.Invitations as Invitations
import Page.SignIn as SignIn
import Process
import Route exposing (Mode(..), Page(..), Route(..), modeFromKey, modeKey)
import Task
import Time
import Ui exposing (domId, nameOf, onSubmit)
import Url exposing (Url)
import Workplace
import WriteKey
import Zone


{-| The two ports of COMMON 1.14, drawn by `boot.js` and nothing else: the person's
choices go to `localStorage`, and the print button of a document calls `window.print()`.
-}
port savePreferences : String -> Cmd msg


port printPage : () -> Cmd msg


{-| What `boot.js` passes: a unique seed, the browser's language, and the kept
preferences (text, or null).
-}
type alias Flags =
    { seed : String
    , language : String
    , preferences : Maybe String
    }


main : Program Flags Model Msg
main =
    Browser.application
        { init = init
        , update = update
        , view = view
        , subscriptions =
            \model ->
                Sub.batch
                    [ Time.every 30000 Tick
                    , if working model then
                        Sub.map (ConnectionsMsg model.workSession) (Connections.subscriptions model.connections)

                      else
                        Sub.none
                    ]
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        , onUrlChange = AppShell.onUrlChange ShellMsg
        }



-- MODEL


type Auth
    = Checking
    | SignedOut
    | SignedIn User


{-| A move or resize on the grid while it is saved: drawn as a `pending` draft in
place of the occurrence, and dropped (the event springs back) when the save fails.
-}
type alias Moving =
    { occurrence : Occurrence
    , when : TimeGrid.When
    }


type Pending
    = DeleteEvent Occurrence
    | DeleteCalendar CalendarEntry
    | Unsubscribe CalendarEntry


type alias Model =
    { shell : AppShell.State Page
    , workplace : Workplace.Model
    , connections : Connections.Model
    , workSession : Int
    , writeKey : WriteKey.State
    , page : Page
    , key : Nav.Key
    , settings : Settings.Settings
    , userMenu : Menu.State
    , prefKey : WriteKey.State
    , prefSaving : Bool
    , prefDirty : Bool
    , prefTouched : Bool
    , role : String
    , permissions : List String
    , zone : Time.Zone
    , zoneName : String
    , now : Time.Posix
    , today : Date
    , demoUsers : List User
    , auth : Auth
    , signIn : SignIn.Model
    , signingOut : Bool
    , calendars : Remote (List CalendarEntry)
    , events : Dict String (List Event)
    , eventsProblem : Maybe Problem
    , ticket : Int
    , people : List User
    , mode : Mode
    , focus : Date
    , grid : TimeGrid.State
    , moving : Maybe Moving
    , returnTo : Maybe String
    , mini : Calendar.State
    , invites : Remote (List Event)
    , toasts : Toast.State Msg
    , detailsModal : Modal.State
    , details : Maybe Occurrence
    , editorModal : Modal.State
    , editor : Editor
    , calendarSettings : CalendarSettings.Model
    , confirm : ConfirmDialog.State
    , pending : Maybe Pending
    , deleteAll : Bool
    , import_ : Import.Model
    , route : Route
    , routed : Bool
    }


init : Flags -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        route =
            Route.parse url

        page =
            Route.page route

        epoch =
            Date.fromEpochDay 0

        -- An address with a date (#/week/2027-03-22) opens that period.
        ( mode, focus ) =
            case route of
                Dated m date ->
                    ( m, date )

                _ ->
                    ( WeekMode, epoch )

        base =
            Settings.default
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.default)

        -- The kept choices win over the browser's language; text that is not JSON keeps the base.
        settings =
            Decode.decodeString (Settings.preferencesDecoder base) (Maybe.withDefault "" flags.preferences)
                |> Result.withDefault base
    in
    ( { shell = AppShell.init { id = "app-shell", key = key, url = url } |> AppShell.setPage (navigation 0) page
      , page = page
      , route = route
      , routed =
            case route of
                Dated _ _ ->
                    True

                _ ->
                    False
      , key = key
      , settings = settings
      , userMenu = Menu.init "user-menu"
      , prefKey = WriteKey.init ("prefs-" ++ flags.seed)
      , prefSaving = False
      , prefDirty = False
      , prefTouched = False
      , role = ""
      , permissions = []
      , workplace = Workplace.init 0
      , connections = Connections.init 0
      , workSession = 0
      , writeKey = WriteKey.init "calendar"
      , zone = Time.utc
      , zoneName = "UTC"
      , now = Time.millisToPosix 0
      , today = epoch
      , demoUsers = []
      , auth = Checking
      , signIn = SignIn.init
      , signingOut = False
      , calendars = Loading
      , events = Dict.empty
      , eventsProblem = Nothing
      , ticket = 0
      , people = []
      , mode = mode
      , focus = focus
      , grid = TimeGrid.init "calendar-grid" |> TimeGrid.setSpan (spanOf mode) |> TimeGrid.showDate focus
      , moving = Nothing
      , returnTo = Nothing
      , mini = Calendar.init "mini-calendar"
      , invites = Loading
      , toasts = Toast.init "toasts"
      , detailsModal = Modal.init "event-details"
      , details = Nothing
      , editorModal = Modal.init "event-editor"
      , editor = newEditor epoch 540 ""
      , calendarSettings = CalendarSettings.init
      , confirm = ConfirmDialog.init "confirm"
      , pending = Nothing
      , deleteAll = False
      , import_ = Import.init
      }
    , Cmd.batch
        [ Task.perform GotZone Time.here
        , Task.perform GotZoneName Time.getZoneName
        , Task.perform Tick Time.now
        , Api.me GotMe
        , Api.config GotConfig
        ]
    )


pageKeys : Ids Page
pageKeys =
    Ids.list
        (\page ->
            case page of
                CalendarPage ->
                    "calendar"

                WorkplacePage ->
                    "workplace"

                InvitationsPage ->
                    "invitations"

                ImportPage ->
                    "import"
        )
        [ CalendarPage, WorkplacePage, InvitationsPage, ImportPage ]


navigation : Int -> List (SideNav.Entry Page msg)
navigation invitations =
    [ SideNav.item pageKeys { key = CalendarPage, label = "Calendar", href = "#/" } |> SideNav.withIcon Icon.calendar
    , SideNav.item pageKeys { key = WorkplacePage, label = "Company workspace", href = "#/workplace" }
    , SideNav.item pageKeys { key = InvitationsPage, label = "Invitations", href = "#/invitations" }
        |> SideNav.withIcon Icon.mail
        |> (if invitations > 0 then
                SideNav.withCount invitations

            else
                identity
           )
    , SideNav.item pageKeys { key = ImportPage, label = "Connections and import", href = "#/import" } |> SideNav.withIcon Icon.upload
    ]



-- MESSAGES


type Msg
    = NoOp
    | WorkplaceMsg Int Workplace.Msg
    | ConnectionsMsg Int Connections.Msg
    | ShellMsg AppShell.Msg
    | ToastMsg Toast.Msg
    | Tick Time.Posix
    | GotZone Time.Zone
    | GotZoneName Time.ZoneName
    | GotConfig (Result Problem { googleClientId : String, demo : List User })
      -- signing in
    | GotMe (Result Problem User)
    | SignInMsg SignIn.Msg
    | SignOut
    | SignedOutDone (Result Problem ())
      -- the session and the person's choices
    | GotSession (Result Api.Failure Api.Session)
    | UserMenuMsg Menu.Msg
    | ChooseLocale Locale.Locale
    | ChooseColorMode Theme.Mode
    | ChooseDensity Theme.Density
    | SavedPreferences (Result Api.Failure ())
      -- data
    | GotCalendars (Result Problem (List CalendarEntry))
    | GotEvents Int String (Result Problem (List Event))
    | GotPeople (Result Problem (List User))
    | GotInvites (Result Problem (List Event))
    | Reload
      -- navigation in time
    | MiniMsg Calendar.Msg
    | SetMode String
    | GridMsg TimeGrid.Msg
    | OpenGridEvent String
    | GotMoved (Result Problem Event)
    | GotZoneEras String (Result Http.Error Time.Zone)
    | RevealMorning
    | GoToday
    | GoPrevious
    | GoNext
      -- calendars in the sidebar
    | ToggleCalendar CalendarEntry Bool
    | GotListEntry (Result Problem CalendarEntry)
      -- event details
    | OpenOccurrence Occurrence
    | DetailsModalMsg Modal.Msg
    | Respond Event ResponseStatus
    | GotResponse (Result Problem Event)
      -- the event editor
    | OpenNew
    | EditOccurrence Occurrence
    | EditorModalMsg Modal.Msg
    | EditorSummary String
    | EditorAllDay Bool
    | EditorStartMsg DateTimePicker.Msg
    | EditorEndMsg DateTimePicker.Msg
    | EditorStartDayMsg DatePicker.Msg
    | EditorEndDayMsg DatePicker.Msg
    | EditorRepeatMsg RecurrencePicker.Msg
    | EditorCalendarMsg (Select.Msg String)
    | EditorColorMsg (Select.Msg String)
    | EditorLocation String
    | EditorDescription String
    | EditorGuestsMsg TagInput.Msg
    | SaveEvent
    | GotSaved (Result Problem Event)
      -- deleting
    | AskDeleteEvent Occurrence
    | SetDeleteAll Bool
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmPending
    | CancelPending
    | GotDeleted (Result Problem ())
      -- the calendar dialog and the import page
    | CalendarSettingsMsg CalendarSettings.Msg
    | ImportMsg Import.Msg


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        ShellMsg m ->
            let
                ( shell, cmd, address ) =
                    AppShell.update m model.shell
            in
            case address of
                Just url ->
                    let
                        route =
                            Route.parse url

                        page =
                            Route.page route

                        -- An address with a date opens that period.
                        moved =
                            case route of
                                Dated mode date ->
                                    showFocus { model | mode = mode, focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }

                                _ ->
                                    model
                    in
                    ( { moved | page = page, route = route, shell = AppShell.setPage (navigation (inviteCount model)) page shell }
                    , Cmd.batch
                        [ Cmd.map ShellMsg cmd
                        , if not (isSignedIn model) then
                            Cmd.none

                          else if page == CalendarPage then
                            Cmd.batch [ scrollToMorning, Api.calendarList GotCalendars ]

                          else if page == InvitationsPage then
                            loadInvites model

                          else
                            Cmd.none
                        ]
                    )

                Nothing ->
                    ( { model | shell = shell }, Cmd.map ShellMsg cmd )

        ToastMsg m ->
            Toast.update m model.toasts
                |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)

        Tick now ->
            let
                today =
                    Date.fromPosix model.zone now

                first =
                    Time.posixToMillis model.now == 0

                -- The first reading of the clock puts the calendar on today, unless the address named a date.
                opening =
                    if first && not model.routed then
                        today

                    else
                        model.focus
            in
            ( { model
                | now = now
                , writeKey = WriteKey.start (Time.posixToMillis now) model.writeKey
                , settings = Settings.withNow now model.settings
                , today = today
                , focus = opening
                , mini =
                    if first then
                        model.mini |> Calendar.setValue (Just opening) |> Calendar.showDate opening

                    else
                        model.mini
              }
                |> (if first then
                        showFocus

                    else
                        identity
                   )
            , if first && isSignedIn model then
                loadEvents { model | focus = opening }

              else
                Cmd.none
            )
                |> withTicket first

        GotZone zone ->
            let
                today =
                    Date.fromPosix zone model.now
            in
            ( { model
                | zone = zone
                , settings = Settings.withZone zone model.settings
                , today = today
                , focus =
                    if model.focus == Date.fromPosix model.zone model.now then
                        today

                    else
                        model.focus
              }
                |> showFocus
            , Cmd.none
            )

        GotZoneName zoneName ->
            case zoneName of
                Time.Name name ->
                    ( { model | zoneName = name }, Zone.fetch name (GotZoneEras name) )

                Time.Offset _ ->
                    ( model, Cmd.none )

        GotZoneEras name (Ok zone) ->
            if name == model.zoneName then
                -- The same zone with its changes of the clock: the grid lays out every week right.
                update (GotZone zone) model

            else
                ( model, Cmd.none )

        GotZoneEras _ (Err _) ->
            -- Keep the zone of `Time.here` (one offset all year).
            ( model, Cmd.none )

        GotConfig (Ok config) ->
            ( { model | demoUsers = config.demo }, Cmd.none )

        GotConfig (Err _) ->
            ( model, Cmd.none )

        WorkplaceMsg session inner ->
            if session /= model.workSession || not (working model) then
                ( model, Cmd.none )

            else
                let
                    ( workplace, cmd ) =
                        Workplace.update inner (Workplace.withClock (Time.posixToMillis model.now) model.workplace)
                in
                ( { model | workplace = workplace }, Cmd.map (WorkplaceMsg session) cmd )

        ConnectionsMsg session inner ->
            if session /= model.workSession || not (working model) then
                ( model, Cmd.none )

            else
                let
                    ( connections, cmd ) =
                        Connections.update inner (Connections.withClock (Time.posixToMillis model.now) model.connections)
                in
                ( { model | connections = connections }, Cmd.map (ConnectionsMsg session) cmd )

        GotMe (Ok user) ->
            signedIn user model

        GotMe (Err _) ->
            ( { model | auth = SignedOut }, Cmd.none )

        SignInMsg inner ->
            let
                ( signIn, cmd, outs ) =
                    SignIn.update { zoneName = model.zoneName } inner model.signIn
            in
            ( { model | signIn = signIn }, Cmd.map SignInMsg cmd )
                |> andThen (applyOuts outs)

        SignOut ->
            -- Busy until signed out: the workplace and connections send nothing more (see `working`).
            ( { model | signingOut = True }, Api.logout SignedOutDone )

        GotSession (Ok session) ->
            let
                -- A choice made before the answer arrived is newer than what the server kept.
                settings =
                    if model.prefTouched then
                        model.settings

                    else
                        Decode.decodeValue (Settings.preferencesDecoder model.settings) session.preferences
                            |> Result.withDefault model.settings
            in
            ( { model | settings = settings, role = session.role, permissions = session.permissions }
            , savePreferences (Encode.encode 0 (Settings.encodePreferences settings))
            )

        GotSession (Err _) ->
            ( model, Cmd.none )

        UserMenuMsg inner ->
            Menu.update inner model.userMenu
                |> Tuple.mapBoth (\menu -> { model | userMenu = menu }) (Cmd.map UserMenuMsg)

        ChooseLocale locale ->
            choosePreference (Settings.withLocale locale model.settings) model

        ChooseColorMode mode ->
            choosePreference (Settings.withMode mode model.settings) model

        ChooseDensity density ->
            choosePreference (Settings.withDensity density model.settings) model

        SavedPreferences result ->
            let
                answered =
                    case result of
                        Err failure ->
                            -- A refused value is not sent again; a lost answer keeps its key for the next try.
                            if failure.status == 0 || failure.status == -1 then
                                { model | prefSaving = False }

                            else
                                { model | prefSaving = False, prefKey = WriteKey.confirm model.prefKey }

                        Ok () ->
                            { model | prefSaving = False, prefKey = WriteKey.confirm model.prefKey }
            in
            if answered.prefDirty then
                sendPreferences answered

            else
                ( answered, Cmd.none )

        SignedOutDone _ ->
            ( { model | auth = SignedOut, signingOut = False, signIn = SignIn.idle model.signIn, calendars = Loading, events = Dict.empty, invites = Loading, people = [], workplace = Workplace.init (model.workSession + 1), connections = Connections.init (model.workSession + 1), workSession = model.workSession + 1 }, Cmd.none )

        GotCalendars result ->
            let
                next =
                    { model | calendars = Remote.settle model.calendars result }
            in
            ( next, loadEvents next )
                |> withTicket True

        GotEvents ticket calendarId result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                case result of
                    Ok events ->
                        ( { model | events = Dict.insert calendarId events model.events, eventsProblem = Nothing }, Cmd.none )

                    Err problem ->
                        ( { model | eventsProblem = Just problem }, Cmd.none )

        GotPeople result ->
            ( { model | people = Result.withDefault model.people result }, Cmd.none )

        GotInvites result ->
            let
                next =
                    { model | invites = Remote.fromResult result }
            in
            ( { next | shell = AppShell.setPage (navigation (inviteCount next)) model.page model.shell }, Cmd.none )

        Reload ->
            reloadAll model

        MiniMsg m ->
            let
                ( mini, cmd ) =
                    Calendar.update m model.mini

                chosen =
                    Calendar.value mini
            in
            if chosen /= Calendar.value model.mini then
                case chosen of
                    Just date ->
                        goTo date { model | mini = mini }
                            |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map MiniMsg cmd ])

                    Nothing ->
                        ( { model | mini = mini }, Cmd.map MiniMsg cmd )

            else
                ( { model | mini = mini }, Cmd.map MiniMsg cmd )

        SetMode key ->
            let
                next =
                    showFocus { model | mode = modeFromKey key }
            in
            ( next, Cmd.batch [ loadEvents next, scrollToMorning ] )
                |> withTicket True

        GridMsg m ->
            let
                ( grid, cmd ) =
                    TimeGrid.update m model.grid

                gridCmd =
                    Cmd.map GridMsg cmd

                range =
                    TimeGrid.visibleRange grid

                after =
                    { model | grid = grid }
            in
            case TimeGrid.change Occurrence.ids model.grid grid of
                Just change ->
                    applyChange change after
                        |> Tuple.mapSecond (\c -> Cmd.batch [ gridCmd, c ])

                Nothing ->
                    if range /= TimeGrid.visibleRange model.grid then
                        -- PageUp, PageDown or a held event past the edge: the grid shows another period.
                        let
                            date =
                                case model.mode of
                                    MonthMode ->
                                        Date.addDays 7 range.from

                                    _ ->
                                        range.from

                            next =
                                { after | focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
                        in
                        if fetchRange next == fetchRange model then
                            ( next, gridCmd )

                        else
                            ( next, Cmd.batch [ gridCmd, loadEvents next ] ) |> withTicket True

                    else
                        ( after, gridCmd )

        OpenGridEvent key ->
            case findOccurrence key model of
                Just occ ->
                    update (OpenOccurrence occ) model

                Nothing ->
                    ( model, Cmd.none )

        GotMoved (Ok saved) ->
            case model.moving of
                Just m ->
                    let
                        calendarId =
                            m.occurrence.calendar.id

                        -- The saved event replaces the old one at once, so the draft does not jump back.
                        events =
                            Dict.update calendarId
                                (Maybe.map
                                    (List.map
                                        (\e ->
                                            if e.id == saved.id then
                                                { saved | recurrence = e.recurrence }

                                            else
                                                e
                                        )
                                    )
                                )
                                model.events

                        key =
                            saved.id ++ "/" ++ Date.toIso (Date.fromEpochDay (floor (toFloat (Occurrence.wallOf saved.start) / 1440)))
                    in
                    ( { model | moving = Nothing, events = events }
                    , Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids key model.grid)
                    )

                Nothing ->
                    ( model, Cmd.none )

        GotMoved (Err problem) ->
            -- The draft goes and the event springs back to where it was.
            toast Theme.Danger ("The event could not be moved: " ++ Api.message problem) { model | moving = Nothing }

        RevealMorning ->
            ( model, Cmd.map GridMsg (TimeGrid.reveal (7 * 60) model.grid) )

        GoToday ->
            goTo model.today model

        GoPrevious ->
            goTo (step -1 model) model

        GoNext ->
            goTo (step 1 model) model

        ToggleCalendar entry on ->
            let
                next =
                    { model
                        | calendars =
                            Remote.map
                                (List.map
                                    (\c ->
                                        if c.id == entry.id then
                                            { c | selected = on }

                                        else
                                            c
                                    )
                                )
                                model.calendars
                    }
            in
            ( next
            , Cmd.batch
                [ Api.patchListEntry entry.id [ ( "selected", Encode.bool on ) ] GotListEntry
                , if on then
                    loadCalendar next entry.id

                  else
                    Cmd.none
                ]
            )

        GotListEntry (Ok entry) ->
            ( replaceEntry entry model, Cmd.none )

        GotListEntry (Err problem) ->
            toast Theme.Danger (Api.message problem) model

        OpenOccurrence occ ->
            let
                -- An agenda row is the opener; the grid gets the focus back through TimeGrid.focusEvent.
                ( opener, returnTo ) =
                    if model.mode == AgendaMode then
                        ( Agenda.openerId occ, Nothing )

                    else
                        ( "", Just occ.key )

                ( modal, cmd ) =
                    Modal.open opener model.detailsModal
            in
            ( { model | details = Just occ, detailsModal = modal, returnTo = returnTo }, Cmd.map DetailsModalMsg cmd )

        DetailsModalMsg m ->
            Modal.update m model.detailsModal
                |> Tuple.mapBoth (\s -> { model | detailsModal = s }) (Cmd.map DetailsModalMsg)
                |> afterClose model.detailsModal .detailsModal

        Respond event status ->
            case model.auth of
                SignedIn user ->
                    ( model, Api.respond "primary" event user.email status GotResponse )

                _ ->
                    ( model, Cmd.none )

        GotResponse (Ok event) ->
            let
                answer =
                    Gcal.selfAttendee event |> Maybe.map .responseStatus |> Maybe.withDefault NeedsAction

                updateDetails occ =
                    if occ.event.id == event.id then
                        { occ | event = { event | recurrence = occ.event.recurrence } }

                    else
                        occ
            in
            toast Theme.Success ("You answered " ++ Copy.answerText Locale.en answer ++ " to " ++ event.summary ++ ".") { model | details = Maybe.map updateDetails model.details }
                |> andThen reloadAll

        GotResponse (Err problem) ->
            toast Theme.Danger (Api.message problem) model

        OpenNew ->
            openEditor (newEditor model.focus (nextHour model) (primaryId model)) "create-event" { model | returnTo = Nothing }

        EditOccurrence occ ->
            let
                ( details, cmd ) =
                    Modal.close model.detailsModal

                ( next, editCmd ) =
                    openEditor (editorFor occ) "" { model | detailsModal = details }
            in
            ( next, Cmd.batch [ Cmd.map DetailsModalMsg cmd, editCmd ] )

        EditorModalMsg m ->
            Modal.update m model.editorModal
                |> Tuple.mapBoth (\s -> { model | editorModal = s }) (Cmd.map EditorModalMsg)
                |> afterClose model.editorModal .editorModal

        EditorSummary text ->
            updateEditor (\e -> { e | summary = text }) model

        EditorAllDay on ->
            updateEditor (\e -> { e | allDay = on }) model

        EditorStartMsg m ->
            let
                editor =
                    model.editor

                ( start, cmd ) =
                    DateTimePicker.update m editor.start

                end =
                    case ( DateTimePicker.value editor.start, DateTimePicker.value start, DateTimePicker.value editor.end ) of
                        ( Just before, Just after, Just oldEnd ) ->
                            if before /= after then
                                DateTimePicker.setValue (Just (fromWall (toWall after + toWall oldEnd - toWall before))) editor.end

                            else
                                editor.end

                        _ ->
                            editor.end

                repeat =
                    case DateTimePicker.value start of
                        Just dt ->
                            RecurrencePicker.setStart dt.date editor.repeat

                        Nothing ->
                            editor.repeat
            in
            ( { model | editor = { editor | start = start, end = end, repeat = repeat, problem = Nothing } }, Cmd.map EditorStartMsg cmd )

        EditorEndMsg m ->
            let
                editor =
                    model.editor

                ( end, cmd ) =
                    DateTimePicker.update m editor.end
            in
            ( { model | editor = { editor | end = end, problem = Nothing } }, Cmd.map EditorEndMsg cmd )

        EditorStartDayMsg m ->
            let
                editor =
                    model.editor

                ( startDay, cmd ) =
                    DatePicker.update m editor.startDay

                endDay =
                    case ( DatePicker.value editor.startDay, DatePicker.value startDay, DatePicker.value editor.endDay ) of
                        ( Just before, Just after, Just oldEnd ) ->
                            if before /= after then
                                DatePicker.setValue (Just (Date.addDays (Date.diffDays before oldEnd) after)) editor.endDay

                            else
                                editor.endDay

                        _ ->
                            editor.endDay

                repeat =
                    case DatePicker.value startDay of
                        Just date ->
                            RecurrencePicker.setStart date editor.repeat

                        Nothing ->
                            editor.repeat
            in
            ( { model | editor = { editor | startDay = startDay, endDay = endDay, repeat = repeat, problem = Nothing } }, Cmd.map EditorStartDayMsg cmd )

        EditorEndDayMsg m ->
            let
                editor =
                    model.editor

                ( endDay, cmd ) =
                    DatePicker.update m editor.endDay
            in
            ( { model | editor = { editor | endDay = endDay, problem = Nothing } }, Cmd.map EditorEndDayMsg cmd )

        EditorRepeatMsg m ->
            let
                editor =
                    model.editor

                ( repeat, cmd ) =
                    RecurrencePicker.update m editor.repeat
            in
            ( { model | editor = { editor | repeat = repeat } }, Cmd.map EditorRepeatMsg cmd )

        EditorCalendarMsg m ->
            let
                editor =
                    model.editor

                ( calendar, cmd ) =
                    Select.update m editor.calendar
            in
            ( { model | editor = { editor | calendar = calendar } }, Cmd.map EditorCalendarMsg cmd )

        EditorColorMsg m ->
            let
                editor =
                    model.editor

                ( color, cmd ) =
                    Select.update m editor.color
            in
            ( { model | editor = { editor | color = color } }, Cmd.map EditorColorMsg cmd )

        EditorLocation text ->
            updateEditor (\e -> { e | location = text }) model

        EditorDescription text ->
            updateEditor (\e -> { e | description = text }) model

        EditorGuestsMsg m ->
            let
                editor =
                    model.editor

                ( guests, cmd ) =
                    TagInput.update m editor.guests
            in
            ( { model | editor = { editor | guests = guests } }, Cmd.map EditorGuestsMsg cmd )

        SaveEvent ->
            let
                editor =
                    model.editor
            in
            case Editor.buildEvent { zoneName = model.zoneName, primaryId = primaryId model } editor of
                Err problem ->
                    ( { model | editor = { editor | problem = Just problem } }, Cmd.none )

                Ok ( calendarId, event ) ->
                    let
                        next =
                            { model | editor = { editor | busy = True, problem = Nothing } }
                    in
                    case editor.original of
                        Just occ ->
                            ( next, Api.patchEvent occ.calendar.id occ.event.id model.zoneName (Gcal.encodeEvent event) GotSaved )

                        Nothing ->
                            let
                                ( writeKey, key ) =
                                    WriteKey.for calendarId (Gcal.encodeEvent event) model.writeKey
                            in
                            ( { next | writeKey = writeKey }, Api.insertEvent key calendarId model.zoneName event GotSaved )

        GotSaved (Ok event) ->
            let
                editor =
                    model.editor

                ( modal, cmd ) =
                    Modal.close model.editorModal
            in
            toast Theme.Success
                ((if event.summary == "" then
                    "The event"

                  else
                    "“" ++ event.summary ++ "”"
                 )
                    ++ " was saved."
                )
                { model | editor = { editor | busy = False }, editorModal = modal, writeKey = WriteKey.confirm model.writeKey }
                |> andThen reloadAll
                |> andThen returnFocus
                |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map EditorModalMsg cmd ])

        GotSaved (Err problem) ->
            let
                editor =
                    model.editor
            in
            ( { model | editor = { editor | busy = False, problem = Just (Api.message problem) } }, Cmd.none )

        AskDeleteEvent occ ->
            ask (DeleteEvent occ) "details-delete" { model | deleteAll = False }

        SetDeleteAll all ->
            ( { model | deleteAll = all }, Cmd.none )

        ConfirmMsg m ->
            ConfirmDialog.update m model.confirm
                |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

        CancelPending ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            ( { model | confirm = confirm, pending = Nothing }, Cmd.map ConfirmMsg cmd )

        ConfirmPending ->
            let
                busy =
                    { model | confirm = ConfirmDialog.setBusy model.confirm }
            in
            case model.pending of
                Just (DeleteEvent occ) ->
                    if Ui.isRecurring occ.event && not model.deleteAll then
                        ( busy
                        , Api.patchEvent occ.calendar.id
                            occ.event.id
                            model.zoneName
                            (Encode.object [ ( "recurrence", Encode.list Encode.string (occ.event.recurrence ++ [ Editor.exdateLine model.zoneName occ ]) ) ])
                            (GotDeleted << Result.map (\_ -> ()))
                        )

                    else
                        ( busy, Api.deleteEvent occ.calendar.id occ.event.id GotDeleted )

                Just (DeleteCalendar entry) ->
                    ( busy, Api.deleteCalendar entry.id GotDeleted )

                Just (Unsubscribe entry) ->
                    ( busy, Api.unsubscribe entry.id GotDeleted )

                Nothing ->
                    ( model, Cmd.none )

        GotDeleted (Ok ()) ->
            let
                ( confirm, confirmCmd ) =
                    ConfirmDialog.close model.confirm

                ( details, detailsCmd ) =
                    Modal.close model.detailsModal

                ( calendarSettings, calendarCmd ) =
                    CalendarSettings.close model.calendarSettings

                text =
                    case model.pending of
                        Just (DeleteEvent _) ->
                            "The event was deleted."

                        Just (DeleteCalendar entry) ->
                            "The calendar “" ++ entry.summary ++ "” was deleted."

                        Just (Unsubscribe entry) ->
                            "“" ++ entry.summary ++ "” was removed from your list."

                        Nothing ->
                            "Done."
            in
            toast Theme.Success text { model | confirm = confirm, detailsModal = details, calendarSettings = calendarSettings, pending = Nothing }
                |> andThen reloadAll
                |> andThen returnFocus
                |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map ConfirmMsg confirmCmd, Cmd.map DetailsModalMsg detailsCmd, Cmd.map CalendarSettingsMsg calendarCmd ])

        GotDeleted (Err problem) ->
            ( { model | confirm = ConfirmDialog.setFailed problem model.confirm }, Cmd.none )

        CalendarSettingsMsg inner ->
            case contextOf model of
                Just ctx ->
                    let
                        ( calendarSettings, cmd, outs ) =
                            CalendarSettings.update ctx inner model.calendarSettings
                    in
                    ( { model | calendarSettings = calendarSettings }, Cmd.map CalendarSettingsMsg cmd )
                        |> andThen (applyOuts outs)

                Nothing ->
                    ( model, Cmd.none )

        ImportMsg inner ->
            case contextOf model of
                Just ctx ->
                    let
                        ( import_, cmd, outs ) =
                            Import.update ctx inner model.import_
                    in
                    ( { model | import_ = import_ }, Cmd.map ImportMsg cmd )
                        |> andThen (applyOuts outs)

                Nothing ->
                    ( model, Cmd.none )



-- UPDATE HELPERS


andThen : (Model -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThen f ( model, cmd ) =
    let
        ( next, cmd2 ) =
            f model
    in
    ( next, Cmd.batch [ cmd, cmd2 ] )


{-| A new ticket for the event requests that the command just sent, so that
older answers are dropped. `loadEvents` reads `model.ticket + 1`.
-}
withTicket : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
withTicket bump ( model, cmd ) =
    if bump then
        ( { model | ticket = model.ticket + 1 }, cmd )

    else
        ( model, cmd )


toast : Theme.Tone -> String -> Model -> ( Model, Cmd Msg )
toast tone text model =
    Toast.push [ Toast.tone tone, Toast.message text ] model.toasts
        |> Tuple.mapBoth (\t -> { model | toasts = t }) (Cmd.map ToastMsg)


replaceEntry : CalendarEntry -> Model -> Model
replaceEntry entry model =
    { model
        | calendars =
            Remote.map
                (List.map
                    (\c ->
                        if c.id == entry.id then
                            entry

                        else
                            c
                    )
                )
                model.calendars
    }


{-| What every page is given, once someone is signed in.
-}
contextOf : Model -> Maybe Context
contextOf model =
    case model.auth of
        SignedIn user ->
            Just (contextFor user model)

        _ ->
            Nothing


contextFor : User -> Model -> Context
contextFor user model =
    { settings = model.settings
    , user = user
    , zone = model.zone
    , zoneName = model.zoneName
    , now = model.now
    , today = model.today
    , calendars = Remote.toMaybe model.calendars |> Maybe.withDefault []
    , people = model.people
    }


{-| Does what the pages asked for, in the order they asked.
-}
applyOuts : List Out -> Model -> ( Model, Cmd Msg )
applyOuts outs model =
    List.foldl (\out acc -> andThen (applyOut out) acc) ( model, Cmd.none ) outs


applyOut : Out -> Model -> ( Model, Cmd Msg )
applyOut out model =
    case out of
        Notify tone text ->
            toast tone text model

        Context.Reload ->
            reloadAll model

        SignedInAs user ->
            signedIn user model

        EntryChanged entry ->
            ( replaceEntry entry model, Cmd.none )

        AskDeleteCalendar entry ->
            ask (DeleteCalendar entry) "calendar-delete" model

        AskUnsubscribe entry ->
            ask (Unsubscribe entry) "calendar-unsubscribe" model


ask : Pending -> String -> Model -> ( Model, Cmd Msg )
ask pending opener model =
    let
        ( confirm, cmd ) =
            ConfirmDialog.open opener model.confirm
    in
    ( { model | pending = Just pending, confirm = confirm }, Cmd.map ConfirmMsg cmd )


isSignedIn : Model -> Bool
isSignedIn model =
    case model.auth of
        SignedIn _ ->
            True

        _ ->
            False


{-| Signed in and not signing out: a request sent while the sign-out is on its way
would be refused (401).
-}
working : Model -> Bool
working model =
    isSignedIn model && not model.signingOut


signedIn : User -> Model -> ( Model, Cmd Msg )
signedIn user model =
    let
        session =
            model.workSession + 1

        ( workplace, cmd ) =
            Workplace.load (Workplace.init session)

        ( connections, connectionCmd ) =
            Connections.load (Connections.init session)
    in
    ( { model | auth = SignedIn user, prefTouched = False, calendars = Loading, workplace = workplace, connections = connections, workSession = session }
    , Cmd.batch [ Api.session GotSession, Api.calendarList GotCalendars, Api.people GotPeople, loadInvites model, scrollToMorning, Cmd.map (WorkplaceMsg session) cmd, Cmd.map (ConnectionsMsg session) connectionCmd ]
    )


userMenuItems : Settings.Settings -> List (Menu.Item Msg)
userMenuItems settings =
    let
        locale =
            Settings.locale settings

        mode =
            Settings.mode settings

        density =
            Settings.density settings
    in
    Menu.heading "Language"
        :: List.map (\( value, name ) -> Menu.radioItem name (locale == value) (ChooseLocale value)) [ ( Locale.en, "English" ), ( Locale.nb, "Norsk bokmål" ) ]
        ++ [ Menu.separator, Menu.heading "Mode" ]
        ++ List.map (\( value, name ) -> Menu.radioItem name (mode == value) (ChooseColorMode value)) [ ( Theme.Light, "Light" ), ( Theme.Dark, "Dark" ), ( Theme.System, "System" ) ]
        ++ [ Menu.separator, Menu.heading "Density" ]
        ++ List.map (\( value, name ) -> Menu.radioItem name (density == value) (ChooseDensity value)) [ ( Theme.Compact, "Compact" ), ( Theme.Normal, "Normal" ), ( Theme.Comfortable, "Comfortable" ) ]


{-| Keeps a choice of the language, mode or density: on screen, in `localStorage` through
the port (so the sign-in page already has it) and on the server (so a new sign-in has it).
-}
choosePreference : Settings.Settings -> Model -> ( Model, Cmd Msg )
choosePreference settings model =
    let
        chosen =
            { model | settings = settings, prefTouched = True }

        ( next, cmd ) =
            if model.prefSaving then
                -- One save at a time: the server may handle two requests in either order, so
                -- the newest choice goes out when the one in flight is answered.
                ( { chosen | prefDirty = True }, Cmd.none )

            else
                sendPreferences chosen
    in
    ( next, Cmd.batch [ savePreferences (Encode.encode 0 (Settings.encodePreferences settings)), cmd ] )


sendPreferences : Model -> ( Model, Cmd Msg )
sendPreferences model =
    case model.auth of
        SignedIn _ ->
            let
                preferences =
                    Settings.encodePreferences model.settings

                ( prefKey, key ) =
                    WriteKey.for "api/preferences" preferences (WriteKey.start (Time.posixToMillis model.now) model.prefKey)
            in
            ( { model | prefKey = prefKey, prefSaving = True, prefDirty = False }
            , Api.putPreferences key preferences SavedPreferences
            )

        _ ->
            ( model, Cmd.none )


reloadAll : Model -> ( Model, Cmd Msg )
reloadAll model =
    ( { model | calendars = Remote.refresh model.calendars }
    , Cmd.batch [ Api.calendarList GotCalendars, loadInvites model ]
    )


loadInvites : Model -> Cmd Msg
loadInvites model =
    Api.events { calendarId = "primary", from = model.today, to = Date.addDays 366 model.today, zone = model.zoneName } GotInvites


{-| The events of every shown calendar for the period on screen. Answers carry
`model.ticket + 1` (see `withTicket`).
-}
loadEvents : Model -> Cmd Msg
loadEvents model =
    case Remote.toMaybe model.calendars of
        Just calendars ->
            calendars
                |> List.filter .selected
                |> List.map (\c -> loadCalendarWith (model.ticket + 1) model c.id)
                |> Cmd.batch

        Nothing ->
            Cmd.none


loadCalendar : Model -> String -> Cmd Msg
loadCalendar model id =
    loadCalendarWith model.ticket model id


loadCalendarWith : Int -> Model -> String -> Cmd Msg
loadCalendarWith ticket model id =
    let
        ( from, to ) =
            fetchRange model
    in
    Api.events { calendarId = id, from = from, to = to, zone = model.zoneName } (GotEvents ticket id)


goTo : Date -> Model -> ( Model, Cmd Msg )
goTo date model =
    let
        next =
            showFocus { model | focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
    in
    if fetchRange next == fetchRange model then
        ( next, Cmd.none )

    else
        ( next, loadEvents next ) |> withTicket True


{-| Scrolls the hours to 07:00 once the grid is drawn.
-}
scrollToMorning : Cmd Msg
scrollToMorning =
    Process.sleep 200
        |> Task.perform (\_ -> RevealMorning)


{-| The grid shows the period of `focus` in the span of `mode`.
-}
showFocus : Model -> Model
showFocus model =
    { model | grid = model.grid |> TimeGrid.setSpan (spanOf model.mode) |> TimeGrid.showDate model.focus }


spanOf : Mode -> TimeGrid.Span
spanOf mode =
    case mode of
        DayMode ->
            TimeGrid.day

        WorkWeekMode ->
            TimeGrid.workWeek

        MonthMode ->
            TimeGrid.month Time.Mon

        _ ->
            TimeGrid.week Time.Mon


step : Int -> Model -> Date
step direction model =
    case model.mode of
        DayMode ->
            Date.addDays direction model.focus

        WorkWeekMode ->
            Date.addDays (7 * direction) model.focus

        WeekMode ->
            Date.addDays (7 * direction) model.focus

        MonthMode ->
            Date.addMonths direction model.focus

        AgendaMode ->
            Date.addDays (30 * direction) model.focus


mondayOf : Date -> Date
mondayOf date =
    Date.addDays (1 - Date.weekday date) date


{-| The dates on screen, `to` exclusive: the grid's own range, or the 30 days of
the agenda.
-}
visibleRange : Model -> ( Date, Date )
visibleRange model =
    case model.mode of
        AgendaMode ->
            ( model.focus, Date.addDays 30 model.focus )

        _ ->
            let
                range =
                    TimeGrid.visibleRange model.grid
            in
            ( range.from, Date.addDays 1 range.to )


{-| What is fetched: the six weeks of the month around the period on screen, so
moving a day or a week inside a month asks the server nothing.
-}
fetchRange : Model -> ( Date, Date )
fetchRange model =
    let
        ( from, to ) =
            visibleRange model

        monthFirst =
            mondayOf (Date.startOfMonth model.focus)
    in
    ( minDate from monthFirst, maxDate to (Date.addDays 42 monthFirst) )


minDate : Date -> Date -> Date
minDate a b =
    if Date.compare a b == GT then
        b

    else
        a


maxDate : Date -> Date -> Date
maxDate a b =
    if Date.compare a b == GT then
        a

    else
        b


primaryId : Model -> String
primaryId model =
    Remote.toMaybe model.calendars
        |> Maybe.andThen (List.filter .primary >> List.head)
        |> Maybe.map .id
        |> Maybe.withDefault "primary"


nextHour : Model -> Int
nextHour model =
    min (22 * 60) ((Time.toHour model.zone model.now + 1) * 60)


inviteCount : Model -> Int
inviteCount model =
    List.length (pendingInvites model) + Connections.unread model.connections


pendingInvites : Model -> List Event
pendingInvites model =
    Invitations.pending model.invites


updateEditor : (Editor -> Editor) -> Model -> ( Model, Cmd Msg )
updateEditor f model =
    ( { model | editor = f model.editor }, Cmd.none )


{-| When a dialog opened from the grid has just closed, the focus goes back to the
grid: to the event it was about, or to the slots it was made from.
-}
afterClose : Modal.State -> (Model -> Modal.State) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
afterClose before get ( model, cmd ) =
    if Modal.isOpen before && not (Modal.isOpen (get model)) then
        returnFocus model |> Tuple.mapSecond (\c -> Cmd.batch [ cmd, c ])

    else
        ( model, cmd )


returnFocus : Model -> ( Model, Cmd Msg )
returnFocus model =
    case model.returnTo of
        Just "" ->
            ( { model | returnTo = Nothing }, Cmd.map GridMsg (TimeGrid.focus model.grid) )

        Just key ->
            ( { model | returnTo = Nothing }, Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids key model.grid) )

        Nothing ->
            ( model, Cmd.none )


{-| The occurrence of a grid event, among those fetched (a held event may have
been carried past the period on screen).
-}
findOccurrence : String -> Model -> Maybe Occurrence
findOccurrence key model =
    let
        ( from, to ) =
            fetchRange model
    in
    Occurrence.between (Remote.toMaybe model.calendars |> Maybe.withDefault []) model.events from to
        |> List.filter (\o -> o.key == key)
        |> List.head


{-| A finished gesture on the grid. A new event opens the editor with that time; a
move or resize of an event the person may change is saved at once (drawn as a
draft until the answer), and anything else springs back.
-}
applyChange : TimeGrid.Change String -> Model -> ( Model, Cmd Msg )
applyChange change model =
    let
        when =
            TimeGrid.changeWhen change
    in
    case TimeGrid.changeEvent change of
        Nothing ->
            openEditor (editorAt model when) "" { model | returnTo = Just "" }

        Just key ->
            case ( findOccurrence key model, model.moving ) of
                ( Just occ, Nothing ) ->
                    if Occurrence.isLocked occ then
                        ( model, Cmd.none )

                    else
                        let
                            ( start, end ) =
                                eventTimes model when
                        in
                        ( { model | moving = Just { occurrence = occ, when = when } }
                        , Api.patchEvent occ.calendar.id
                            occ.event.id
                            model.zoneName
                            (Encode.object [ ( "start", Gcal.encodeEventTime start ), ( "end", Gcal.encodeEventTime end ) ])
                            GotMoved
                        )

                _ ->
                    ( model, Cmd.none )


{-| The start and end of an event for a time of the grid: wall clock times in the
person's zone, or whole days with the exclusive end of the Google API.
-}
eventTimes : Model -> TimeGrid.When -> ( EventTime, EventTime )
eventTimes model when =
    case when of
        TimeGrid.Timed t ->
            let
                timed posix =
                    let
                        wall =
                            Zone.posixToWall model.zone posix

                        day =
                            floor (toFloat wall / 1440)
                    in
                    Timed { date = Date.fromEpochDay day, minute = wall - day * 1440, offset = "", timeZone = model.zoneName }
            in
            ( timed t.start, timed t.end )

        TimeGrid.AllDay d ->
            ( AllDay d.from, AllDay (Date.addDays 1 d.to) )


{-| The editor of a new event at a time chosen on the grid.
-}
editorAt : Model -> TimeGrid.When -> Editor
editorAt model when =
    case eventTimes model when of
        ( Timed s, Timed e ) ->
            let
                base =
                    newEditor s.date s.minute (primaryId model)
            in
            { base
                | end = DateTimePicker.setValue (Just (fromWall (Date.toEpochDay e.date * 1440 + e.minute))) base.end
                , endDay = DatePicker.setValue (Just e.date) base.endDay
            }

        ( AllDay s, AllDay e ) ->
            let
                base =
                    newEditor s 540 (primaryId model)
            in
            { base | allDay = True, endDay = DatePicker.setValue (Just (Date.addDays -1 e)) base.endDay }

        _ ->
            newEditor model.focus (nextHour model) (primaryId model)


{-| The events of the grid: the occurrences of the period, with the move being
saved drawn as a draft in place of its occurrence.
-}
gridEvents : Model -> List Occurrence -> List (TimeGrid.Event String)
gridEvents model occurrences =
    case model.moving of
        Just m ->
            TimeGrid.event m.occurrence.key { title = Occurrence.title m.occurrence, when = m.when } [ TimeGrid.pending, TimeGrid.locked ]
                :: List.filterMap
                    (\o ->
                        if o.key == m.occurrence.key then
                            Nothing

                        else
                            Just (Occurrence.toGridEvent model.zone o)
                    )
                    occurrences

        Nothing ->
            List.map (Occurrence.toGridEvent model.zone) occurrences


openEditor : Editor -> String -> Model -> ( Model, Cmd Msg )
openEditor editor opener model =
    let
        ( modal, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ "event-title" ] model.editorModal)
    in
    ( { model | editor = editor, editorModal = modal }, Cmd.map EditorModalMsg cmd )



-- VIEW


view : Model -> Browser.Document Msg
view model =
    { title =
        case ( Time.posixToMillis model.now == 0, model.page ) of
            ( True, _ ) ->
                Route.title (Settings.locale model.settings) Route.Home

            ( _, CalendarPage ) ->
                periodTitle model ++ " · " ++ Route.title (Settings.locale model.settings) Route.Home

            _ ->
                Route.title (Settings.locale model.settings) model.route
    , body =
        [ Klar.stylesheetFor model.settings
        , case ( Time.posixToMillis model.now == 0, model.auth ) of
            ( True, _ ) ->
                Layout.container [ Layout.padding 8 ] [ Spinner.view [ Spinner.label "Loading" ] ]

            ( _, Checking ) ->
                Layout.container [ Layout.padding 8 ] [ Spinner.view [ Spinner.label "Loading" ] ]

            ( _, SignedOut ) ->
                SignIn.view model.settings model.demoUsers model.signIn |> Html.map SignInMsg

            ( _, SignedIn user ) ->
                let
                    ctx =
                        contextFor user model
                in
                AppShell.view
                    [ AppShell.state ShellMsg model.shell
                    , AppShell.settings model.settings
                    , AppShell.brand (AppShell.brandLink { name = "Northstar", href = "#/workplace", logo = Nothing })
                    , AppShell.sidebar (viewSidebar model)
                    , AppShell.userName user.name
                    , AppShell.userRole user.email
                    , AppShell.userMenu
                        (Menu.view UserMenuMsg
                            [ Menu.kebab "Account menu"
                            , Menu.alignEnd
                            , Menu.settings model.settings
                            , Menu.items (userMenuItems model.settings)
                            ]
                            model.userMenu
                        )
                    , AppShell.actions [ Button.view [ Button.ghost, Button.small, Button.icon Icon.logOut, Button.onClick SignOut ] "Sign out" ]
                    , AppShell.overlays
                        [ EventDetails.view { modal = model.detailsModal, onModal = DetailsModalMsg, onDelete = AskDeleteEvent, onEdit = EditOccurrence, onRespond = Respond } model.details
                        , viewEditor model
                        , CalendarSettings.view ctx model.calendarSettings |> Overlay.map CalendarSettingsMsg
                        , viewConfirm model
                        , Toast.view ToastMsg [] model.toasts
                        ]
                    ]
                    [ case model.page of
                        CalendarPage ->
                            viewCalendarPage model

                        WorkplacePage ->
                            Workplace.view model.workplace |> Html.map (WorkplaceMsg model.workSession)

                        InvitationsPage ->
                            viewInvitations ctx model

                        ImportPage ->
                            viewImport ctx model
                    ]
        ]
    }



-- SIDEBAR


viewSidebar : Model -> Html Msg
viewSidebar model =
    let
        calendars =
            Remote.toMaybe model.calendars |> Maybe.withDefault []

        mine =
            List.filter (\c -> c.accessRole == Owner) calendars

        others =
            List.filter (\c -> c.accessRole /= Owner) calendars
    in
    Layout.stack [ Layout.gap 4, Layout.padding 3 ]
        [ AppShell.sideNav ShellMsg [ SideNav.entries (navigation (inviteCount model)), SideNav.ariaLabel "Pages" ] model.shell
        , Button.view [ Button.primary, Button.block, Button.icon Icon.plus, Button.onClick OpenNew, Button.id "create-event-side" ] "Create event"
        , Calendar.view MiniMsg [ Calendar.ariaLabel "Go to date", Calendar.size Theme.Small ] (Calendar.setToday model.today model.mini)
        , calendarSection "My calendars"
            (Just (Button.iconOnly [ Button.ghost, Button.small, Button.onClick (CalendarSettingsMsg CalendarSettings.OpenNew), Button.id "new-calendar" ] Icon.plus "New calendar"))
            mine
        , if List.isEmpty others then
            Html.text ""

          else
            calendarSection "Other calendars" Nothing others
        ]


calendarSection : String -> Maybe (Html Msg) -> List CalendarEntry -> Html Msg
calendarSection title action entries =
    Html.section [ Attr.attribute "aria-label" title ]
        [ Layout.row [ Layout.alignCenter, Layout.justifyBetween ]
            [ Text.overline title, Maybe.withDefault (Html.text "") action ]
        , Layout.stack [ Layout.gap 1 ] (List.map calendarRow entries)
        ]


calendarRow : CalendarEntry -> Html Msg
calendarRow entry =
    -- KLAR GAP: a checkbox has no color of its own, so a swatch stands beside it
    Layout.row [ Layout.alignCenter, Layout.gap 2 ]
        [ Html.span
            [ Attr.style "flex" "none"
            , Attr.style "width" "12px"
            , Attr.style "height" "12px"
            , Attr.style "border-radius" "3px"
            , Attr.style "background" entry.backgroundColor
            , Attr.attribute "aria-hidden" "true"
            ]
            []
        , Html.div [ Attr.style "flex" "1", Attr.style "min-width" "0" ]
            [ Checkbox.view
                [ Checkbox.checked entry.selected
                , Checkbox.onCheck (ToggleCalendar entry)
                , Checkbox.label entry.summary
                , Checkbox.id ("show-" ++ domId entry.id)
                ]
            ]
        , Button.iconOnly
            [ Button.ghost
            , Button.small
            , Button.onClick (CalendarSettingsMsg (CalendarSettings.OpenSettings entry))
            , Button.id ("calendar-settings-" ++ domId entry.id)
            ]
            Icon.settings
            ("Settings and sharing for " ++ entry.summary)
        ]



-- CALENDAR PAGE


periodTitle : Model -> String
periodTitle model =
    let
        ( from, to ) =
            visibleRange model

        last =
            Date.addDays -1 to

        monthYear d =
            Occurrence.monthName (Date.month d) ++ " " ++ String.fromInt (Date.year d)
    in
    case model.mode of
        DayMode ->
            Format.dateLong Locale.en model.focus

        MonthMode ->
            monthYear model.focus

        _ ->
            if Date.month from == Date.month last then
                String.fromInt (Date.day from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

            else if Date.year from == Date.year last then
                String.fromInt (Date.day from) ++ " " ++ Occurrence.monthName (Date.month from) ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last

            else
                String.fromInt (Date.day from) ++ " " ++ monthYear from ++ " – " ++ String.fromInt (Date.day last) ++ " " ++ monthYear last


viewCalendarPage : Model -> Html Msg
viewCalendarPage model =
    let
        ( from, to ) =
            visibleRange model

        occurrences =
            Occurrence.between (Remote.toMaybe model.calendars |> Maybe.withDefault []) model.events from to

        -- The events of every shown calendar. A calendar whose events failed is said in the
        -- alert above the grid (with Try again); the others are drawn.
        loaded =
            case Remote.toMaybe model.calendars of
                Just _ ->
                    Loaded (gridEvents model occurrences)

                Nothing ->
                    Loading

        previousLabel =
            case model.mode of
                DayMode ->
                    "Previous day"

                WorkWeekMode ->
                    "Previous week"

                WeekMode ->
                    "Previous week"

                MonthMode ->
                    "Previous month"

                AgendaMode ->
                    "Previous 30 days"

        nextLabel =
            String.replace "Previous" "Next" previousLabel
    in
    Layout.stack [ Layout.gap 3 ]
        [ PageHeader.view
            [ PageHeader.title (periodTitle model)
            , PageHeader.actions
                [ Button.view [ Button.onClick GoToday ] "Today"
                , Button.iconOnly [ Button.ghost, Button.onClick GoPrevious ] Icon.chevronLeft previousLabel
                , Button.iconOnly [ Button.ghost, Button.onClick GoNext ] Icon.chevronRight nextLabel
                , SegmentedControl.view
                    [ SegmentedControl.options
                        [ SegmentedControl.option "day" "Day"
                        , SegmentedControl.option "workweek" "Work week"
                        , SegmentedControl.option "week" "Week"
                        , SegmentedControl.option "month" "Month"
                        , SegmentedControl.option "agenda" "Agenda"
                        ]
                    , SegmentedControl.selected (modeKey model.mode)
                    , SegmentedControl.onChange SetMode
                    , SegmentedControl.label "View"
                    , SegmentedControl.labelHidden
                    ]
                , Button.view [ Button.primary, Button.icon Icon.plus, Button.onClick OpenNew, Button.id "create-event" ] "Create"
                ]
            ]
        , case model.eventsProblem of
            Just problem ->
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.title "Some events could not be loaded"
                    , Alert.actions [ Button.view [ Button.small, Button.onClick Reload ] "Try again" ]
                    ]
                    (Api.message problem)

            Nothing ->
                Html.text ""
        , case model.calendars of
            Failed problem ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title "Your calendars could not be loaded", Alert.actions [ Button.view [ Button.small, Button.onClick Reload ] "Try again" ] ] (Api.message problem)

            _ ->
                case model.mode of
                    AgendaMode ->
                        Agenda.view { today = model.today, onOpen = OpenOccurrence } from 30 occurrences

                    _ ->
                        let
                            ( fetchFrom, fetchTo ) =
                                fetchRange model
                        in
                        -- KLAR GAP: TimeGrid has no onDayOpen (a day header or a month day that opens
                        -- the day, or creates on it); the mini month beside the grid is the day chooser.
                        TimeGrid.view GridMsg
                            [ TimeGrid.ariaLabel ("Calendar, " ++ periodTitle model)
                            , TimeGrid.settings model.settings
                            , TimeGrid.remote Occurrence.ids { from = fetchFrom, to = Date.addDays -1 fetchTo } loaded
                            , TimeGrid.slotMinutes 30
                            , TimeGrid.maxHeight 640
                            , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
                            , TimeGrid.onOpen OpenGridEvent
                            , TimeGrid.onRetry Reload
                            ]
                            model.grid
        ]



-- EVENT DETAILS
-- EVENT EDITOR


viewEditor : Model -> Overlay Msg
viewEditor model =
    let
        editor =
            model.editor

        writable =
            Remote.toMaybe model.calendars
                |> Maybe.withDefault []
                |> List.filter Gcal.canEdit

        editing =
            editor.original /= Nothing
    in
    Modal.view EditorModalMsg
        [ Modal.large
        , Modal.busy editor.busy
        , Modal.footer
            [ Button.view [ Button.primary, Button.onClick SaveEvent, Button.loading editor.busy ] "Save" ]
        ]
        model.editorModal
        (if editing then
            "Edit event"

         else
            "New event"
        )
        [ Html.form [ Attr.novalidate True, onSubmit SaveEvent ]
            [ Layout.stack [ Layout.gap 3 ]
                [ TextInput.view
                    [ TextInput.label "Title"
                    , TextInput.id "event-title"
                    , TextInput.value editor.summary
                    , TextInput.onInput EditorSummary
                    , TextInput.placeholder "Add a title"
                    ]
                , Switch.view [ Switch.label "All day", Switch.checked editor.allDay, Switch.onCheck EditorAllDay, Switch.id "event-all-day" ]
                , if editor.allDay then
                    Layout.grid [ Layout.columns 2, Layout.gap 3 ]
                        [ DatePicker.view EditorStartDayMsg [ DatePicker.label "First day", DatePicker.settings model.settings ] editor.startDay
                        , DatePicker.view EditorEndDayMsg [ DatePicker.label "Last day", DatePicker.settings model.settings ] editor.endDay
                        ]

                  else
                    Layout.grid [ Layout.columns 2, Layout.gap 3 ]
                        [ DateTimePicker.view EditorStartMsg [ DateTimePicker.label "Starts", DateTimePicker.settings model.settings, DateTimePicker.step 15 ] editor.start
                        , DateTimePicker.view EditorEndMsg [ DateTimePicker.label "Ends", DateTimePicker.settings model.settings, DateTimePicker.step 15 ] editor.end
                        ]
                , RecurrencePicker.view EditorRepeatMsg [ RecurrencePicker.label "Repeat", RecurrencePicker.settings model.settings ] editor.repeat
                , Layout.grid [ Layout.columns 2, Layout.gap 3 ]
                    [ Select.view EditorCalendarMsg
                        [ Select.label "Calendar"
                        , Select.options
                            (List.map
                                (\c ->
                                    Select.option c.id c.summary
                                        |> (case Color.hex c.backgroundColor of
                                                Just color ->
                                                    Select.withColor color

                                                Nothing ->
                                                    identity
                                           )
                                )
                                writable
                            )
                        , Select.disabled editing
                        , Select.hint
                            (if editing then
                                "An event stays in its calendar."

                             else
                                ""
                            )
                        ]
                        editor.calendar
                    , Select.view EditorColorMsg
                        [ Select.label "Color"
                        , Select.options
                            (Select.option "" "Calendar color"
                                :: List.map
                                    (\c ->
                                        Select.option c.id c.name
                                            |> (case Color.hex c.hex of
                                                    Just color ->
                                                        Select.withColor color

                                                    Nothing ->
                                                        identity
                                               )
                                    )
                                    Gcal.eventColors
                            )
                        ]
                        editor.color
                    ]
                , TextInput.view [ TextInput.label "Location", TextInput.id "event-location", TextInput.value editor.location, TextInput.onInput EditorLocation, TextInput.prefixIcon Icon.mapPin ]
                , TagInput.view EditorGuestsMsg
                    [ TagInput.label "Guests"
                    , TagInput.placeholder "Email address, then Enter"
                    , TagInput.hint (guestHint model)
                    , TagInput.delimiters [ ',', ';', ' ' ]
                    , TagInput.validate
                        (\text ->
                            if String.contains "@" text && String.contains "." text then
                                Nothing

                            else
                                Just "Write an email address."
                        )
                    ]
                    editor.guests
                , TextArea.view [ TextArea.label "Description", TextArea.id "event-description", TextArea.value editor.description, TextArea.onInput EditorDescription, TextArea.rows 3 ]
                , case editor.problem of
                    Just problem ->
                        Alert.view [ Alert.tone Theme.Danger ] problem

                    Nothing ->
                        Html.text ""
                ]
            ]
        ]


guestHint : Model -> String
guestHint model =
    let
        others =
            case model.auth of
                SignedIn user ->
                    List.filter (\p -> p.email /= user.email) model.people

                _ ->
                    model.people
    in
    if List.isEmpty others then
        "Guests who have an account here see the invitation in their calendar."

    else
        "People here: " ++ String.join ", " (List.map .email (List.take 6 others)) ++ "."



-- CONFIRMATION


viewConfirm : Model -> Overlay Msg
viewConfirm model =
    let
        common =
            [ ConfirmDialog.onConfirm ConfirmPending, ConfirmDialog.onCancel CancelPending ]

        ( question, attributes ) =
            case model.pending of
                Just (DeleteEvent occ) ->
                    if Ui.isRecurring occ.event then
                        ( "Delete a repeating event"
                        , [ ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel "Delete"
                          , ConfirmDialog.body
                                [ Radio.view
                                    [ Radio.label "Which events?"
                                    , Radio.options [ Radio.option "one" ("Only " ++ Format.dateLong Locale.en occ.date), Radio.option "all" "All events in the series" ]
                                    , Radio.selected
                                        (Just
                                            (if model.deleteAll then
                                                "all"

                                             else
                                                "one"
                                            )
                                        )
                                    , Radio.onChange (\k -> SetDeleteAll (k == "all"))
                                    , Radio.id "delete-which"
                                    ]
                                ]
                          ]
                        )

                    else
                        ( "Delete the event?"
                        , [ ConfirmDialog.message ("“" ++ occ.event.summary ++ "” is deleted for everyone who sees this calendar.")
                          , ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel "Delete"
                          ]
                        )

                Just (DeleteCalendar entry) ->
                    ( "Delete the calendar?"
                    , [ ConfirmDialog.message ("“" ++ entry.summary ++ "” and all its events are deleted, also for the people it is shared with.")
                      , ConfirmDialog.tone Theme.Danger
                      , ConfirmDialog.confirmLabel "Delete calendar"
                      , ConfirmDialog.typeToConfirm entry.summary
                      ]
                    )

                Just (Unsubscribe entry) ->
                    ( "Remove from your list?"
                    , [ ConfirmDialog.message ("You stop seeing “" ++ entry.summary ++ "”. The owner can still share it with you again.")
                      , ConfirmDialog.confirmLabel "Remove"
                      ]
                    )

                Nothing ->
                    ( "Are you sure?", [] )
    in
    ConfirmDialog.view ConfirmMsg (common ++ attributes) model.confirm question



-- INVITATIONS


viewInvitations : Context -> Model -> Html Msg
viewInvitations ctx model =
    Invitations.view ctx
        { invites = model.invites
        , inbox = Connections.viewInbox model.connections |> Html.map (ConnectionsMsg model.workSession)
        , onAnswer = Respond
        , onRetry = Reload
        }



-- IMPORT


viewImport : Context -> Model -> Html Msg
viewImport ctx model =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title "Connections and import"
            , PageHeader.subtitle "From Google Calendar, from a calendar file, or from an invitation that came by email."
            ]
        , Layout.grid [ Layout.minColumn 420, Layout.gap 4 ]
            [ Connections.viewGoogle model.connections |> Html.map (ConnectionsMsg model.workSession)
            , Import.view ctx model.import_ |> Html.map ImportMsg
            ]
        ]
