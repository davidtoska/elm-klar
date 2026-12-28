module Page.TermCalendar exposing (Model, Msg, init, overlays, update, view)

{-| Screen 38, the term calendar (S32): a month of holidays, exams and events with three months beside
it. A person with `calendar.write` adds, changes and removes events in a dialog; when that cancels
lessons or gives them back, the server is asked for the count first and the person confirms it.
-}

import Api
import Api.SchoolCalendar as Data exposing (Event, Touched)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.ConfirmDialog as ConfirmDialog
import Klar.ConflictResolver as Conflict
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.TermCalendarMerge as Merge
import Page.TermCalendarSpec as Spec
import Page.TermCalendarView as View
import Route
import RouteTitle
import Time
import Ui exposing (Effect(..))
import Url.Builder


type alias Range =
    { from : Date, to : Date }


type alias Model =
    { grid : TimeGrid.State
    , calendar : Calendar.State
    , range : Range
    , events : Remote (List Event)
    , modal : Modal.State
    , editing : Maybe Event
    , form : Form.State ()
    , asking : Maybe Question
    , checking : Bool
    , confirm : ConfirmDialog.State
    , latest : Remote Event
    , conflict : Conflict.State
    , keys : KlarApi.Keys

    -- new at every opening of the dialog: the same event twice is two events, not a retry
    , formKeys : KlarApi.Keys
    }


{-| What the confirmation is about, with the server's counts once they are known.
-}
type alias Question =
    { removes : Bool, touched : Remote Touched }


type Msg
    = GotEvents Range (Result Remote.Problem (List Event))
    | Reload
    | GridMsg TimeGrid.Msg
    | CalendarMsg Calendar.Msg
    | Step Int
    | Today
    | OpenNew
    | OpenEvent Int
    | ModalMsg Modal.Msg
    | Close
    | FormMsg Form.Msg
    | Save
    | AskRemove
    | GotTouched (Result Remote.Problem Touched)
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | Cancelled
    | Saved Submission.Ticket (KlarApi.Reply ())
    | Removed (KlarApi.Reply ())
    | GotLatest (Result Remote.Problem (List Event))
    | ConflictMsg Conflict.Msg
    | Merged (List ( String, Maybe String ))


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    let
        today =
            Settings.today context.settings |> Maybe.withDefault (Date.fromEpochDay 20800)

        model =
            { grid = monthGrid today
            , calendar = Calendar.init "term-months" |> Calendar.setMonths 3 |> Calendar.setToday today |> Calendar.showDate today
            , range = { from = today, to = today }
            , events = Remote.Loading
            , modal = Modal.init "event-dialog"
            , editing = Nothing
            , form = Form.init Spec.form
            , asking = Nothing
            , checking = False
            , confirm = ConfirmDialog.init "event-confirm"
            , latest = Remote.NotAsked
            , conflict = Conflict.init "event-conflict"
            , keys = KlarApi.keys nonce
            , formKeys = KlarApi.keys (nonce ++ "-form")
            }
    in
    fetchIfMoved context model Cmd.none


{-| The month of a date, with no move begun and nothing said in the live region.
-}
monthGrid : Date -> TimeGrid.State
monthGrid day =
    TimeGrid.init "term-calendar" |> TimeGrid.setSpan (TimeGrid.month Time.Mon) |> TimeGrid.showDate day


{-| Read the events again when the month or the three months beside it show other days.
-}
fetchIfMoved : Context -> Model -> Cmd Msg -> ( Model, Cmd Msg )
fetchIfMoved context model cmd =
    let
        range =
            shownRange model
    in
    if range == model.range then
        ( model, cmd )

    else
        ( { model | range = range, events = Remote.refresh model.events }, Cmd.batch [ cmd, load context range ] )


shownRange : Model -> Range
shownRange model =
    let
        a =
            TimeGrid.visibleRange model.grid

        b =
            Calendar.visibleRange model.calendar

        pick better x y =
            if better (Date.diffDays x y) 0 then
                y

            else
                x
    in
    { from = pick (<) a.from b.from, to = pick (>) a.to b.to }


