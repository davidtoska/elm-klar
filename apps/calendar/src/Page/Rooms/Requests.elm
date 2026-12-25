module Page.Rooms.Requests exposing (Model, Msg, init, load, quietly, shortcuts, update, view)

{-| The room requests (N12): what waits for the facilities team, oldest first, and beside each
the day of the room with the request drawn in it. A approves, X declines with a reason and M
approves in another room; the next request then opens.
-}

import Api exposing (Failure)
import Api.Board as Board exposing (Board, Request)
import Api.Occurrences as Served
import Api.Rooms exposing (Room)
import Context exposing (Context, Out(..))
import Copy.Rooms as Copy
import Html exposing (Html)
import Json.Decode as Decode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.WorkQueue as WorkQueue
import Queue
import Time
import WriteKey


type alias Model =
    { items : Remote (List Request)
    , total : Int
    , page : Int
    , loadingMore : Bool
    , queue : WorkQueue.State
    , panel : Panel
    , from : From
    , refocus : Bool
    , reason : String
    , missing : Bool
    , other : Select.State String
    , rooms : Remote (List Room)
    , day : Maybe { room : String, date : Date }
    , board : Remote Board
    , grid : TimeGrid.State
    , sending : Bool
    , keys : WriteKey.State
    }


{-| What is open under the request: the three buttons, the reason, or the other room.
-}
type Panel
    = Buttons
    | Reason
    | OtherRoom


{-| Where a decision was begun, which says where the focus goes on: a key goes on from the row of the
next request, a button in the detail from its detail (which is what a phone shows).
-}
type From
    = Row
    | Detail


type alias Page =
    { items : List Request, total : Int }


type Msg
    = NoOp
    | Got (Result Failure Page)
    | GotMore (Result Failure Page)
    | LoadMore
    | Retry
    | QueueMsg WorkQueue.Msg
    | GotDay { room : String, date : Date } (Result Failure Board)
    | RetryDay
    | GridMsg TimeGrid.Msg
    | Show From Panel
    | ReasonTyped String
    | OtherMsg (Select.Msg String)
    | GotRooms String (Result Failure (List Room))
    | RetryRooms
    | Approve From
    | Decline
    | MoveIt
    | Decided String Request (Result Failure Int)


init : Model
init =
    { items = Remote.NotAsked
    , total = 0
    , page = 1
    , loadingMore = False
    , queue = WorkQueue.init "room-queue"
    , panel = Buttons
    , from = Row
    , refocus = False
    , reason = ""
    , missing = False
    , other = Select.init "request-other-room"
    , rooms = Remote.NotAsked
    , day = Nothing
    , board = Remote.NotAsked
    , grid = TimeGrid.init "request-day" |> TimeGrid.setSpan TimeGrid.day
    , sending = False
    , keys = WriteKey.init "room-requests"
    }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | items = Remote.refresh model.items, page = 1 }, Board.requests 1 Got )


{-| Others changed something: the first page is read again without dimming it.
-}
quietly : Model -> ( Model, Cmd Msg )
quietly model =
    ( model
    , if model.page == 1 && not model.sending then
        Board.requests 1 Got

      else
        Cmd.none
    )


keyOf : Request -> String
keyOf request =
    String.join "/" [ request.calendarId, request.eventId, request.roomId ]


rows : Model -> List Request
rows model =
    Remote.withDefault [] model.items


selected : Model -> Maybe Request
selected model =
    WorkQueue.selected Ids.string model.queue
        |> Maybe.andThen (\id -> rows model |> List.filter (\r -> keyOf r == id) |> List.head)


selectedKey : Model -> Maybe String
selectedKey model =
    Maybe.map keyOf (selected model)


