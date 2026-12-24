module Page.Inbox exposing (Model, Msg, init, load, quietly, shortcuts, update, view, waiting)

{-| "Meeting invitations" on the invitations page (N15a): a queue of what the person is invited
to, unanswered first, and beside the one being read the person's own day with the invitation
drawn in it, so a clash is seen before the answer. Y, M and N answer and go on to the next.
-}

import Api exposing (Failure)
import Api.Occurrences as Served exposing (Occurrence)
import Api.Replies as Replies exposing (Inbox, Invitation)
import Context exposing (Context, Out(..))
import Copy.Event as EventCopy
import Copy.Replies as Copy
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Alert as Alert
import Klar.BulkBar as BulkBar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toolbar as Toolbar
import Klar.WorkQueue as WorkQueue
import Route
import Set exposing (Set)
import Time
import When
import WriteKey


type alias Model =
    { items : Remote (List Invitation)
    , total : Int
    , waiting : Int
    , page : Int
    , loadingMore : Bool
    , queue : WorkQueue.State
    , picked : Set String
    , note : String
    , day : Maybe Date
    , dayItems : Remote (List Occurrence)
    , grid : TimeGrid.State
    , sending : Bool
    , keys : WriteKey.State
    }


type Msg
    = Got (Result Failure Inbox)
    | GotMore (Result Failure Inbox)
    | LoadMore
    | Retry
    | QueueMsg WorkQueue.Msg
    | GotDay Date (Result Failure Served.Answer)
    | RetryDay
    | GridMsg TimeGrid.Msg
    | NoteTyped String
    | Pick String Bool
    | PickWaiting
    | ClearPicked
    | Reply String
    | ReplyPicked String
    | Replied String (List String) (Result Failure ())


init : Model
init =
    { items = Remote.NotAsked
    , total = 0
    , waiting = 0
    , page = 1
    , loadingMore = False
    , queue = WorkQueue.init "invitation-queue"
    , picked = Set.empty
    , note = ""
    , day = Nothing
    , dayItems = Remote.NotAsked
    , grid = TimeGrid.init "invitation-day" |> TimeGrid.setSpan TimeGrid.day
    , sending = False
    , keys = WriteKey.init "invitations"
    }


{-| How many invitations wait for an answer (the number in the navigation).
-}
waiting : Model -> Int
waiting model =
    model.waiting


{-| Asks for the first page; the rows on screen stay until the answer is here.
-}
load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | items = Remote.refresh model.items, page = 1 }, Replies.list 1 Got )


{-| Others changed something: the first page is read again without dimming it. With more pages on
screen the rows stay as they are until the person asks.
-}
quietly : Model -> ( Model, Cmd Msg )
quietly model =
    ( model
    , if model.page == 1 then
        Replies.list 1 Got

      else
        Cmd.none
    )


{-| The keys of the page: they answer the invitation that is open.
-}
shortcuts : (Msg -> msg) -> Context -> Model -> List (Shortcut.Shortcut msg)
shortcuts toMsg ctx model =
    let
        l =
            Context.locale ctx

        on char response =
            Shortcut.shortcut (Shortcut.char char) (Copy.shortcutGroup l) (Copy.answerNames l response) (toMsg (Reply response))
    in
    if mayReply ctx && Maybe.map Replies.key (selected model) /= Nothing then
        [ on 'y' "accepted", on 'm' "tentative", on 'n' "declined" ]

    else
        []


mayReply : Context -> Bool
mayReply ctx =
    List.member "calendar.write" ctx.permissions


rows : Model -> List Invitation
rows model =
    Remote.withDefault [] model.items


selected : Model -> Maybe Invitation
selected model =
    WorkQueue.selected Ids.string model.queue
        |> Maybe.andThen (\id -> rows model |> List.filter (\i -> Replies.key i == id) |> List.head)