load : Context -> Range -> Cmd Msg
load context range =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "calendar" ] [ Url.Builder.string "from" (Date.toIso range.from), Url.Builder.string "to" (Date.toIso range.to) ])
        Data.decoder
        (GotEvents range)


saving : Model -> Bool
saving model =
    model.checking || Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        quiet ( next, cmd ) =
            ( next, cmd, NoEffect )
    in
    case msg of
        GotEvents range result ->
            if range /= model.range then
                quiet ( model, Cmd.none )

            else
                let
                    ( events, effect ) =
                        Ui.settle model.events result
                in
                ( { model | events = events }, Cmd.none, effect )

        Reload ->
            quiet (reload context model)

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                moved =
                    { model | grid = grid }

                -- the keyboard went past the month: the three months follow
                followed =
                    if TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                        { moved | calendar = Calendar.showDate (middle grid) model.calendar }

                    else
                        moved
            in
            case TimeGrid.change Ids.int model.grid grid |> Maybe.andThen (dropped model) of
                Just ( event, period ) ->
                    -- an event moved by the keyboard opens with its new days: saving is the person's choice
                    let
                        ( opened, openCmd ) =
                            openWith (Just event) (Spec.fill event |> Form.set Spec.fields.period (Just period)) followed
                    in
                    quiet ( opened, Cmd.batch [ Cmd.map GridMsg cmd, openCmd ] )

                Nothing ->
                    quiet (fetchIfMoved context followed (Cmd.map GridMsg cmd))

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                shown =
                    Calendar.visibleMonth calendar

                target =
                    if Calendar.value calendar /= Calendar.value model.calendar then
                        Calendar.value calendar

                    else if shown /= Calendar.visibleMonth model.calendar then
                        Date.fromParts shown.year shown.month 1

                    else
                        Nothing

                next =
                    { model | calendar = calendar, grid = target |> Maybe.map (\day -> TimeGrid.showDate day model.grid) |> Maybe.withDefault model.grid }
            in
            quiet (fetchIfMoved context next (Cmd.map CalendarMsg cmd))

        Step n ->
            quiet
                (show context
                    (if n < 0 then
                        TimeGrid.showPrevious model.grid

                     else
                        TimeGrid.showNext model.grid
                    )
                    model
                )

        Today ->
            quiet (show context (Settings.today context.settings |> Maybe.map (\day -> TimeGrid.showDate day model.grid) |> Maybe.withDefault model.grid) model)

        OpenNew ->
            quiet (openWith Nothing (Form.init Spec.form |> Form.set Spec.fields.kind (Just "event") |> Form.set Spec.fields.audience (Just "all") |> Form.markClean) model)

        OpenEvent id ->
            case eventOf id model of
                Just event ->
                    quiet (openWith (Just event) (Spec.fill event) model)

                Nothing ->
                    quiet ( model, Cmd.none )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            quiet ( { model | modal = modal }, Cmd.map ModalMsg cmd )

        Close ->
            if saving model then
                quiet ( model, Cmd.none )

            else
                quiet (close model)

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form
            in
            quiet ( { model | form = form }, Cmd.map FormMsg cmd )

        Save ->
            case ( saving model, Form.toValues locale Spec.form model.form ) of
                ( True, _ ) ->
                    quiet ( model, Cmd.none )

                ( False, Ok values ) ->
                    if values.noSchool || (model.editing |> Maybe.map .noSchool |> Maybe.withDefault False) then
                        quiet (ask context False (Spec.encode model.editing values) model)

                    else
                        quiet (submit context model)

                ( False, Err _ ) ->
                    quiet (submit context model)

        AskRemove ->
            case model.editing of
                Just event ->
                    quiet (ask context True (Encode.object [ ( "id", Encode.int event.id ), ( "noSchool", Encode.bool False ) ]) model)

                Nothing ->
                    quiet ( model, Cmd.none )

        GotTouched result ->
            let
                ( touched, effect ) =
                    Ui.settle Remote.Loading result

                asked =
                    { model | checking = False, asking = Maybe.map (\q -> { q | touched = touched }) model.asking }

                needsAnswer =
                    case ( model.asking, result ) of
                        ( Just q, Ok t ) ->
                            q.removes || (t.registers == 0 && t.cancels + t.restores > 0)

                        ( Just q, Err _ ) ->
                            -- a removal is still asked for; a save goes on, and the server says what is wrong in the form
                            q.removes

                        _ ->
                            False
            in
            if effect /= NoEffect then
                ( asked, Cmd.none, effect )

            else if needsAnswer then
                let
                    ( confirm, cmd ) =
                        ConfirmDialog.open "event-save" model.confirm
                in
                ( { asked | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

            else
                quiet (submit context asked)

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            quiet ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd )

        Cancelled ->
            quiet (closeConfirm model)

        Confirmed ->
            case ( model.asking |> Maybe.map .removes, model.editing ) of
                ( Just True, Just event ) ->
                    let
                        ( keys, sending ) =
                            Api.write
                                { language = Context.language context.settings
                                , method = "DELETE"
                                , path = "/api/calendar/" ++ String.fromInt event.id
                                , body = Just (Encode.object [ ( "version", Encode.int event.version ) ])
                                , decoder = Decode.succeed ()
                                , toMsg = Removed
                                }
                                model.keys
                    in
                    quiet ( { model | keys = keys, confirm = ConfirmDialog.setBusy model.confirm }, sending )

                _ ->
                    let
                        ( closed, closeCmd ) =
                            closeConfirm model

                        ( sent, cmd ) =
                            submit context closed
                    in
                    quiet ( sent, Cmd.batch [ closeCmd, cmd ] )

        Removed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( unasked, confirmCmd ) =
                            closeConfirm settled

                        ( closed, closeCmd ) =
                            close unasked

                        ( next, cmd ) =
                            reload context closed
                    in
                    ( next, Cmd.batch [ confirmCmd, closeCmd, cmd ], Notice (text locale "Hendelsen er slettet" "Event removed") (model.editing |> Maybe.map .title |> Maybe.withDefault "") )

                Err failure ->
                    let
                        -- somebody else changed it first: the dialog shows it as it is now, and it can be removed from there
                        theirs =
                            Api.current Data.eventDecoder failure

                        ( next, cmd ) =
                            reload context { settled | confirm = ConfirmDialog.setFailed failure model.confirm }
                    in
                    ( { next | editing = Maybe.map Just theirs |> Maybe.withDefault model.editing, form = Maybe.map Spec.fill theirs |> Maybe.withDefault model.form }, cmd, Ui.ended (Err failure) )

        Saved ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) Spec.form model.form

                settled =
                    { model | form = form, formKeys = formKeys }
            in
            case ( result, model.editing ) of
                ( Ok (), _ ) ->
                    let
                        ( closed, closeCmd ) =
                            close settled

                        ( next, reloadCmd ) =
                            reload context closed
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, closeCmd, reloadCmd ], Notice (text locale "Kalenderen er lagret" "Calendar saved") (Form.get Spec.fields.title model.form) )

                ( Err failure, Just event ) ->
                    if KlarApi.code failure == "conflict" then
                        ( { settled | latest = Remote.Loading, conflict = Conflict.reset model.conflict }
                        , Cmd.batch [ Cmd.map FormMsg cmd, latestOf context event ]
                        , NoEffect
                        )

                    else
                        ( settled, Cmd.map FormMsg cmd, Ui.ended (Err failure) )

                ( Err failure, Nothing ) ->
                    ( settled, Cmd.map FormMsg cmd, Ui.ended (Err failure) )

        GotLatest result ->
            let
                id =
                    model.editing |> Maybe.map .id

                found =
                    result |> Result.map (List.filter (\e -> Just e.id == id) >> List.head)
            in
            case found of
                Ok (Just event) ->
                    quiet ( { model | latest = Remote.Loaded event }, Cmd.none )

                Ok Nothing ->
                    -- moved or removed by the other person: start over from the calendar as it is now
                    let
                        ( closed, cmd ) =
                            close model

                        ( next, reloadCmd ) =
                            reload context closed
                    in
                    ( next, Cmd.batch [ cmd, reloadCmd ], Caution (text locale "Hendelsen er flyttet eller slettet av noen andre" "Someone else moved or removed this event") "" )

                Err failure ->
                    ( { model | latest = Remote.settle model.latest (Err failure) }, Cmd.none, Ui.ended (Err failure) )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    Conflict.update inner model.conflict
            in
            quiet ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd )

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    update context
                        Save
                        { model
                            | form = List.foldl (Merge.apply theirs) model.form choices
                            , editing = Just theirs
                            , latest = Remote.NotAsked
                            , conflict = Conflict.reset model.conflict
                        }

                Nothing ->
                    quiet ( model, Cmd.none )