shortcuts : (Msg -> msg) -> Context -> Model -> List (Shortcut.Shortcut msg)
shortcuts toMsg ctx model =
    let
        l =
            Context.locale ctx

        on char label msg =
            Shortcut.shortcut (Shortcut.char char) (Copy.shortcutGroup l) label (toMsg msg)
    in
    if selectedKey model /= Nothing && List.member "room.decide" ctx.permissions then
        [ on 'a' (Copy.approve l) (Approve Row), on 'x' (Copy.decline l) (Show Row Reason), on 'm' (Copy.move l) (Show Row OtherRoom) ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, [] )

        Got result ->
            let
                counted =
                    { model
                        | items = Remote.settle model.items (result |> Result.map .items |> Result.mapError Api.toProblem)
                        , total = result |> Result.map .total |> Result.withDefault model.total
                    }
            in
            if selectedKey counted == Nothing then
                -- The open request is gone (decided here or by somebody else): the one after it opens.
                let
                    still =
                        shown ctx counted

                    after =
                        rows model
                            |> Queue.after (\r -> Just (keyOf r) == selectedKey model)
                            |> List.map keyOf
                            |> List.filter (\key -> List.member key still)
                in
                openRequest ctx { counted | queue = WorkQueue.setSelected Ids.string (List.head (after ++ still)) counted.queue, refocus = False }
                    |> (\( next, cmd, outs ) ->
                            ( next
                            , if model.refocus then
                                -- An approval declined the request that had the focus.
                                Cmd.batch [ cmd, goOn next ]

                              else
                                cmd
                            , outs
                            )
                       )

            else
                openDay ctx { counted | refocus = False }

        GotMore (Ok page) ->
            ( { model
                | loadingMore = False
                , page = model.page + 1
                , total = page.total
                , items = Remote.map (\old -> old ++ List.filter (\r -> not (List.any (\o -> keyOf o == keyOf r) old)) page.items) model.items
              }
            , Cmd.none
            , []
            )

        GotMore (Err failure) ->
            ( { model | loadingMore = False }, Cmd.none, [ Notify Theme.Danger failure.message ] )

        LoadMore ->
            ( { model | loadingMore = True }, Board.requests (model.page + 1) GotMore, [] )

        Retry ->
            load model |> plain

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                next =
                    { model | queue = queue }
            in
            if selectedKey next == selectedKey model then
                ( next, Cmd.map QueueMsg cmd, [] )

            else
                openRequest ctx next |> (\( opened, dayCmd, outs ) -> ( opened, Cmd.batch [ Cmd.map QueueMsg cmd, dayCmd ], outs ))

        GotDay day result ->
            if model.day == Just day then
                ( { model | board = Remote.settle model.board (Result.mapError Api.toProblem result) }
                , selected model
                    |> Maybe.map (\r -> Cmd.map GridMsg (TimeGrid.reveal (max 0 (60 * Time.toHour ctx.zone (Time.millisToPosix r.startMs) - 60)) model.grid))
                    |> Maybe.withDefault Cmd.none
                , []
                )

            else
                ( model, Cmd.none, [] )

        RetryDay ->
            openDay ctx model

        GridMsg inner ->
            TimeGrid.update inner model.grid |> Tuple.mapBoth (\grid -> { model | grid = grid }) (Cmd.map GridMsg) |> plain

        Show from panel ->
            let
                next =
                    { model | panel = panel, from = from, missing = False }
            in
            case panel of
                OtherRoom ->
                    askRooms next
                        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus "request-other-room" NoOp ])
                        |> plain

                Reason ->
                    ( next, Klar.focus "request-reason" NoOp, [] )

                Buttons ->
                    ( next, Klar.focus "request-approve" NoOp, [] )

        ReasonTyped text ->
            ( { model | reason = text, missing = False }, Cmd.none, [] )

        OtherMsg inner ->
            Select.update inner model.other |> Tuple.mapBoth (\other -> { model | other = other, missing = False }) (Cmd.map OtherMsg) |> plain

        GotRooms key result ->
            if selectedKey model == Just key then
                ( { model | rooms = Remote.settle model.rooms (Result.mapError Api.toProblem result) }, Cmd.none, [] )

            else
                ( model, Cmd.none, [] )

        RetryRooms ->
            askRooms model |> plain

        Approve from ->
            send ctx "accept" "" { model | from = from }

        Decline ->
            if String.trim model.reason == "" then
                ( { model | missing = True }, Cmd.none, [] )

            else
                send ctx "decline" "" model

        MoveIt ->
            case Select.value model.other of
                Just room ->
                    send ctx "move" room model

                Nothing ->
                    ( { model | missing = True }, Cmd.none, [] )

        Decided decision request (Ok others) ->
            decided ctx decision request others { model | sending = False, keys = WriteKey.confirm model.keys }

        Decided _ _ (Err failure) ->
            -- Somebody else may have decided it, or the room was taken: read both again.
            let
                ( next, cmd ) =
                    load { model | sending = False, keys = WriteKey.confirm model.keys }
            in
            ( next, cmd, [ Notify Theme.Danger failure.message ] )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
