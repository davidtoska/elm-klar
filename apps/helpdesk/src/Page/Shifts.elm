module Page.Shifts exposing (Msg, State, init, open, overlays, update, view)

{-| The shift plan (`/shifts?queue=&date=`, X3): the week of a queue as a table of people by
days, and the chosen day as a `TimeGrid` with a column for each person. Everyone sees it; with
`shift.write` a shift is made, moved and changed, in the grid or in the dialog.
-}

import Api
import Api.Shifts as Shifts exposing (Coverage, Shift, Week)
import Api.Tickets exposing (QueueInfo)
import Context exposing (Context, Out(..))
import Copy
import Copy.Shifts as Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DateTimePicker as DateTimePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.TimePicker as TimePicker
import Page.Shifts.Form exposing (form)
import Page.Shifts.Week as Week
import Route
import Time



-- STATE


{-| `queue` and `date` are what the address asks for; without them the server's answer says
which queue and day it chose. `asked` numbers the loads: an answer to an older one is dropped.
`moved` is the shift a gesture just made, drawn as pending until the week is read again.
-}
type alias State =
    { queue : Maybe Int
    , date : Maybe Date
    , queues : Remote (List QueueInfo)
    , week : Remote Week
    , coverage : Remote Coverage
    , select : Select.State Int
    , calendar : Calendar.State
    , grid : TimeGrid.State
    , table : Table.State Int
    , modal : Modal.State
    , confirm : ConfirmDialog.State
    , form : Form.State ()
    , editing : Maybe Shift
    , moved : Maybe Shifts.Input
    , asked : Int
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Msg
    = GotQueues (Result Remote.Problem (List QueueInfo))
    | GotWeek Int (Result Remote.Problem Week)
    | GotCoverage Int (Result Remote.Problem Coverage)
    | SelectMsg (Select.Msg Int)
    | CalendarMsg Calendar.Msg
    | GridMsg TimeGrid.Msg
    | TableMsg Table.Msg
    | ShowDay Date
    | Retry
    | OpenNew
    | OpenShift Int
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Shift)
    | Moved (KlarApi.Reply Shift)
    | AskDelete
    | ConfirmMsg ConfirmDialog.Msg
    | Delete
    | Deleted (KlarApi.Reply ())
    | Cancel


init : KlarApi.Keys -> Locale -> State
init keys l =
    { queue = Nothing
    , date = Nothing
    , queues = Remote.NotAsked
    , week = Remote.NotAsked
    , coverage = Remote.NotAsked
    , select = Select.init "shift-queue"
    , calendar = Calendar.init "shift-calendar"
    , grid = TimeGrid.init "shift-grid" |> TimeGrid.setSpan TimeGrid.day
    , table = Table.init "shift-week"
    , modal = Modal.init "shift-dialog"
    , confirm = ConfirmDialog.init "shift-delete-dialog"
    , form = Form.init (form l)
    , editing = Nothing
    , moved = Nothing
    , asked = 0
    , keys = keys
    , forms = keys
    }


{-| Enter the page, or follow a new query of its address.
-}
open : Context -> String -> State -> ( State, Cmd Msg )
open context query state =
    let
        pick name =
            String.split "&" query
                |> List.filterMap
                    (\part ->
                        if String.startsWith (name ++ "=") part then
                            Just (String.dropLeft (String.length name + 1) part)

                        else
                            Nothing
                    )
                |> List.head

        queue =
            pick "queue" |> Maybe.andThen String.toInt

        date =
            case pick "date" |> Maybe.andThen Date.fromIso of
                Just asked ->
                    Just asked

                Nothing ->
                    Settings.today context.settings

        sameQueue =
            queue /= Nothing && queue == state.queue

        next =
            { state
                | queue = queue
                , select = Select.setValue queue state.select
                , week =
                    if sameQueue then
                        state.week

                    else
                        Remote.NotAsked
                , moved = Nothing
            }
                |> showDate context.settings date
    in
    load context
        { next | queues = Remote.refresh next.queues }
        [ Api.get (Context.locale context) "/api/queues" Api.Tickets.queue GotQueues ]