middle : TimeGrid.State -> Date
middle grid =
    Date.addDays 14 (TimeGrid.visibleRange grid).from


show : Context -> TimeGrid.State -> Model -> ( Model, Cmd Msg )
show context grid model =
    fetchIfMoved context { model | grid = grid, calendar = Calendar.showDate (middle grid) model.calendar } Cmd.none


reload : Context -> Model -> ( Model, Cmd Msg )
reload context model =
    ( { model | events = Remote.refresh model.events }, load context model.range )


latestOf : Context -> Event -> Cmd Msg
latestOf context event =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "calendar" ] [ Url.Builder.string "from" (Date.toIso event.from), Url.Builder.string "to" (Date.toIso event.to) ])
        Data.decoder
        GotLatest


eventOf : Int -> Model -> Maybe Event
eventOf id model =
    Remote.toMaybe model.events |> Maybe.withDefault [] |> List.filter (\e -> e.id == id) |> List.head


dropped : Model -> TimeGrid.Change Int -> Maybe ( Event, ( Date, Date ) )
dropped model change =
    case ( TimeGrid.changeEvent change |> Maybe.andThen (\id -> eventOf id model), TimeGrid.changeWhen change ) of
        ( Just event, TimeGrid.AllDay period ) ->
            Just ( event, ( period.from, period.to ) )

        _ ->
            Nothing