isWaiting : Invitation -> Bool
isWaiting invitation =
    invitation.occurrence.response == "needsAction"


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            let
                items =
                    Remote.settle model.items (result |> Result.map .items |> Result.mapError Api.toProblem)

                counted =
                    case result of
                        Ok inbox ->
                            { model | items = items, total = inbox.total, waiting = inbox.waiting, picked = keep inbox.items model.picked }

                        Err _ ->
                            { model | items = items }
            in
            if Maybe.map Replies.key (selected counted) == Nothing then
                follow ctx model { counted | queue = WorkQueue.setSelected Ids.string (rows counted |> List.head |> Maybe.map Replies.key) counted.queue }

            else
                -- The day may have changed with the list (another answer, a moved meeting).
                openDay ctx counted

        GotMore result ->
            case result of
                Ok inbox ->
                    ( { model | loadingMore = False, page = model.page + 1, total = inbox.total, items = Remote.map (\old -> old ++ List.filter (\i -> not (List.any (\o -> Replies.key o == Replies.key i) old)) inbox.items) model.items }, Cmd.none, [] )

                Err failure ->
                    ( { model | loadingMore = False }, Cmd.none, [ Notify Theme.Danger (reason ctx failure) ] )

        LoadMore ->
            ( { model | loadingMore = True }, Replies.list (model.page + 1) GotMore, [] )

        Retry ->
            load model |> noOuts

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                ( next, dayCmd, outs ) =
                    follow ctx model { model | queue = queue }
            in
            ( next, Cmd.batch [ Cmd.map QueueMsg cmd, dayCmd ], outs )

        GotDay day result ->
            if model.day == Just day then
                ( { model | dayItems = Remote.settle model.dayItems (result |> Result.map .items |> Result.mapError Api.toProblem) }
                , selected model |> Maybe.map (\i -> Cmd.map GridMsg (TimeGrid.reveal (max 0 (minuteOf ctx i.occurrence - 60)) model.grid)) |> Maybe.withDefault Cmd.none
                , []
                )

            else
                ( model, Cmd.none, [] )

        RetryDay ->
            openDay ctx model

        GridMsg inner ->
            TimeGrid.update inner model.grid
                |> Tuple.mapBoth (\grid -> { model | grid = grid }) (Cmd.map GridMsg)
                |> noOuts

        NoteTyped text ->
            ( { model | note = text }, Cmd.none, [] )

        Pick id on ->
            ( { model
                | picked =
                    if on then
                        Set.insert id model.picked

                    else
                        Set.remove id model.picked
              }
            , Cmd.none
            , []
            )

        PickWaiting ->
            ( { model | picked = rows model |> List.filter isWaiting |> List.map Replies.key |> Set.fromList }, Cmd.none, [] )

        ClearPicked ->
            ( { model | picked = Set.empty }, Cmd.none, [] )

        Reply response ->
            case selected model of
                Just invitation ->
                    send ctx response [ Replies.key invitation ] (Replies.respond { calendarId = invitation.occurrence.calendarId, eventId = invitation.occurrence.eventId } { response = response, comment = model.note, at = Nothing }) model

                Nothing ->
                    ( model, Cmd.none, [] )

        ReplyPicked response ->
            let
                chosen =
                    List.filter (\i -> Set.member (Replies.key i) model.picked) (rows model)
            in
            if List.isEmpty chosen then
                ( model, Cmd.none, [] )

            else
                send ctx response (List.map Replies.key chosen) (Replies.respondMany response model.note chosen) model

        Replied response ids (Ok ()) ->
            replied ctx response ids { model | sending = False, keys = WriteKey.confirm model.keys }

        Replied _ _ (Err failure) ->
            ( { model | sending = False }, Cmd.none, [ Notify Theme.Danger (reason ctx failure) ] )


noOuts : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
noOuts ( model, cmd ) =
    ( model, cmd, [] )


reason : Context -> Failure -> String
reason ctx failure =
    if failure.message == "" then
        Copy.answerFailed (Context.locale ctx)

    else
        failure.message


keep : List Invitation -> Set String -> Set String
keep items picked =
    Set.intersect picked (Set.fromList (List.map Replies.key items))


{-| One write at a time: a second press while the first is on its way does nothing.
-}
send : Context -> String -> List String -> { path : String, body : Decode.Value } -> Model -> ( Model, Cmd Msg, List Out )
send ctx response ids request model =
    if model.sending || not (mayReply ctx) then
        ( model, Cmd.none, [] )

    else
        let
            ( keys, key ) =
                WriteKey.for request.path request.body (WriteKey.start (Time.posixToMillis ctx.now) model.keys)
        in
        ( { model | sending = True, keys = keys }
        , Api.call { method = "POST", path = request.path, key = Just key, body = Just request.body } (Decode.succeed ()) (Replied response ids)
        , []
        )


{-| The answer is stored: the row says so, the next unanswered invitation opens, and the shell
loads the lists again.
-}
replied : Context -> String -> List String -> Model -> ( Model, Cmd Msg, List Out )
replied ctx response ids model =
    let
        l =
            Context.locale ctx

        mark invitation =
            if List.member (Replies.key invitation) ids then
                { invitation | occurrence = setResponse response invitation.occurrence, comment = model.note }

            else
                invitation

        items =
            List.map mark (rows model)

        afterThis =
            items |> dropUntil (\i -> List.member (Replies.key i) ids)

        next =
            (afterThis ++ items) |> List.filter isWaiting |> List.head |> Maybe.map Replies.key

        text =
            case List.filter (\i -> List.member (Replies.key i) ids) items of
                [ one ] ->
                    Copy.answered l response one.occurrence.title

                _ ->
                    Copy.many l response (List.length ids)

        answered =
            { model
                | items = Remote.map (List.map mark) model.items
                , note = ""
                , picked = Set.empty
                , queue =
                    case next of
                        Just id ->
                            WorkQueue.setSelected Ids.string (Just id) model.queue

                        Nothing ->
                            model.queue
            }

        ( opened, cmd, _ ) =
            follow ctx model answered
    in
    ( opened, cmd, [ Notify Theme.Success text, Reload ] )


