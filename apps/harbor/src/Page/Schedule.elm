module Page.Schedule exposing (Model, Msg, Out(..), enter, init, isDirty, leave, overlays, queryChanged, update, view)

{-| Screen 43, the schedule (H29): the work that waits for a time and a small calendar at the left,
the teams and vans by the hour at the right. A gesture in the grid is drawn as a pending draft while
the server decides; a refusal takes the draft away, so the booking is back where it was, and says
why. The dialog is the same command without a gesture. The day, the span and the chosen teams are in
the address.
-}

import Api
import Api.Records exposing (Outcome)
import Api.Schedule as Schedule
import Context exposing (Context)
import Copy.Schedule as T
import Dict
import Html exposing (Html)
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Page.ScheduleForm as ScheduleForm exposing (Target(..))
import Page.ScheduleModel as Model exposing (Draft, Msg(..), Sent, Span(..), action, findBooking, follow, hoursOf, jobs, manages, showDay, showSpan, slot, toQuery)
import Page.ScheduleView
import Route
import Time
import Wish exposing (Wish)


type alias Model =
    Model.Model


type alias Msg =
    Model.Msg


type Out
    = Stay
    | Replace String
    | Open String
    | SignedOut Remote.Problem


init : Model
init =
    Model.init


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays =
    Page.ScheduleView.overlays


view : Context -> Model -> Html Msg
view =
    Page.ScheduleView.view


leave : Model -> Model
leave model =
    { model | modal = init.modal, form = Nothing, busy = False }


{-| The dialog is open and something in it is changed.
-}
isDirty : Model -> Bool
isDirty model =
    model.form |> Maybe.map ScheduleForm.isDirty |> Maybe.withDefault False