plain ( model, cmd ) =
    ( model, cmd, [] )


askRooms : Model -> ( Model, Cmd Msg )
askRooms model =
    case selected model of
        Just request ->
            ( { model | rooms = Remote.Loading, other = Select.clear model.other }, Board.freeRooms request (GotRooms (keyOf request)) )

        Nothing ->
            ( model, Cmd.none )


send : Context -> String -> String -> Model -> ( Model, Cmd Msg, List Out )
send ctx decision room model =
    case ( selected model, model.sending ) of
        ( Just request, False ) ->
            let
                asked =
                    Board.decide request
                        { decision = decision
                        , roomId = room
                        , reason =
                            if decision == "decline" then
                                String.trim model.reason

                            else
                                ""
                        }

                ( keys, key ) =
                    WriteKey.for asked.path asked.body (WriteKey.start (Time.posixToMillis ctx.now) model.keys)
            in
            ( { model | sending = True, keys = keys }
            , Api.call { method = "POST", path = asked.path, key = Just key, body = Just asked.body } (Decode.field "declined" Decode.int) (Decided decision request)
            , []
            )

        _ ->
            ( model, Cmd.none, [] )


{-| The request is decided: it leaves the queue and the one after it opens; the list is read
again, because an approval declines the requests that overlap it.
-}
decided : Context -> String -> Request -> Int -> Model -> ( Model, Cmd Msg, List Out )
decided ctx decision request others model =
    let
        l =
            Context.locale ctx

        left =
            List.filter (\r -> keyOf r /= keyOf request) (rows model)

        next =
            (Queue.after (\r -> keyOf r == keyOf request) (rows model) ++ left)
                |> List.map keyOf
                |> List.filter (\key -> List.member key (shown ctx { model | items = Remote.map (\_ -> left) model.items }))
                |> List.head

        name =
            if decision == "move" then
                Select.value model.other
                    |> Maybe.andThen (\id -> Remote.withDefault [] model.rooms |> List.filter (\r -> r.id == id) |> List.head)
                    |> Maybe.map .name
                    |> Maybe.withDefault request.room

            else
                request.room

        text =
            if decision == "decline" then
                Copy.declined l request.title

            else
                Copy.approved l request.title name others

        ( opened, cmd, _ ) =
            openRequest ctx { model | items = Remote.map (\_ -> left) model.items, total = max 0 (model.total - 1), queue = WorkQueue.setSelected Ids.string next model.queue }

        ( loading, loadCmd ) =
            load opened
    in
    ( { loading | refocus = True }, Cmd.batch [ cmd, loadCmd, goOn loading ], [ Notify Theme.Success text ] )


{-| The button or the row that had the focus went with the request: the next one takes it.
-}
goOn : Model -> Cmd Msg
goOn model =
    if List.isEmpty (rows model) then
        Klar.focus queueCardId NoOp

    else
        Cmd.map QueueMsg
            (case model.from of
                Row ->
                    WorkQueue.focusSelected model.queue

                Detail ->
                    WorkQueue.focusDetail model.queue
            )


queueCardId : String
queueCardId =
    "room-queue-card"


{-| The keys of the rows that the search of the queue shows.
-}
shown : Context -> Model -> List String
shown ctx model =
    rows model
        |> List.filter (\r -> Queue.found (WorkQueue.query model.queue) (summary ctx r :: r.title :: List.map .text (facts ctx r)))
        |> List.map keyOf


summary : Context -> Request -> String
summary ctx request =
    request.room ++ " · " ++ timeOf ctx request


{-| What a row says beside its title: how long it has waited, and whether the room is taken.
-}
facts : Context -> Request -> List { text : String, tone : Maybe Theme.Tone }
facts ctx request =
    let
        l =
            Context.locale ctx
    in
    { text = Copy.age l request.ageDays
    , tone =
        Just
            (if request.late then
                Theme.Warning

             else
                Theme.Neutral
            )
    }
        :: (if request.clashes > 0 then
                [ { text = Copy.clashTag l, tone = Just Theme.Danger } ]

            else
                []
           )