showDate : Settings -> Maybe Date -> State -> State
showDate settings date state =
    case date of
        Just chosen ->
            { state
                | date = Just chosen
                , grid = TimeGrid.showDate chosen state.grid
                , calendar =
                    state.calendar
                        |> Calendar.setValue (Just chosen)
                        |> Calendar.showDate chosen
                        |> (Settings.today settings |> Maybe.map Calendar.setToday |> Maybe.withDefault identity)
            }

        Nothing ->
            { state | date = Nothing }


{-| Read the week and the day again; what is on the screen stays until the answers come.
-}
load : Context -> State -> List (Cmd Msg) -> ( State, Cmd Msg )
load context state others =
    let
        l =
            Context.locale context

        asked =
            state.asked + 1

        query =
            "?" ++ addressOf state.queue state.date
    in
    ( { state | asked = asked, week = Remote.refresh state.week, coverage = Remote.refresh state.coverage }
    , Cmd.batch (Shifts.week l query (GotWeek asked) :: Shifts.coverage l query (GotCoverage asked) :: others)
    )


addressOf : Maybe Int -> Maybe Date -> String
addressOf queue date =
    String.join "&"
        (List.filterMap identity
            [ Maybe.map (\id -> "queue=" ++ String.fromInt id) queue
            , Maybe.map (\d -> "date=" ++ Date.toIso d) date
            ]
        )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        settings =
            context.settings

        go queue date =
            Just (Address (Route.Shifts (addressOf queue date)))

        expired error =
            if KlarApi.sessionEnded error then
                Just SessionEnded

            else
                Nothing

        reload next out =
            let
                ( loading, cmd ) =
                    load context next []
            in
            ( loading, cmd, out )

        plus ( next, cmd, out ) other =
            ( next, Cmd.batch [ cmd, other ], out )
    in
    case msg of
        GotQueues result ->
            ( { state | queues = Remote.settle state.queues result }
            , Cmd.none
            , Result.map (\_ -> Nothing) result |> Result.mapError expired |> either
            )

        GotWeek asked result ->
            if asked /= state.asked then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok week ->
                        ( { state | week = Remote.Loaded week, queue = Just week.queueId, select = Select.setValue (Just week.queueId) state.select, moved = Nothing }, Cmd.none, Nothing )

                    Err error ->
                        ( { state | week = Remote.settle state.week (Err error), moved = Nothing }, Cmd.none, expired error )

        GotCoverage asked result ->
            if asked /= state.asked then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok coverage ->
                        ( { state | coverage = Remote.Loaded coverage }
                            |> (if state.date == Nothing then
                                    showDate settings (Just coverage.date)

                                else
                                    identity
                               )
                        , Cmd.none
                        , Nothing
                        )

                    Err error ->
                        ( { state | coverage = Remote.settle state.coverage (Err error) }, Cmd.none, expired error )

        SelectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner state.select
            in
            ( { state | select = select }
            , Cmd.map SelectMsg cmd
            , if Select.value select /= state.queue && Select.value select /= Nothing then
                go (Select.value select) state.date

              else
                Nothing
            )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner state.calendar
            in
            ( { state | calendar = calendar }
            , Cmd.map CalendarMsg cmd
            , case Calendar.value calendar of
                Just date ->
                    if Just date /= state.date then
                        go state.queue (Just date)

                    else
                        Nothing

                Nothing ->
                    Nothing
            )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Nothing )

        ShowDay date ->
            ( state, Cmd.none, go state.queue (Just date) )

        Retry ->
            reload state Nothing

        GridMsg inner ->
            let
                ( grid, gridCmd ) =
                    TimeGrid.update inner state.grid

                next =
                    { state | grid = grid }

                cmd =
                    Cmd.map GridMsg gridCmd
            in
            case ( TimeGrid.change Ids.int state.grid grid |> Maybe.andThen (inputOf state), state.moved ) of
                ( Just input, Nothing ) ->
                    let
                        ( saving, saveCmd ) =
                            Shifts.save l input Moved next
                    in
                    ( { saving | moved = Just input }, Cmd.batch [ cmd, saveCmd ], Nothing )

                _ ->
                    ( next
                    , cmd
                    , if TimeGrid.visibleRange grid /= TimeGrid.visibleRange state.grid then
                        go state.queue (Just (TimeGrid.visibleRange grid).from)

                      else
                        Nothing
                    )

        Moved reply ->
            case Api.settle reply state of
                ( settled, Ok shift ) ->
                    plus (reload settled (Just (Notify Theme.Success (Copy.saved l)))) (Cmd.map GridMsg (TimeGrid.focusEvent Ids.int shift.id settled.grid))

                ( settled, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( { settled | moved = Nothing }, Cmd.none, Just SessionEnded )

                    else
                        -- The shift goes back to where it was; the text says why.
                        reload { settled | moved = Nothing } (Just (Notify Theme.Danger (reason l error)))

        OpenNew ->
            openDialog "shift-new" Nothing (Form.init (form l) |> Form.markClean) state

        OpenShift id ->
            case Remote.toMaybe state.week |> Maybe.andThen (.shifts >> List.filter (\s -> s.id == id) >> List.head) of
                Just shift ->
                    if context.can "shift.write" then
                        let
                            f =
                                Form.fields (form l)

                            zone =
                                Settings.zone settings

                            clock time =
                                Just { hour = Time.toHour zone time, minute = Time.toMinute zone time }
                        in
                        openDialog ("shift-grid-event-" ++ String.fromInt id)
                            (Just shift)
                            (Form.init (form l)
                                |> Form.set f.agent (Just shift.agentId)
                                |> Form.set f.from (clock shift.start)
                                |> Form.set f.to (clock shift.end)
                                |> Form.markClean
                            )
                            state

                    else
                        ( state, Cmd.none, Nothing )

                Nothing ->
                    ( state, Cmd.none, Nothing )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form

                day =
                    Maybe.map (.start >> Date.fromPosix (Settings.zone settings)) state.editing
                        |> orElse state.date
            in
            case ( attempt.request, state.queue, day ) of
                ( Just request, Just queue, Just date ) ->
                    let
                        v =
                            request.values

                        minutes =
                            TimePicker.toMinutes

                        last =
                            if minutes v.to <= minutes v.from then
                                Date.addDays 1 date

                            else
                                date

                        input =
                            { id = Maybe.map .id state.editing
                            , queueId = queue
                            , agentId = v.agent
                            , start = DateTimePicker.toPosix (Settings.zone settings) { date = date, time = v.from }
                            , end = DateTimePicker.toPosix (Settings.zone settings) { date = last, time = v.to }
                            , version = Maybe.map .version state.editing |> Maybe.withDefault 0
                            }

                        ( next, cmd ) =
                            Shifts.save l input (Saved request.ticket) state
                    in
                    ( { next | form = attempt.state }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], Nothing )

                _ ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Saved ticket reply ->
            let
                ( settled, result ) =
                    Api.settle reply state

                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.saved l) |> Result.mapError KlarApi.submissionError) (form l) settled.form
            in
            case result of
                Ok _ ->
                    let
                        ( modal, closeCmd ) =
                            Modal.close settled.modal
                    in
                    plus (reload { settled | form = Form.markClean next, modal = modal } (Just (Notify Theme.Success (Copy.saved l))))
                        (Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ])

                Err error ->
                    ( { settled | form = next }, Cmd.map FormMsg cmd, expired error )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        AskDelete ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "shift-delete" state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Nothing )

        Delete ->
            case ( state.editing, ConfirmDialog.isBusy state.confirm ) of
                ( Just shift, False ) ->
                    let
                        ( next, cmd ) =
                            Shifts.remove l shift.id Deleted state
                    in
                    ( { next | confirm = ConfirmDialog.setBusy state.confirm }, cmd, Nothing )

                _ ->
                    ( state, Cmd.none, Nothing )

        Deleted reply ->
            case Api.settle reply state of
                ( settled, Ok () ) ->
                    let
                        ( confirm, confirmCmd ) =
                            ConfirmDialog.close settled.confirm

                        ( modal, modalCmd ) =
                            Modal.close settled.modal
                    in
                    plus (reload { settled | confirm = confirm, modal = modal, editing = Nothing } (Just (Notify Theme.Success (Copy.deleted l))))
                        (Cmd.batch [ Cmd.map ConfirmMsg confirmCmd, Cmd.map ModalMsg modalCmd, Cmd.map GridMsg (TimeGrid.focus settled.grid) ])

                ( settled, Err error ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed error settled.confirm }, Cmd.none, expired error )