{-| A visit and the timer: the address is followed, and everything is asked for again.
-}
enter : Context -> (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter ctx scope query model =
    let
        next =
            if query == toQuery model then
                model

            else
                follow ctx query model
    in
    ( { next | backlog = Remote.refresh next.backlog, dots = Remote.refresh next.dots, plan = Remote.refresh next.plan }
    , Cmd.batch [ getPlan scope next, getDots scope next, getBacklog scope ]
    , Replace (toQuery next)
    )


{-| The address changed while the page shows (a link, or Back). It asks only for another period.
-}
queryChanged : Context -> (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
queryChanged ctx scope query model =
    if query == toQuery model then
        ( model, Cmd.none, Stay )

    else
        reload scope model (follow ctx query model)


{-| Asks for the days `next` shows that `old` did not, and writes the address.
-}
reload : (String -> String) -> Model -> Model -> ( Model, Cmd Msg, Out )
reload scope old next =
    let
        moved =
            TimeGrid.visibleRange old.grid /= TimeGrid.visibleRange next.grid

        turned =
            Calendar.visibleRange old.calendar /= Calendar.visibleRange next.calendar
    in
    ( { next
        | plan =
            if moved then
                -- What is there stays while the new days are asked for, so the teams keep their columns.
                Remote.refresh next.plan

            else
                next.plan
        , dots =
            if turned then
                Remote.refresh next.dots

            else
                next.dots
      }
    , Cmd.batch
        [ if moved then
            getPlan scope next

          else
            Cmd.none
        , if turned then
            getDots scope next

          else
            Cmd.none
        ]
    , Replace (toQuery next)
    )


getPlan : (String -> String) -> Model -> Cmd Msg
getPlan scope model =
    let
        path =
            Schedule.planPath (TimeGrid.visibleRange model.grid)
    in
    Api.get (scope path) Schedule.planDecoder (PlanCame path)


getDots : (String -> String) -> Model -> Cmd Msg
getDots scope model =
    let
        path =
            Schedule.planPath (Calendar.visibleRange model.calendar)
    in
    Api.get (scope path) Schedule.planDecoder (DotsCame path)


getBacklog : (String -> String) -> Cmd Msg
getBacklog scope =
    Api.get (scope "schedule/backlog") Schedule.backlogDecoder BacklogCame



-- UPDATE


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                range =
                    TimeGrid.visibleRange grid

                next =
                    { model | grid = grid }

                turned =
                    if range == TimeGrid.visibleRange model.grid then
                        next

                    else
                        { next | day = Just range.from, calendar = model.calendar |> Calendar.setValue (Just range.from) |> Calendar.showDate range.from }

                ( after, loadCmd, out ) =
                    if turned.day == model.day then
                        ( turned, Cmd.none, Stay )

                    else
                        reload scope model turned

                ( done, saveCmd ) =
                    case TimeGrid.change Ids.string model.grid grid of
                        Just change ->
                            gesture ctx scope change after

                        Nothing ->
                            ( after, Cmd.none )
            in
            ( done, Cmd.batch [ Cmd.map GridMsg cmd, loadCmd, saveCmd ], out )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                next =
                    { model | calendar = calendar }

                ( after, loadCmd, out ) =
                    if Calendar.value calendar /= Nothing && Calendar.value calendar /= model.day then
                        reload scope model (showDay (Calendar.value calendar) next)

                    else
                        reload scope model next
            in
            ( after, Cmd.batch [ Cmd.map CalendarMsg cmd, loadCmd ], out )

        PlanCame path result ->
            if path /= Schedule.planPath (TimeGrid.visibleRange model.grid) then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok plan ->
                        -- A plan the timer asked for leaves the draft of a move that is not decided yet.
                        ( if model.focusNext == Nothing then
                            { model | plan = Remote.Loaded plan }

                          else
                            { model | plan = Remote.Loaded plan, saving = Nothing, focusNext = Nothing }
                        , case ( model.focusNext, model.focusNext |> Maybe.andThen (\work -> List.filter (\b -> b.workItem == work && not b.done) plan.bookings |> List.head) ) of
                            ( Just _, Just booking ) ->
                                TimeGrid.focusEvent Ids.string booking.id model.grid |> Cmd.map GridMsg

                            ( Just _, Nothing ) ->
                                TimeGrid.focus model.grid |> Cmd.map GridMsg

                            ( Nothing, _ ) ->
                                Cmd.none
                        , Stay
                        )

                    Err failure ->
                        signedOutOr failure ( { model | plan = Remote.settle model.plan (Err failure), saving = Nothing, focusNext = Nothing }, Cmd.none, Stay )

        DotsCame path result ->
            ( if path == Schedule.planPath (Calendar.visibleRange model.calendar) then
                { model | dots = Remote.settle model.dots (result |> Result.map .bookings) }

              else
                model
            , Cmd.none
            , Stay
            )

        BacklogCame result ->
            case result of
                Err failure ->
                    signedOutOr failure ( { model | backlog = Remote.settle model.backlog (Err failure) }, Cmd.none, Stay )

                Ok waiting ->
                    ( { model
                        | backlog = Remote.Loaded waiting
                        , chosen = model.chosen |> Maybe.andThen (\id -> List.filter (\j -> j.id == id) waiting |> List.head |> Maybe.map .id)
                      }
                    , Cmd.none
                    , Stay
                    )

        Step direction ->
            let
                grid =
                    if direction < 0 then
                        TimeGrid.showPrevious model.grid

                    else
                        TimeGrid.showNext model.grid

                day =
                    if model.span == Month then
                        model.day |> Maybe.map (Date.startOfMonth >> Date.addMonths direction)

                    else
                        Just (TimeGrid.visibleRange grid).from
            in
            reload scope model (showDay day model)

        GoToday ->
            reload scope model (showDay (Settings.today ctx.settings) model)

        OpenDay date ->
            reload scope model (model |> showDay (Just date) |> showSpan Day)

        SetSpan span ->
            reload scope model (showSpan span model |> showDay model.day)

        ShownMsg inner ->
            MultiSelect.update inner model.shown
                |> (\( shown, cmd ) ->
                        let
                            next =
                                { model | shown = shown }
                        in
                        ( next, Cmd.map ShownMsg cmd, Replace (toQuery next) )
                   )

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( split, cmd ) -> ( { model | split = split }, Cmd.map SplitMsg cmd, Stay ))

        Choose id ->
            ( { model
                | chosen =
                    if model.chosen == Just id then
                        Nothing

                    else
                        Just id
              }
            , Cmd.none
            , Stay
            )

        Ask job ->
            { model | chosen = Just job.id }
                |> openDialog ("schedule-" ++ job.id)
                    (ScheduleForm.init (Settings.zone ctx.settings) New { job = Just job.id, resource = Nothing, start = Nothing, hours = toFloat job.hours })

        OpenBooking id ->
            case findBooking id model of
                Just booking ->
                    if booking.done || not (manages ctx) then
                        ( model, Cmd.none, Open (Route.href (Route.forRecord ctx.user.actor.org "work-items" booking.workItem)) )

                    else
                        openDialog ("schedule-grid-event-" ++ id)
                            (ScheduleForm.init (Settings.zone ctx.settings)
                                (Move booking)
                                { job = Nothing, resource = Just booking.resource, start = Just booking.start, hours = hoursOf booking }
                            )
                            model

                Nothing ->
                    ( model, Cmd.none, Stay )

        FormMsg inner ->
            case model.form of
                Just form ->
                    ScheduleForm.update (jobs model) inner form |> (\( next, cmd ) -> ( { model | form = Just next }, Cmd.map FormMsg cmd, Stay ))

                Nothing ->
                    ( model, Cmd.none, Stay )

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        CloseDialog ->
            if model.busy then
                ( model, Cmd.none, Stay )

            else
                closeDialog model |> (\( next, cmd ) -> ( next, cmd, Stay ))

        Save ->
            submit ctx scope ScheduleForm.check (\form -> action form) model

        CancelBooking ->
            submit ctx scope ScheduleForm.cancel (always "unbook") model

        Decided sent result ->
            decided ctx scope sent result { model | wish = Wish.settle result model.wish }

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))

        Retry ->
            ( { model | plan = Remote.refresh model.plan }, Cmd.batch [ getPlan scope model, Cmd.map GridMsg (TimeGrid.focus model.grid) ], Stay )

        RetryAside ->
            ( { model | dots = Remote.refresh model.dots, backlog = Remote.refresh model.backlog }, Cmd.batch [ getDots scope model, getBacklog scope ], Stay )


