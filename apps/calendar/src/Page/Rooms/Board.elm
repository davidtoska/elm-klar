module Page.Rooms.Board exposing (Model, Msg, enter, init, open, overlays, quietly, refresh, update, view)

{-| The rooms board (N12): one day with the rooms of a site as columns, twelve at a time. A drag
on a free column books that room after a short dialog for the title; an own booking is dragged to
another room or time through the same `Move` the calendar uses, so a meeting with guests or a
series asks first. A refusal lets the event spring back and says why.
-}

import Api
import Api.Board as Board exposing (Board, Booking)
import Api.EventEdit as EventEdit
import Api.Occurrences as Served
import Api.Rooms exposing (Room)
import Context exposing (Context, Out(..))
import Copy.Rooms as Copy
import Dict
import Discard
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import NoSites
import Page.Calendar.Move as Move
import Page.Rooms.Booking exposing (Draft, askOf, keyOf, mayBook, movable, newEvent, settled, takenBy, timeText, toEvent, wall)
import Route
import Time
import Ui


type alias Model =
    { site : String
    , date : Date
    , floor : Maybe Int
    , seats : NumberInput.State
    , features : List String
    , page : Int
    , board : Remote Board
    , ticket : Int
    , grid : TimeGrid.State
    , siteSelect : Select.State String
    , floorSelect : Select.State String
    , datePicker : DatePicker.State
    , draft : Maybe Draft
    , modal : Modal.State
    , discard : Discard.Model
    , title : String
    , titleMissing : Bool
    , saving : Bool
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    , move : Move.Model
    }


type Msg
    = Got Int (Result Problem Board)
    | Retry
    | GridMsg TimeGrid.Msg
    | SiteMsg (Select.Msg String)
    | FloorMsg (Select.Msg String)
    | DateMsg DatePicker.Msg
    | SeatsMsg NumberInput.Msg
    | SetFeatures (List String)
    | SetPage Int
    | GoTo Date
    | ModalMsg Modal.Msg
    | CloseAsked
    | DiscardMsg Discard.Msg
    | CloseDialog
    | TitleTyped String
    | Book
    | Booked String (KlarApi.Reply EventEdit.Saved)
    | MoveMsg Move.Msg
    | Open String


init : String -> Model
init seed =
    { site = ""
    , date = Date.fromEpochDay 0
    , floor = Nothing
    , seats = NumberInput.init "rooms-seats"
    , features = []
    , page = 1
    , board = Remote.NotAsked
    , ticket = 0
    , grid = TimeGrid.init "rooms-grid" |> TimeGrid.setSpan TimeGrid.day
    , siteSelect = Select.init "rooms-site"
    , floorSelect = Select.init "rooms-floor" |> Select.setValue (Just "all")
    , datePicker = DatePicker.init "rooms-date"
    , draft = Nothing
    , modal = Modal.init "rooms-book" |> Modal.setInitialFocus [ "rooms-title" ]
    , discard = Discard.init "rooms-discard"
    , title = ""
    , titleMissing = False
    , saving = False
    , keys = KlarApi.keys (seed ++ "-rooms-board")
    , openings = KlarApi.keys (seed ++ "-rooms-board-dialog")
    , move = Move.init (seed ++ "-rooms")
    }


{-| The page opened on an address: the site and the day of it, else the person's own
site on the day the calendar shows. A board that was read before is drawn at once, in a new grid that
starts at midnight.
-}
enter : Context -> Date -> Maybe { site : String, date : Date } -> Model -> ( Model, Cmd Msg )
enter ctx shown target model =
    open ctx shown target model
        |> (\( next, cmd ) ->
                if Remote.toMaybe next.board == Nothing then
                    ( next, cmd )

                else
                    ( next, Cmd.batch [ cmd, toWorkingHours next ] )
           )


{-| The same without a scroll, for a page that is open already: the first answer scrolls it, and two
scrolls at a time end at midnight (FINDINGS.md, calendar-f3-2).
-}
open : Context -> Date -> Maybe { site : String, date : Date } -> Model -> ( Model, Cmd Msg )
open ctx shown target model =
    let
        ( site, date ) =
            case target of
                Just t ->
                    ( t.site, t.date )

                Nothing ->
                    ( model.site, shown )
    in
    ask ctx
        { model
            | site = site
            , date = date
            , datePicker = DatePicker.setValue (Just date) model.datePicker
            , siteSelect =
                Select.setValue
                    (if site == "" then
                        Nothing

                     else
                        Just site
                    )
                    model.siteSelect
            , grid = TimeGrid.showDate date model.grid
            , draft = Nothing
            , board =
                -- Another day or site: the old bookings would be drawn on the wrong one.
                if site == model.site && date == model.date then
                    model.board

                else
                    Remote.NotAsked
        }