openWith : Maybe Event -> Form.State () -> Model -> ( Model, Cmd Msg )
openWith editing form model =
    let
        ( modal, cmd ) =
            Modal.open
                (if editing == Nothing then
                    "event-new"

                 else
                    ""
                )
                model.modal

        ( keys, formKeys ) =
            KlarApi.newKeys model.keys
    in
    ( { model | modal = modal, keys = keys, formKeys = formKeys, editing = editing, form = form, asking = Nothing, latest = Remote.NotAsked, conflict = Conflict.reset model.conflict }, Cmd.map ModalMsg cmd )


{-| The dialog closes and a move is over: the grid starts anew on the same month, or its live region would still
say "Moved to ..." of an event that went back.
-}
close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal, latest = Remote.NotAsked, grid = monthGrid (middle model.grid) }, Cmd.map ModalMsg cmd )


closeConfirm : Model -> ( Model, Cmd Msg )
closeConfirm model =
    let
        ( confirm, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd )


{-| Ask the server what the change does to the lessons before it is made.
-}
ask : Context -> Bool -> Encode.Value -> Model -> ( Model, Cmd Msg )
ask context removes body model =
    ( { model | checking = True, asking = Just { removes = removes, touched = Remote.Loading } }
    , Api.query
        { language = Context.language context.settings
        , path = "/api/calendar/preview"
        , body = body
        , decoder = Data.touchedDecoder
        , toMsg = GotTouched
        }
    )