signedOutOr : Remote.Problem -> ( Model, Cmd Msg, Out ) -> ( Model, Cmd Msg, Out )
signedOutOr failure ( model, cmd, out ) =
    if Api.endsSession failure then
        ( model, cmd, SignedOut failure )

    else
        ( model, cmd, out )


{-| What is asked for in a dialog that is opened again is another wish, on the plan as it is now.
-}
openDialog : String -> ScheduleForm.Model -> Model -> ( Model, Cmd Msg, Out )
openDialog from form model =
    Modal.open from model.modal |> (\( modal, cmd ) -> ( { model | modal = modal, form = Just form, wish = Wish.next model.wish }, Cmd.map ModalMsg cmd, Stay ))


closeDialog : Model -> ( Model, Cmd Msg )
closeDialog model =
    Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal, form = Nothing, busy = False }, Cmd.map ModalMsg cmd ))


{-| A finished gesture. A move is sent as it is. A new event is the chosen job's booking, as long as
its estimate when only one slot was marked; with no job chosen the dialog asks which.
-}
gesture : Context -> (String -> String) -> TimeGrid.Change String -> Model -> ( Model, Cmd Msg )
gesture ctx scope change model =
    let
        resource fallback =
            TimeGrid.changeResource Ids.string change |> Maybe.withDefault fallback
    in
    case ( model.saving, TimeGrid.changeWhen change, TimeGrid.changeEvent change ) of
        ( Nothing, TimeGrid.Timed when, Just id ) ->
            case findBooking id model of
                Just booking ->
                    place ctx
                        scope
                        "rebook"
                        booking.revision
                        { booking = Just booking, workItem = booking.workItem, title = booking.title, resource = resource booking.resource, when = TimeGrid.Timed when }
                        model

                Nothing ->
                    ( model, Cmd.none )

        ( Nothing, TimeGrid.Timed when, Nothing ) ->
            let
                length =
                    Time.posixToMillis when.end - Time.posixToMillis when.start

                chosen =
                    List.filter (\j -> Just j.id == model.chosen) (jobs model) |> List.head
            in
            case chosen of
                Just job ->
                    place ctx
                        scope
                        "book"
                        job.revision
                        { booking = Nothing
                        , workItem = job.id
                        , title = job.title
                        , resource = resource ""
                        , when =
                            TimeGrid.Timed
                                { when
                                    | end =
                                        if length <= slot * 60000 then
                                            Time.millisToPosix (Time.posixToMillis when.start + job.hours * 3600000)

                                        else
                                            when.end
                                }
                        }
                        model

                Nothing ->
                    openDialog "schedule-grid"
                        (ScheduleForm.init (Settings.zone ctx.settings)
                            New
                            { job = Nothing, resource = TimeGrid.changeResource Ids.string change, start = Just when.start, hours = toFloat length / 3600000 }
                        )
                        model
                        |> (\( next, cmd, _ ) -> ( next, cmd ))

        _ ->
            ( model, Cmd.none )


place : Context -> (String -> String) -> String -> Int -> Draft -> Model -> ( Model, Cmd Msg )
place ctx scope name revision draft model =
    case draft.when of
        TimeGrid.Timed when ->
            ( { model | saving = Just draft }
            , Schedule.send scope
                { key = key ctx model
                , action = name
                , workItem = draft.workItem
                , revision = revision
                , fields = [ ( "resource", draft.resource ), ( "start", Date.posixToIso when.start ), ( "end", Date.posixToIso when.end ), ( "zone", "Europe/Oslo" ) ]
                }
                (Decided { action = name, title = draft.title, dialog = False })
            )

        TimeGrid.AllDay _ ->
            ( model, Cmd.none )