{-| Scrolls the hours to the start of the working day.
-}
toWorkingHours : Model -> Cmd Msg
toWorkingHours model =
    Cmd.map GridMsg (TimeGrid.reveal (8 * 60) model.grid)


refresh : Context -> Model -> ( Model, Cmd Msg )
refresh =
    ask


ask : Context -> Model -> ( Model, Cmd Msg )
ask ctx model =
    quietly ctx { model | board = Remote.refresh model.board }


{-| Reads the board again without dimming it: others changed something.
-}
quietly : Context -> Model -> ( Model, Cmd Msg )
quietly ctx model =
    ( { model | ticket = model.ticket + 1 }
    , Board.board
        { site = model.site
        , floor = model.floor
        , seats = NumberInput.value model.seats |> Maybe.map round |> Maybe.withDefault 0 |> max 0
        , features = model.features
        , page = model.page
        , date = model.date
        , zone = ctx.zoneName
        }
        (Got (model.ticket + 1))
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, [] )

            else
                let
                    first =
                        Remote.toMaybe model.board |> Maybe.map (\_ -> False) |> Maybe.withDefault True

                    site =
                        result |> Result.map .site |> Result.withDefault model.site
                in
                ( { model
                    | board = Remote.settle model.board result
                    , site = site
                    , siteSelect = Select.setValue (Just site) model.siteSelect
                  }
                , if first then
                    toWorkingHours model

                  else
                    Cmd.none
                , []
                )

        Retry ->
            ask ctx model |> plain

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                after =
                    { model | grid = grid }

                shown =
                    (TimeGrid.visibleRange grid).from
            in
            (case TimeGrid.change Ids.string model.grid grid of
                Just change ->
                    applyChange ctx change after

                Nothing ->
                    -- Compared with the grid as it was, not with the day of the page: a scroll or a timer of a grid
                    -- that is left behind also comes here after a change of user, when the day is that of `init`.
                    if shown /= (TimeGrid.visibleRange model.grid).from then
                        ( after, Cmd.none, [ goTo model.site shown ] )

                    else
                        ( after, Cmd.none, [] )
            )
                |> (\( next, more, outs ) -> ( next, Cmd.batch [ Cmd.map GridMsg cmd, more ], outs ))

        SiteMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.siteSelect

                next =
                    { model | siteSelect = select }
            in
            case Select.value select of
                Just site ->
                    if site /= model.site then
                        ( { next | floor = Nothing, floorSelect = Select.setValue (Just "all") model.floorSelect, page = 1 }, Cmd.map SiteMsg cmd, [ goTo site model.date ] )

                    else
                        ( next, Cmd.map SiteMsg cmd, [] )

                Nothing ->
                    ( next, Cmd.map SiteMsg cmd, [] )

        FloorMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.floorSelect

                floor =
                    Select.value select |> Maybe.andThen String.toInt
            in
            filtered ctx (floor /= model.floor) { model | floorSelect = select, floor = floor } (Cmd.map FloorMsg cmd)

        DateMsg inner ->
            let
                ( picker, cmd ) =
                    DatePicker.update inner model.datePicker

                next =
                    { model | datePicker = picker }
            in
            case DatePicker.value picker of
                Just date ->
                    if date /= model.date then
                        ( next, Cmd.map DateMsg cmd, [ goTo model.site date ] )

                    else
                        ( next, Cmd.map DateMsg cmd, [] )

                Nothing ->
                    ( next, Cmd.map DateMsg cmd, [] )

        SeatsMsg inner ->
            let
                ( seats, cmd ) =
                    NumberInput.update inner model.seats
            in
            filtered ctx (NumberInput.value seats /= NumberInput.value model.seats) { model | seats = seats } (Cmd.map SeatsMsg cmd)

        SetFeatures features ->
            filtered ctx True { model | features = features } Cmd.none

        SetPage page ->
            ask ctx { model | page = page } |> plain

        GoTo date ->
            ( model, Cmd.none, [ goTo model.site date ] )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( dropDraft { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        CloseDialog ->
            closeDialog model |> plain

        CloseAsked ->
            if String.trim model.title == "" then
                closeDialog model |> plain

            else
                Discard.ask model.modal model.discard |> Tuple.mapBoth (\s -> { model | discard = s }) (Cmd.map DiscardMsg) |> plain

        DiscardMsg inner ->
            case Discard.update inner model.discard of
                ( discard, _, True ) ->
                    closeDialog { model | discard = discard } |> plain

                ( discard, cmd, False ) ->
                    ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] )

        TitleTyped title ->
            ( { model | title = title, titleMissing = False }, Cmd.none, [] )

        Book ->
            case ( model.draft, model.saving ) of
                ( Just draft, False ) ->
                    if String.trim model.title == "" then
                        ( { model | titleMissing = True }, Cmd.none, [] )

                    else
                        book ctx draft model

                _ ->
                    ( model, Cmd.none, [] )

        Booked title reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                room =
                    model.draft |> Maybe.andThen (\d -> roomOf d.room model)

                -- Refused: the draft goes too, so the event springs back, and the day is read again.
                ( closed, cmd ) =
                    closeDialog { model | saving = False, keys = keys }

                ( next, askCmd ) =
                    ask ctx closed

                name =
                    Maybe.map .name room |> Maybe.withDefault ""
            in
            ( next
            , Cmd.batch [ cmd, askCmd ]
            , case result of
                Ok saved ->
                    Notify Theme.Success
                        (if Maybe.map .policy room == Just "approval" then
                            Copy.requested l name

                         else
                            Copy.booked l title name
                        )
                        :: List.map (Notify Theme.Warning) saved.warnings

                Err failure ->
                    [ Notify Theme.Danger (reason l failure) ]
            )

        MoveMsg inner ->
            case Move.update l inner model.move of
                ( move, cmd, Move.Working ) ->
                    ( { model | move = move }, Cmd.map MoveMsg cmd, [] )

                ( move, cmd, Move.Finished saved outs ) ->
                    let
                        ( next, askCmd ) =
                            ask ctx
                                (if saved /= Nothing then
                                    { model | move = move }

                                 else
                                    { model | move = move, draft = Nothing }
                                )
                    in
                    ( { next
                        | draft = Nothing
                        , board =
                            if saved /= Nothing then
                                Remote.map (settled model.draft) next.board

                            else
                                next.board
                      }
                    , Cmd.batch [ Cmd.map MoveMsg cmd, askCmd ]
                    , outs
                    )

        Open key ->
            case findBooking key model of
                Just booking ->
                    if booking.occurrence.masked == Served.Unmasked then
                        ( model
                        , Cmd.none
                        , [ Go (Route.href (Route.EventDetail { calendarId = booking.occurrence.calendarId, eventId = booking.occurrence.eventId, at = Just booking.occurrence.startMs })) ]
                        )

                    else
                        ( model, Cmd.none, [] )

                Nothing ->
                    ( model, Cmd.none, [] )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