setResponse : String -> Occurrence -> Occurrence
setResponse response occurrence =
    { occurrence | response = response }


dropUntil : (a -> Bool) -> List a -> List a
dropUntil test items =
    case items of
        first :: rest ->
            if test first then
                rest

            else
                dropUntil test rest

        [] ->
            []


{-| Another invitation is open than before: an empty note, and its day.
-}
follow : Context -> Model -> Model -> ( Model, Cmd Msg, List Out )
follow ctx before model =
    if Maybe.map Replies.key (selected before) == Maybe.map Replies.key (selected model) then
        ( model, Cmd.none, [] )

    else
        openDay ctx { model | note = "" }


openDay : Context -> Model -> ( Model, Cmd Msg, List Out )
openDay ctx model =
    case selected model of
        Just invitation ->
            let
                day =
                    When.dayOf ctx invitation.occurrence
            in
            ( { model
                | day = Just day
                , dayItems =
                    if model.day == Just day then
                        Remote.refresh model.dayItems

                    else
                        Remote.Loading
                , grid = TimeGrid.showDate day model.grid
              }
            , Served.range { from = day, to = day, zone = ctx.zoneName, calendars = [ "primary" ], holidays = False } (GotDay day)
            , []
            )

        Nothing ->
            ( { model | day = Nothing, dayItems = Remote.NotAsked }, Cmd.none, [] )


minuteOf : Context -> Occurrence -> Int
minuteOf ctx o =
    if o.allDay then
        9 * 60

    else
        Time.toHour ctx.zone (Time.millisToPosix o.startMs) * 60



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view
        (Card.title (Copy.inboxTitle l)
            :: (if mayReply ctx then
                    [ Card.subtitle (Copy.inboxHelp l) ]

                else
                    []
               )
        )
        [ case model.items of
            Remote.Loaded [] ->
                EmptyState.view
                    [ EmptyState.settings ctx.settings
                    , EmptyState.icon Icon.mail
                    , EmptyState.title (Copy.empty l)
                    , EmptyState.description (Copy.emptyHelp l)
                    ]

            _ ->
                Layout.stack [ Layout.gap 3 ]
                    [ if mayReply ctx then
                        bulk ctx model

                      else if List.isEmpty ctx.permissions then
                        -- the session has not said yet what this person may do
                        Html.text ""

                      else
                        Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings ctx.settings ] (Copy.mayNot l)
                    , queueView ctx model
                    ]
        ]


bulk : Context -> Model -> Html Msg
bulk ctx model =
    let
        l =
            Context.locale ctx
    in
    BulkBar.view [ BulkBar.id "invitations-bulk", BulkBar.itemName (Copy.itemNames l), BulkBar.settings ctx.settings ]
        { toolbar =
            Toolbar.view [ Toolbar.ariaLabel (Copy.inboxTitle l) ]
                [ Button.view
                    [ Button.id "invitations-select"
                    , Button.settings ctx.settings
                    , Button.disabled (not (List.any isWaiting (rows model)))
                    , Button.onClick PickWaiting
                    ]
                    (Copy.selectWaiting l)
                ]
        , selected = Set.size model.picked
        , onClear = ClearPicked
        }
        (List.map
            (\response ->
                Button.view [ Button.id ("invitations-all-" ++ response), Button.settings ctx.settings, Button.loading model.sending, Button.onClick (ReplyPicked response) ]
                    (Copy.answerNames l response)
            )
            Replies.answers
        )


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
         , WorkQueue.meta (facts l model)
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
        , id = Replies.key
        , title = \i -> i.occurrence.title
        , summary = \i -> When.range ctx i.occurrence ++ " · " ++ i.organizerName
        , detail = detail ctx model
        }
        model.queue


facts : Locale -> Model -> Invitation -> List { text : String, tone : Maybe Theme.Tone }
facts l model invitation =
    List.filterMap identity
        [ if Set.member (Replies.key invitation) model.picked then
            Just { text = Copy.picked l, tone = Just Theme.Info }

          else
            Nothing
        , if invitation.clashes > 0 then
            Just { text = Copy.clash l, tone = Just Theme.Danger }

          else
            Nothing
        , Just
            { text = Copy.answerNames l invitation.occurrence.response
            , tone =
                Just
                    (case invitation.occurrence.response of
                        "accepted" ->
                            Theme.Success

                        "declined" ->
                            Theme.Neutral

                        "tentative" ->
                            Theme.Info

                        _ ->
                            Theme.Warning
                    )
            }
        ]