key : Context -> Model -> String
key ctx model =
    ctx.keySeed ++ "-schedule-" ++ Wish.number model.wish


submit : Context -> (String -> String) -> (Context -> ScheduleForm.Model -> Result ScheduleForm.Model (List ( String, String ))) -> (ScheduleForm.Model -> String) -> Model -> ( Model, Cmd Msg, Out )
submit ctx scope check name model =
    case ( model.busy, model.form ) of
        ( False, Just form ) ->
            case check ctx form of
                Err wrong ->
                    ( { model | form = Just wrong }, Cmd.map FormMsg (ScheduleForm.focusWrong wrong), Stay )

                Ok fields ->
                    let
                        -- The revision of the plan as it is now: after a 409 it has been asked for again.
                        ( title, revision ) =
                            case form.target of
                                Move booking ->
                                    ( booking.title
                                    , Remote.toMaybe model.plan
                                        |> Maybe.andThen (.bookings >> List.filter (\b -> b.workItem == booking.workItem) >> List.head)
                                        |> Maybe.map .revision
                                        |> Maybe.withDefault booking.revision
                                    )

                                New ->
                                    List.filter (\j -> Just j.id == ScheduleForm.jobId form) (jobs model)
                                        |> List.head
                                        |> Maybe.map (\j -> ( j.title, j.revision ))
                                        |> Maybe.withDefault ( "", 0 )

                        job =
                            ScheduleForm.jobId form |> Maybe.withDefault ""

                        ( wish, press ) =
                            Wish.begin job revision model.wish
                    in
                    ( { model | busy = True, wish = wish, form = Just { form | errors = Dict.empty } }
                    , Schedule.send scope
                        { key = key ctx model, action = name form, workItem = job, revision = press.revision, fields = fields }
                        (Decided { action = name form, title = title, dialog = True })
                    , Stay
                    )

        _ ->
            ( model, Cmd.none, Stay )


{-| The server's answer. After a yes the draft stays until the plan has come again; after a no it is
gone at once, and the reason is said (in the dialog, or in a toast after a gesture).
-}
decided : Context -> (String -> String) -> Sent -> Result Remote.Problem Outcome -> Model -> ( Model, Cmd Msg, Out )
decided ctx scope sent result model =
    let
        locale =
            ctx.locale

        refetch next =
            Cmd.batch [ getPlan scope next, getDots scope next, getBacklog scope ]
    in
    case result of
        Ok outcome ->
            let
                message =
                    case sent.action of
                        "book" ->
                            T.booked locale sent.title

                        "unbook" ->
                            T.cancelled locale sent.title

                        _ ->
                            T.moved locale sent.title

                ( closed, closeCmd ) =
                    if sent.dialog then
                        closeDialog model

                    else
                        ( model, Cmd.none )

                ( toast, toastCmd ) =
                    Toast.push [ Toast.message message, Toast.tone Theme.Success, Toast.settings ctx.settings ] closed.toast

                next =
                    { closed | toast = toast, chosen = Nothing, focusNext = Just outcome.record }
            in
            ( next, Cmd.batch [ closeCmd, Cmd.map ToastMsg toastCmd, refetch next ], Stay )

        Err failure ->
            let
                stale =
                    Remote.kind failure == Remote.conflict

                said =
                    if stale then
                        Api.problem Remote.conflict { code = "conflict", message = T.changedElsewhere locale, fields = Dict.empty }

                    else
                        failure
            in
            if sent.dialog then
                let
                    failed =
                        Maybe.map (ScheduleForm.failed ctx.locale said) model.form
                in
                signedOutOr failure
                    ( { model | busy = False, form = failed }
                    , if stale then
                        refetch model

                      else
                        failed |> Maybe.map (ScheduleForm.focusWrong >> Cmd.map FormMsg) |> Maybe.withDefault Cmd.none
                    , Stay
                    )

            else
                let
                    ( toast, toastCmd ) =
                        Toast.push [ Toast.title (T.refused locale), Toast.message (Api.message locale said), Toast.tone Theme.Danger, Toast.key "refused", Toast.settings ctx.settings ] model.toast
                in
                signedOutOr failure
                    ( { model | saving = Nothing, toast = toast }
                    , Cmd.batch
                        [ Cmd.map ToastMsg toastCmd
                        , if stale then
                            refetch model

                          else
                            Cmd.none
                        ]
                    , Stay
                    )