{-| Another request is open: nothing typed for the one before stays.
-}
openRequest : Context -> Model -> ( Model, Cmd Msg, List Out )
openRequest ctx model =
    openDay ctx { model | panel = Buttons, reason = "", missing = False, rooms = Remote.NotAsked, other = Select.clear model.other }


openDay : Context -> Model -> ( Model, Cmd Msg, List Out )
openDay ctx model =
    case selected model of
        Just request ->
            let
                day =
                    { room = request.roomId, date = dateOf ctx request }
            in
            ( { model
                | day = Just day
                , board =
                    if model.day == Just day then
                        Remote.refresh model.board

                    else
                        Remote.Loading
                , grid = TimeGrid.showDate day.date model.grid
              }
            , Board.roomDay { room = day.room, date = day.date, zone = ctx.zoneName } (GotDay day)
            , []
            )

        Nothing ->
            ( { model | day = Nothing, board = Remote.NotAsked }, Cmd.none, [] )


dateOf : Context -> Request -> Date
dateOf ctx request =
    Date.fromPosix ctx.zone (Time.millisToPosix request.startMs)


timeOf : Context -> Request -> String
timeOf ctx request =
    Format.dateTime (Context.locale ctx) ctx.zone (Time.millisToPosix request.startMs) ++ " – " ++ Format.time ctx.zone (Time.millisToPosix request.endMs)



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Copy.requests l), PageHeader.subtitle (Copy.requestsHelp l) ]
        , Card.view [ Card.id queueCardId ]
            [ case model.items of
                Remote.Loaded [] ->
                    EmptyState.view
                        [ EmptyState.settings ctx.settings
                        , EmptyState.icon Icon.check
                        , EmptyState.title (Copy.queueEmpty l)
                        , EmptyState.description (Copy.queueEmptyHelp l)
                        ]

                _ ->
                    queueView ctx model
            ]
        ]


queueView : Context -> Model -> Html Msg
queueView ctx model =
    let
        l =
            Context.locale ctx
    in
    WorkQueue.view QueueMsg
        ([ WorkQueue.settings ctx.settings
         , WorkQueue.searchable
         , WorkQueue.onRetry Retry
         , WorkQueue.meta (facts ctx)
         ]
            ++ (if List.length (rows model) < model.total then
                    [ WorkQueue.onLoadMore LoadMore, WorkQueue.loadingMore model.loadingMore, WorkQueue.totalCount model.total ]

                else
                    []
               )
        )
        { label = Copy.queueLabel l
        , items = model.items
        , ids = Ids.string
        , id = keyOf
        , title = .title
        , summary = summary ctx
        , detail = detail ctx model
        }
        model.queue


detail : Context -> Model -> Request -> Html Msg
detail ctx model request =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.heading request.title
        , DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (List.filterMap identity
                [ Just (DescriptionList.text (Copy.roomLabel l) (request.room ++ ", " ++ request.site))
                , Just (DescriptionList.text (Copy.when l) (timeOf ctx request))
                , if request.recurring then
                    Just (DescriptionList.text (Copy.repeatsLabel l) (Copy.repeats l request.dates))

                  else
                    Nothing
                , Just (DescriptionList.text (Copy.who l) request.organizerName)
                , Just (DescriptionList.text (Copy.people l) (Copy.ofSeats l request.people request.capacity))
                , if request.createdMs > 0 then
                    Just (DescriptionList.text (Copy.asked l) (Format.dateLong l (Date.fromPosix ctx.zone (Time.millisToPosix request.createdMs)) ++ " (" ++ Copy.age l request.ageDays ++ ")"))

                  else
                    Nothing
                ]
            )
        , if request.people > request.capacity then
            warning ctx (Copy.tooSmall l)

          else
            Html.text ""
        , if request.clashes > 0 then
            warning ctx (Copy.clash l)

          else
            Html.text ""
        , decisionForm ctx model
        , dayView ctx model request
        ]


warning : Context -> String -> Html Msg
warning ctx text =
    Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] text