openDialog : String -> Maybe Shift -> Form.State () -> State -> ( State, Cmd Msg, Maybe Out )
openDialog opener editing fresh state =
    let
        ( modal, cmd ) =
            Modal.open opener state.modal
    in
    ( Api.newKeys { state | modal = modal, form = fresh, editing = editing }, Cmd.map ModalMsg cmd, Nothing )


{-| What a refused change says: the server's text for the field, or for the whole request.
-}
reason : Locale -> Remote.Problem -> String
reason l error =
    Dict.get "agentId" (KlarApi.fields error)
        |> orElse (Dict.get "endsAt" (KlarApi.fields error))
        |> Maybe.withDefault (Api.message l error)


either : Result a a -> a
either result =
    case result of
        Ok value ->
            value

        Err value ->
            value


orElse : Maybe a -> Maybe a -> Maybe a
orElse second first =
    case first of
        Just _ ->
            first

        Nothing ->
            second


{-| A finished gesture in the grid as the request it means.
-}
inputOf : State -> TimeGrid.Change Int -> Maybe Shifts.Input
inputOf state change =
    let
        shift =
            TimeGrid.changeEvent change
                |> Maybe.andThen (\id -> Remote.toMaybe state.week |> Maybe.andThen (.shifts >> List.filter (\s -> s.id == id) >> List.head))
    in
    case ( TimeGrid.changeWhen change, state.queue, TimeGrid.changeResource Ids.int change |> orElse (Maybe.map .agentId shift) ) of
        ( TimeGrid.Timed { start, end }, Just queue, Just agent ) ->
            Just { id = Maybe.map .id shift, queueId = queue, agentId = agent, start = start, end = end, version = Maybe.map .version shift |> Maybe.withDefault 0 }

        _ ->
            Nothing