submit : Context -> Model -> ( Model, Cmd Msg )
submit context model =
    let
        attempt =
            Form.submit (Settings.locale context.settings) Spec.form model.form

        ( method, path ) =
            case model.editing of
                Just event ->
                    ( "PUT", "/api/calendar/" ++ String.fromInt event.id )

                Nothing ->
                    ( "POST", "/api/calendar" )

        ( formKeys, sending ) =
            Api.whenValid attempt.request
                (\r ->
                    { language = Context.language context.settings
                    , method = method
                    , path = path
                    , body = Just (Spec.encode model.editing r.values)
                    , decoder = Decode.succeed ()
                    , toMsg = Saved r.ticket
                    }
                )
                model.formKeys
    in
    ( { model | form = attempt.state, formKeys = formKeys }
    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
    )



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        writes =
            Context.can context "calendar.write"

        shown =
            middle model.grid
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.TermCalendar
            , subtitle = text locale "Ferier, eksamener og hendelser i skoleåret." "Holidays, exams and events of the school year."
            , back = Nothing
            , actions =
                if writes then
                    [ Button.view [ Button.primary, Button.id "event-new", Button.icon Icon.plus, Button.onClick OpenNew, Button.settings settings ] (text locale "Ny hendelse" "New event") ]

                else
                    []
            , badges = []
            }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ Layout.stack [ Layout.gap 3, Layout.grow ]
                [ Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
                    [ Text.headingAt 2 (Format.monthYear locale shown)
                    , Layout.spacer
                    , Button.iconOnly [ Button.id "month-previous", Button.onClick (Step -1), Button.settings settings ] Icon.chevronLeft (text locale "Forrige måned" "Previous month")
                    , Button.view [ Button.id "month-today", Button.onClick Today, Button.settings settings ] (text locale "I dag" "Today")
                    , Button.iconOnly [ Button.id "month-next", Button.onClick (Step 1), Button.settings settings ] Icon.chevronRight (text locale "Neste måned" "Next month")
                    ]
                , TimeGrid.view GridMsg
                    [ TimeGrid.remote Ids.int model.range (Remote.map (List.map (View.toEvent locale)) model.events)
                    , TimeGrid.onOpen OpenEvent
                    , TimeGrid.onRetry Reload
                    , TimeGrid.readOnly (not writes)
                    , TimeGrid.ariaLabel (RouteTitle.title locale Route.TermCalendar)
                    , TimeGrid.settings settings
                    ]
                    model.grid
                ]
            , if context.narrow then
                -- a phone has room for the month alone
                Html.text ""

              else
                Layout.stack [ Layout.width 260 ]
                    [ Calendar.view CalendarMsg
                        [ Calendar.ariaLabel (text locale "Tre måneder" "Three months")
                        , Calendar.remote (Remote.map (Data.noSchool >> List.map (\( day, title ) -> Calendar.dot day Theme.Warning (text locale "Skolefri: " "No school: " ++ title))) model.events)
                        , Calendar.onRetry Reload
                        , Calendar.settings settings
                        ]
                        model.calendar
                    ]
            ]
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        writes =
            Context.can context "calendar.write"
    in
    [ Modal.view ModalMsg
        [ Modal.onRequestClose Close, Modal.busy (saving model), Modal.settings settings ]
        model.modal
        (case model.editing of
            Nothing ->
                text locale "Ny hendelse" "New event"

            Just event ->
                if writes then
                    text locale "Rediger hendelsen" "Edit event"

                else
                    event.title
        )
        (if writes then
            [ View.viewForm
                { toMsg = FormMsg
                , onSave = Save
                , onClose = Close
                , onRemove =
                    if model.editing == Nothing then
                        Nothing

                    else
                        Just AskRemove
                }
                context
                (saving model)
                model.form
            , viewConflict context model
            ]

         else
            model.editing |> Maybe.map (View.facts settings >> List.singleton) |> Maybe.withDefault []
        )
    , View.viewConfirm { toMsg = ConfirmMsg, onConfirm = Confirmed, onCancel = Cancelled }
        settings
        { removes = model.asking |> Maybe.map .removes |> Maybe.withDefault False
        , touched = model.asking |> Maybe.andThen (.touched >> Remote.toMaybe) |> Maybe.withDefault { cancels = 0, restores = 0, registers = 0 }
        }
        model.confirm
    ]


viewConflict : Context -> Model -> Html Msg
viewConflict context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        title =
            text locale "Hendelsen er endret av noen andre" "Someone else changed this event"
    in
    case model.latest of
        Remote.NotAsked ->
            Html.text ""

        _ ->
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.title title, Alert.settings settings ]
                    (text locale "Utkastet ditt er beholdt. Velg verdi for hvert felt dere begge har endret, og bruk valget." "Your draft is kept. Choose a value for each field you both changed, then apply.")
                , Conflict.view ConflictMsg
                    [ Conflict.onApply Merged, Conflict.settings settings ]
                    { label = title, ids = Ids.string, fields = Remote.map (Merge.fields locale model.editing model.form) model.latest }
                    model.conflict
                ]