decisionForm : Context -> Model -> Html Msg
decisionForm ctx model =
    let
        l =
            Context.locale ctx

        button attributes msg label =
            Button.view (Button.settings ctx.settings :: Button.onClick msg :: attributes) label

        cancel =
            button [ Button.disabled model.sending ] (Show Detail Buttons) (Copy.cancel l)
    in
    case model.panel of
        Buttons ->
            Layout.row [ Layout.gap 2, Layout.wrap ]
                [ button [ Button.id "request-approve", Button.primary, Button.loading model.sending ] (Approve Detail) (Copy.approve l)
                , button [ Button.id "request-decline", Button.disabled model.sending ] (Show Detail Reason) (Copy.decline l)
                , button [ Button.id "request-move", Button.disabled model.sending ] (Show Detail OtherRoom) (Copy.move l)
                ]

        Reason ->
            Layout.stack [ Layout.gap 3 ]
                [ TextArea.view
                    [ TextArea.id "request-reason"
                    , TextArea.label (Copy.reason l)
                    , TextArea.required
                    , TextArea.rows 2
                    , TextArea.maxLength 500
                    , TextArea.value model.reason
                    , TextArea.onInput ReasonTyped
                    , TextArea.onCtrlEnter Decline
                    , TextArea.settings ctx.settings
                    , TextArea.errorMaybe (needed model (Copy.reasonNeeded l))
                    ]
                , Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ button [ Button.id "request-decline-send", Button.danger, Button.loading model.sending ] Decline (Copy.decline l), cancel ]
                ]

        OtherRoom ->
            Layout.stack [ Layout.gap 3 ]
                [ Select.view OtherMsg
                    [ Select.label (Copy.otherRoom l)
                    , Select.required
                    , Select.remote
                        (Remote.map
                            (List.filter (\r -> r.policy /= "restricted" && Just r.id /= Maybe.map .roomId (selected model))
                                >> List.map (\r -> Select.option r.id r.name |> Select.withDescription (Copy.seats l r.capacity ++ ", " ++ String.join ", " (List.map (Copy.feature l) r.features)))
                            )
                            model.rooms
                        )
                    , Select.onRetry RetryRooms
                    , Select.placeholder
                        (case model.rooms of
                            Remote.Loaded [] ->
                                Copy.noOther l

                            _ ->
                                Copy.roomNeeded l
                        )
                    , Select.errorMaybe (needed model (Copy.roomNeeded l))
                    , Select.settings ctx.settings
                    ]
                    model.other
                , Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ button [ Button.id "request-move-send", Button.primary, Button.loading model.sending ] MoveIt (Copy.approve l), cancel ]
                ]


needed : Model -> String -> Maybe String
needed model text =
    if model.missing then
        Just text

    else
        Nothing


{-| The room's day, read-only, with the request drawn as a proposal.
-}
dayView : Context -> Model -> Request -> Html Msg
dayView ctx model request =
    let
        l =
            Context.locale ctx

        date =
            dateOf ctx request

        toEvent booking =
            let
                o =
                    booking.occurrence

                own =
                    o.calendarId == request.calendarId && o.eventId == request.eventId
            in
            TimeGrid.event (Served.keyInRoom booking.room o)
                { title =
                    -- A request in the queue is known, also when its calendar is not shared with me.
                    rows model
                        |> List.filter (\r -> r.calendarId == o.calendarId && r.eventId == o.eventId)
                        |> List.head
                        |> Maybe.map .title
                        |> Maybe.withDefault o.title
                , when =
                    case ( o.allDay, o.from, o.to ) of
                        ( True, Just from, Just to ) ->
                            TimeGrid.AllDay { from = from, to = to }

                        _ ->
                            TimeGrid.Timed { start = Time.millisToPosix o.startMs, end = Time.millisToPosix o.endMs }
                }
                (if own then
                    [ TimeGrid.pending
                    , TimeGrid.tone
                        (if request.clashes > 0 then
                            Theme.Danger

                         else
                            Theme.Success
                        )
                    ]

                 else if booking.waiting then
                    [ TimeGrid.locked, TimeGrid.tentative, TimeGrid.tone Theme.Warning, TimeGrid.detail (Copy.waiting l) ]

                 else
                    [ TimeGrid.locked, TimeGrid.tone Theme.Neutral ]
                )
    in
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel (Copy.dayOf l request.room (Format.dateLong l date))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string { from = date, to = date } (Remote.map (.bookings >> List.map toEvent) model.board)
        , TimeGrid.readOnly True
        , TimeGrid.maxHeight 360
        , TimeGrid.onRetry RetryDay
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        ]
        model.grid