plain ( model, cmd ) =
    ( model, cmd, [] )


reason : Locale -> Problem -> String
reason l failure =
    Dict.values (KlarApi.fields failure) |> List.head |> Maybe.withDefault (Api.message l failure)


filtered : Context -> Bool -> Model -> Cmd Msg -> ( Model, Cmd Msg, List Out )
filtered ctx changed model cmd =
    if changed then
        ask ctx { model | page = 1 } |> (\( next, more ) -> ( next, Cmd.batch [ cmd, more ], [] ))

    else
        ( model, cmd, [] )


goTo : String -> Date -> Out
goTo site date =
    Go (Route.href (Route.RoomsBoard (Just { site = site, date = date })))


bookingsOf : Model -> List Booking
bookingsOf model =
    Remote.toMaybe model.board |> Maybe.map .bookings |> Maybe.withDefault []


roomOf : String -> Model -> Maybe Room
roomOf id model =
    Remote.toMaybe model.board |> Maybe.andThen (\b -> List.filter (\r -> r.id == id) b.rooms |> List.head)


findBooking : String -> Model -> Maybe Booking
findBooking key model =
    Remote.toMaybe model.board |> Maybe.andThen (\b -> List.filter (\x -> keyOf x == key) b.bookings |> List.head)


{-| A drag was finished: a new booking opens the dialog, an own booking is moved, and a place
that is taken is refused at once with the time it is taken.
-}
applyChange : Context -> TimeGrid.Change String -> Model -> ( Model, Cmd Msg, List Out )
applyChange ctx change model =
    let
        l =
            Context.locale ctx

        key =
            TimeGrid.changeEvent change
    in
    case ( TimeGrid.changeWhen change, TimeGrid.changeResource Ids.string change ) of
        ( TimeGrid.Timed time, Just room ) ->
            case takenBy key room time (bookingsOf model) of
                Just other ->
                    ( model
                    , Cmd.none
                    , [ Notify Theme.Danger (Copy.taken l (roomOf room model |> Maybe.map .name |> Maybe.withDefault room) (timeText ctx (Time.millisToPosix other.occurrence.startMs) (Time.millisToPosix other.occurrence.endMs))) ]
                    )

                Nothing ->
                    case key of
                        Nothing ->
                            let
                                ( modal, cmd ) =
                                    Modal.open "rooms-today" model.modal

                                ( openings, keys ) =
                                    KlarApi.newKeys model.openings
                            in
                            ( { model | openings = openings, keys = keys, modal = modal, title = "", titleMissing = False, draft = Just { key = Nothing, room = room, start = time.start, end = time.end, title = "" } }, Cmd.map ModalMsg cmd, [] )

                        Just id ->
                            case ( findBooking id model, model.draft ) of
                                ( Just booking, Nothing ) ->
                                    if movable ctx booking then
                                        let
                                            ( move, cmd ) =
                                                Move.start (askOf ctx booking room time) model.move
                                        in
                                        ( { model | move = move, draft = Just { key = Just id, room = room, start = time.start, end = time.end, title = booking.occurrence.title } }, Cmd.map MoveMsg cmd, [] )

                                    else
                                        ( model, Cmd.none, [] )

                                _ ->
                                    ( model, Cmd.none, [] )

        _ ->
            ( model, Cmd.none, [ Notify Theme.Info (Copy.timedOnly l) ] )