detail : Context -> Model -> Invitation -> Html Msg
detail ctx model invitation =
    let
        l =
            Context.locale ctx

        o =
            invitation.occurrence
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap, Layout.justifyBetween, Layout.alignCenter ]
            [ Text.heading o.title
            , Button.view
                [ Button.small
                , Button.ghost
                , Button.icon Icon.externalLink
                , Button.settings ctx.settings
                , Button.href (Link.internal (Route.href (Route.EventDetail { calendarId = o.calendarId, eventId = o.eventId, at = Just o.startMs })))
                ]
                (Copy.openPage l)
            ]
        , DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (List.filterMap identity
                [ Just (DescriptionList.text (EventCopy.when l) (When.range ctx o))
                , Just (DescriptionList.text (Copy.organiser l) invitation.organizerName)
                , if List.isEmpty invitation.rooms then
                    Nothing

                  else
                    Just (DescriptionList.text (Copy.room l) (String.join ", " invitation.rooms))
                , if o.location == "" then
                    Nothing

                  else
                    Just (DescriptionList.text (EventCopy.place l) o.location)
                , Just (DescriptionList.text (Copy.yourReply l) (Copy.answerNames l o.response))
                , if invitation.comment == "" then
                    Nothing

                  else
                    Just (DescriptionList.text (Copy.note l) invitation.comment)
                ]
            )
        , if invitation.description == "" then
            Html.text ""

          else
            Markdown.view [ Markdown.settings ctx.settings ] invitation.description
        , if invitation.clashes > 0 then
            Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Copy.clashes l invitation.clashes)

          else
            Html.text ""
        , if mayReply ctx then
            answerForm ctx model invitation

          else
            Html.text ""
        , dayView ctx model invitation
        ]


answerForm : Context -> Model -> Invitation -> Html Msg
answerForm ctx model invitation =
    let
        l =
            Context.locale ctx

        id =
            Replies.key invitation
    in
    Layout.stack [ Layout.gap 3 ]
        [ TextArea.view
            [ TextArea.id "invitation-note"
            , TextArea.label (Copy.noteLabel l)
            , TextArea.optionalText (Copy.addNote l)
            , TextArea.hint (Copy.noteHint l)
            , TextArea.rows 2
            , TextArea.maxLength 500
            , TextArea.value model.note
            , TextArea.onInput NoteTyped
            , TextArea.settings ctx.settings
            ]
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\response ->
                    Button.view
                        ([ Button.id ("invitation-" ++ response), Button.settings ctx.settings, Button.loading model.sending, Button.onClick (Reply response) ]
                            ++ (if response == "accepted" then
                                    [ Button.primary ]

                                else
                                    []
                               )
                        )
                        (Copy.answerNames l response)
                )
                Replies.answers
                ++ [ -- KLAR GAP: a WorkQueue row takes no checkbox, so several are chosen from the detail pane.
                     Checkbox.view [ Checkbox.id "invitation-pick", Checkbox.label (Copy.pick l), Checkbox.checked (Set.member id model.picked), Checkbox.onCheck (Pick id) ]
                   ]
            )
        ]


{-| The person's own day, read-only, with the invitation drawn as a proposal in it.
-}
dayView : Context -> Model -> Invitation -> Html Msg
dayView ctx model invitation =
    let
        l =
            Context.locale ctx

        day =
            When.dayOf ctx invitation.occurrence

        toEvent o =
            let
                own =
                    o.calendarId == invitation.occurrence.calendarId && o.eventId == invitation.occurrence.eventId
            in
            TimeGrid.event (Served.key o)
                { title = o.title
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
                        (if invitation.clashes > 0 then
                            Theme.Danger

                         else
                            Theme.Success
                        )
                    ]

                 else
                    [ TimeGrid.locked, TimeGrid.tone Theme.Neutral ]
                )

        shown =
            Remote.map (List.filter (\o -> o.response /= "declined" || o.eventId == invitation.occurrence.eventId) >> List.map toEvent) model.dayItems
    in
    TimeGrid.view GridMsg
        [ TimeGrid.ariaLabel (Copy.dayLabel l (Format.dateLong l day))
        , TimeGrid.settings ctx.settings
        , TimeGrid.remote Ids.string { from = day, to = day } shown
        , TimeGrid.readOnly True
        , TimeGrid.maxHeight 360
        , TimeGrid.onRetry RetryDay
        , TimeGrid.workingHours [ { days = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ], from = 8 * 60, to = 17 * 60 } ]
        ]
        model.grid