-- VIEW


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        canWrite =
            context.can "shift.write"
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Route.title l (Route.Shifts ""))
            , PageHeader.actions
                [ if canWrite then
                    Button.view [ Button.primary, Button.id "shift-new", Button.icon Icon.plus, Button.onClick OpenNew, Button.disabled (Remote.toMaybe state.week == Nothing), Button.settings settings ] (Copy.new l)

                  else
                    Html.text ""
                ]
            ]
        , Text.secondary (Copy.intro l canWrite)
        , Layout.row []
            [ Layout.stack [ Layout.width 320 ] [ Select.view SelectMsg [ Select.label (Copy.queue l), Select.remote (Remote.map (List.map (\q -> Select.option q.id q.name)) state.queues), Select.onRetry Retry, Select.settings settings ] state.select ] ]
        , Week.view { tableMsg = TableMsg, showDay = ShowDay, retry = Retry } settings state
        , Layout.grid [ Layout.gap 4, Layout.columns 3, Layout.minColumn 290 ]
            [ Calendar.view CalendarMsg [ Calendar.settings settings, Calendar.weekNumbers, Calendar.ariaLabel (Copy.day l) ] state.calendar
            , Layout.stack [ Layout.gap 3, Layout.columnSpan 2 ] (dayPart settings canWrite state)
            ]
        ]


dayPart : Settings -> Bool -> State -> List (Html Msg)
dayPart settings canWrite state =
    let
        l =
            Settings.locale settings

        date =
            state.date |> Maybe.withDefault (TimeGrid.visibleRange state.grid).from

        step offset label icon =
            Button.iconOnly [ Button.secondary, Button.onClick (ShowDay (Date.addDays offset date)), Button.settings settings ] icon label
    in
    [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
        [ step -1 (Copy.previousDay l) Icon.chevronLeft
        , step 1 (Copy.nextDay l) Icon.chevronRight
        , case Settings.today settings of
            Just today ->
                Button.view [ Button.secondary, Button.id "shift-today", Button.onClick (ShowDay today), Button.disabled (today == date), Button.settings settings ] (Copy.today l)

            Nothing ->
                Html.text ""
        , Text.headingAt 2 (Week.dayName l date)
        ]
    , coverageView settings state
    , TimeGrid.view GridMsg
        ([ TimeGrid.settings settings
         , TimeGrid.ariaLabel (Copy.grid l (Week.dayName l date))
         , TimeGrid.hours { from = 6, to = 22 }
         , TimeGrid.slotMinutes 30
         , TimeGrid.maxHeight 620
         , TimeGrid.readOnly (not canWrite)
         , TimeGrid.onRetry Retry
         ]
            ++ (if canWrite then
                    [ TimeGrid.onOpen OpenShift ]

                else
                    []
               )
            ++ gridEvents l date state
        )
        state.grid
    ]