book : Context -> Draft -> Model -> ( Model, Cmd Msg, List Out )
book ctx draft model =
    let
        title =
            String.trim model.title

        body =
            EventEdit.encode
                { calendarId = ctx.user.email
                , title = title
                , allDay = False
                , start = wall ctx draft.start
                , end = wall ctx draft.end
                , from = ""
                , to = ""
                , zone = ctx.zoneName
                , rrule = ""
                , guests = []
                , rooms = [ draft.room ]
                , skipRoomOn = []
                , location = ""
                , visibility = "default"
                , color = ""
                , description = ""
                , version = Nothing
                }

        ( keys, cmd ) =
            Api.write (EventEdit.save Nothing body) (Booked title) model.keys
    in
    ( { model | saving = True, keys = keys, draft = Just { draft | title = title } }, cmd, [] )


closeDialog : Model -> ( Model, Cmd Msg )
closeDialog model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    -- The dialog came from a drag, so the keyboard goes back to the grid.
    ( dropDraft { model | modal = modal }, Cmd.batch [ Cmd.map ModalMsg cmd, Cmd.map GridMsg (TimeGrid.focus model.grid) ] )


{-| The dialog is closed: the new booking it asked about goes from the grid.
-}
dropDraft : Model -> Model
dropDraft model =
    case ( Modal.isOpen model.modal, Maybe.map .key model.draft ) of
        ( False, Just Nothing ) ->
            { model | draft = Nothing }

        _ ->
            model



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.rooms l)
            , PageHeader.subtitle
                (if mayBook ctx then
                    Copy.roomsHelp l

                 else
                    Copy.roomsReadOnly l
                )
            , PageHeader.actions
                [ Button.iconOnly [ Button.id "rooms-previous", Button.settings ctx.settings, Button.onClick (GoTo (Date.addDays -1 model.date)) ] Icon.chevronLeft (Copy.previousDay l)
                , Button.view [ Button.id "rooms-today", Button.settings ctx.settings, Button.onClick (GoTo ctx.today) ] (Copy.today l)
                , Button.iconOnly [ Button.id "rooms-next", Button.settings ctx.settings, Button.onClick (GoTo (Date.addDays 1 model.date)) ] Icon.chevronRight (Copy.nextDay l)
                ]
            ]
        , if Maybe.map .sites (Remote.toMaybe model.board) == Just [] then
            Html.text ""

          else
            filters ctx model
        , case Remote.toMaybe model.board of
            Just board ->
                if List.isEmpty board.sites then
                    NoSites.view ctx

                else if List.isEmpty board.rooms then
                    let
                        narrowed =
                            model.floor /= Nothing || NumberInput.value model.seats /= Nothing || not (List.isEmpty model.features)

                        ( title, help ) =
                            if narrowed then
                                ( Copy.noRooms l, Copy.noRoomsHelp l )

                            else
                                ( Copy.noRoomsYet l, Copy.noRoomsYetHelp l )
                    in
                    EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.search, EmptyState.title title, EmptyState.description help ]

                else
                    Layout.stack [ Layout.gap 3 ]
                        [ gridView ctx board.rooms model
                        , if board.total > board.pageSize then
                            Pagination.view [ Pagination.id "rooms-pages", Pagination.onPage SetPage, Pagination.settings ctx.settings ]
                                { page = board.page, pageSize = board.pageSize, total = board.total }

                          else
                            Html.text ""
                        ]

            Nothing ->
                gridView ctx [] model
        ]


filters : Context -> Model -> Html Msg
filters ctx model =
    let
        l =
            Context.locale ctx

        board =
            Remote.toMaybe model.board

        sites =
            Maybe.map .sites board |> Maybe.withDefault []

        floors =
            Maybe.map .floors board |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.grid [ Layout.minColumn 180, Layout.gap 3 ]
            [ Select.view SiteMsg
                [ Select.label (Copy.site l)
                , Select.options (List.map (\s -> Select.option s.id s.name) sites)
                , Select.settings ctx.settings
                ]
                model.siteSelect
            , Select.view FloorMsg
                [ Select.label (Copy.floor l)
                , Select.options (Select.option "all" (Copy.allFloors l) :: List.map (\n -> Select.option (String.fromInt n) (Copy.floorName l n)) floors)
                , Select.settings ctx.settings
                ]
                model.floorSelect
            , DatePicker.view DateMsg [ DatePicker.label (Copy.date l), DatePicker.settings ctx.settings ] model.datePicker
            , NumberInput.view SeatsMsg [ NumberInput.label (Copy.minSeats l), NumberInput.min 1, NumberInput.max 500, NumberInput.settings ctx.settings ] model.seats
            ]
        , CheckboxGroup.view
            [ CheckboxGroup.id "rooms-features"
            , CheckboxGroup.label (Copy.equipment l)
            , CheckboxGroup.horizontal
            , CheckboxGroup.options (List.map (\f -> CheckboxGroup.option f (Copy.feature l f)) Copy.features)
            , CheckboxGroup.selected model.features
            , CheckboxGroup.onChange SetFeatures
            , CheckboxGroup.settings ctx.settings
            ]
        ]


gridView : Context -> List Room -> Model -> Html Msg
gridView ctx rooms model =
    let
        l =
            Context.locale ctx

        range =
            { from = model.date, to = model.date }

        shown =
            Remote.map (\board -> List.map (toEvent ctx model.draft) board.bookings ++ newEvent model.draft) model.board
    in
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel (Copy.boardLabel l (Format.dateLong l model.date))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string range shown
        , TimeGrid.resources Ids.string (List.map (\r -> { id = r.id, label = r.name ++ " · " ++ String.fromInt r.capacity }) rooms)
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        , TimeGrid.slotMinutes 30
        , TimeGrid.maxHeight 640
        , TimeGrid.readOnly (not (mayBook ctx))
        , TimeGrid.onOpen Open
        , TimeGrid.onRetry Retry
        ]
        model.grid


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx

        room =
            model.draft |> Maybe.andThen (\d -> roomOf d.room model)

        name =
            Maybe.map .name room |> Maybe.withDefault ""

        time =
            model.draft
                |> Maybe.map (\d -> Format.dateLong l model.date ++ ", " ++ timeText ctx d.start d.end)
                |> Maybe.withDefault ""
    in
    [ Overlay.map MoveMsg (Move.view ctx.settings model.move)
    , Modal.view ModalMsg
        [ Modal.small
        , Modal.settings ctx.settings
        , Modal.busy model.saving
        , Modal.onRequestClose CloseAsked
        , Modal.footer
            [ Button.view [ Button.settings ctx.settings, Button.disabled model.saving, Button.onClick CloseDialog ] (Copy.cancel l)
            , Button.view [ Button.id "rooms-book-save", Button.primary, Button.settings ctx.settings, Button.loading model.saving, Button.onClick Book ] (Copy.bookIt l)
            ]
        ]
        model.modal
        (Copy.book l name)
        [ Html.form [ Ui.onSubmit Book ]
            [ Layout.stack [ Layout.gap 3 ]
                [ Text.text time
                , TextInput.view
                    [ TextInput.id "rooms-title"
                    , TextInput.label (Copy.titleLabel l)
                    , TextInput.required
                    , TextInput.value model.title
                    , TextInput.onInput TitleTyped
                    , TextInput.maxLength 200
                    , TextInput.settings ctx.settings
                    , TextInput.errorMaybe
                        (if model.titleMissing then
                            Just (Copy.titleNeeded l)

                         else
                            Nothing
                        )
                    ]
                , if Maybe.map .policy room == Just "approval" then
                    Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings ctx.settings ] (Copy.needsApproval l)

                  else
                    Html.text ""
                ]
            ]
        ]
    , Discard.view ctx model.discard |> Overlay.map DiscardMsg
    ]