{-| The events and the columns: the people who work this day or this week, else everybody in
the queue. A column for each of sixteen members, most of them empty, would hide the plan.
-}
gridEvents : Locale -> Date -> State -> List (TimeGrid.Attribute Int Msg)
gridEvents l date state =
    let
        event s attributes =
            TimeGrid.event (Maybe.withDefault 0 s.id)
                { title = Copy.shift l, when = TimeGrid.Timed { start = s.start, end = s.end } }
                (TimeGrid.resource Ids.int s.agentId :: attributes)

        drawn shifts =
            List.filter (\s -> Just (Just s.id) /= Maybe.map .id state.moved) shifts
                |> List.map (\s -> event { id = Just s.id, agentId = s.agentId, start = s.start, end = s.end } [])
                |> (++) (state.moved |> Maybe.map (\m -> [ event { id = m.id, agentId = m.agentId, start = m.start, end = m.end } [ TimeGrid.pending ] ]) |> Maybe.withDefault [])

        working week =
            case List.filter (\p -> List.any (\s -> s.agentId == p.id) week.shifts) week.agents of
                [] ->
                    week.agents

                some ->
                    some
    in
    case Remote.toMaybe state.week of
        Just week ->
            [ TimeGrid.remote Ids.int { from = week.from, to = week.to } (Remote.map (.shifts >> drawn) state.week)
            , TimeGrid.resources Ids.int (List.map (\p -> { id = p.id, label = p.name }) (working week))
            ]

        Nothing ->
            [ TimeGrid.remote Ids.int { from = date, to = date } (Remote.map (always []) state.week) ]


coverageView : Settings -> State -> Html Msg
coverageView settings state =
    let
        l =
            Settings.locale settings
    in
    case Remote.toMaybe state.coverage of
        Just day ->
            if not day.open then
                Text.secondary (Copy.closed l)

            else if List.isEmpty day.gaps then
                Text.secondary (Copy.covered l day.agents)

            else
                Alert.view [ Alert.tone Theme.Warning, Alert.id "shift-gaps", Alert.settings settings ]
                    ((if day.agents == 0 then
                        Copy.nobody l ++ " "

                      else
                        ""
                     )
                        ++ Copy.gaps l (List.map (Week.times settings) day.gaps)
                    )

        Nothing ->
            Html.text ""


overlays : Context -> State -> List (Overlay Msg)
overlays context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        title =
            if state.editing == Nothing then
                Copy.new l

            else
                Copy.edit l

        date =
            Maybe.map (.start >> Date.fromPosix (Settings.zone settings)) state.editing |> orElse state.date

        people =
            Remote.map (.agents >> List.map (\p -> Select.option p.id p.name)) state.week
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.settings settings, Modal.subtitle (Maybe.map (Week.dayName l) date |> Maybe.withDefault ""), Modal.busy busy ]
        state.modal
        title
        [ FormLayout.view [ FormLayout.id "shift-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel title ]
            [ Form.summary bound
            , Form.select bound f.agent people [ Select.settings settings ]
            , Layout.grid [ Layout.minColumn 160 ]
                [ Form.timePicker bound f.from [ TimePicker.step 15, TimePicker.settings settings ]
                , Form.timePicker bound f.to [ TimePicker.step 15, TimePicker.settings settings ]
                ]
            , FormLayout.actions
                [ if state.editing == Nothing then
                    Html.text ""

                  else
                    Button.view [ Button.danger, Button.ghost, Button.id "shift-delete", Button.onClick AskDelete, Button.disabled busy, Button.settings settings ] (Copy.remove l)
                , Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "shift-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "shift-save", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre" "Save")
                ]
            ]
        ]
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (state.editing |> Maybe.map (\s -> Week.dayName l (Date.fromPosix (Settings.zone settings) s.start) ++ ", " ++ Week.times settings s) |> Maybe.withDefault "")
        , ConfirmDialog.confirmLabel (Copy.remove l)
        , ConfirmDialog.onConfirm Delete
        , ConfirmDialog.settings settings
        ]
        state.confirm
        (Copy.deleteTitle l (state.editing |> Maybe.map .agent |> Maybe.withDefault ""))
    ]
