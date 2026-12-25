module Page.Inbox exposing (Model, Msg, init, load, quietly, shortcuts, update, view, waiting)

{-| "Meeting invitations" on the invitations page (N15a): a queue of what the person is invited
to, unanswered first, and beside the one being read the person's own day with the invitation
drawn in it, so a clash is seen before the answer. Y, M and N answer and go on to the next.
-}

import Api exposing (Failure)
import Api.Delegates exposing (Person)
import Api.Occurrences as Served exposing (Occurrence)
import Api.Replies as Replies exposing (Inbox, Invitation)
import Context exposing (Context, Out(..))
import Copy.Delegates as DelegatesCopy
import Copy.Event as EventCopy
import Copy.Replies as Copy
import Html exposing (Html)
import Json.Decode as Decode
import Klar
import Klar.Alert as Alert
import Klar.BulkBar as BulkBar
import Klar.Button as Button
import Klar.Card as Card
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
import Klar.Select as Select
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toolbar as Toolbar
import Klar.WorkQueue as WorkQueue
import Page.Inbox.Parts as Parts
import Route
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
    , note : String
    , day : Maybe Date
    , dayItems : Remote (List Occurrence)
    , grid : TimeGrid.State
    , sending : Bool
    , keys : WriteKey.State
    , whose : Select.State String
    , actsFor : List Person
    }


{-| `Got` and `GotMore` say whose invitations were asked for: a delegate looks at another person's too.
-}
type Msg
    = Got String (Result Failure Inbox)
    | GotMore String (Result Failure Inbox)
    | WhoseMsg (Select.Msg String)
    | LoadMore
    | Retry
    | QueueMsg WorkQueue.Msg
    | GotDay Date (Result Failure Served.Answer)
    | RetryDay
    | GridMsg TimeGrid.Msg
    | NoteTyped String
    | PickWaiting
    | ClearPicked
    | Focused
    | Reply From String
    | ReplyPicked String
    | Replied From String (List String) (Result Failure ())


{-| Where an answer was given, which decides where the focus goes on: a key goes on from the row of the
next invitation, a button in the detail from its detail (which is what a phone shows).
-}
type From
    = Row
    | Detail


init : Model
init =
    { items = Remote.NotAsked
    , total = 0
    , waiting = 0
    , page = 1
    , loadingMore = False
    , queue = WorkQueue.init "invitation-queue"
    , note = ""
    , day = Nothing
    , dayItems = Remote.NotAsked
    , grid = TimeGrid.init "invitation-day" |> TimeGrid.setSpan TimeGrid.day
    , sending = False
    , keys = WriteKey.init "invitations"
    , whose = Select.init "invitations-whose" |> Select.setValue (Just "")
    , actsFor = []
    }


{-| The address of the person whose invitations are shown; empty for the person's own.
-}
person : Model -> String
person model =
    Select.value model.whose |> Maybe.withDefault ""


{-| The name of that person when it is somebody else.
-}
other : Model -> Maybe String
other model =
    model.actsFor |> List.filter (\p -> p.email == person model) |> List.head |> Maybe.map .name


{-| The first page of what is shown, and the person's own number when that is somebody else's.
-}
ask : Model -> Cmd Msg
ask model =
    if person model == "" then
        Replies.list "" 1 (Got "")

    else
        Cmd.batch [ Replies.list (person model) 1 (Got (person model)), Replies.list "" 1 (Got "") ]


{-| How many invitations wait for an answer (the number in the navigation).
-}
waiting : Model -> Int
waiting model =
    model.waiting


{-| Asks for the first page; the rows on screen stay until the answer is here.
-}
load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | items = Remote.refresh model.items, page = 1 }, ask model )


{-| Others changed something: the first page is read again without dimming it. With more pages on
screen the rows stay as they are until the person asks.
-}
quietly : Model -> ( Model, Cmd Msg )
quietly model =
    ( model
    , if model.page == 1 then
        ask model

      else if person model /= "" then
        Replies.list "" 1 (Got "")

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
            Shortcut.shortcut (Shortcut.char char) (Copy.shortcutGroup l) (Copy.answerNames l response) (toMsg (Reply Row response))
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
        Got whose result ->
            if whose /= person model then
                ownOrLate whose result model

            else
                got ctx result model

        GotMore whose result ->
            if whose /= person model then
                ( model, Cmd.none, [] )

            else
                gotMore ctx result model

        WhoseMsg inner ->
            let
                ( whose, cmd ) =
                    Select.update inner model.whose

                next =
                    { model | whose = whose }
            in
            if person next == person model then
                ( next, Cmd.map WhoseMsg cmd, [] )

            else
                -- Another person's list: nothing of the first one stays on the screen.
                let
                    fresh =
                        { init | whose = whose, actsFor = model.actsFor, waiting = model.waiting, keys = model.keys, items = Remote.Loading }
                in
                ( fresh, Cmd.batch [ Cmd.map WhoseMsg cmd, ask fresh ], [] )

        LoadMore ->
            ( { model | loadingMore = True }, Replies.list (person model) (model.page + 1) (GotMore (person model)), [] )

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

        PickWaiting ->
            ( pick (rows model |> List.filter isWaiting |> List.map Replies.key) model, Cmd.none, [] )

        ClearPicked ->
            -- The bar goes away with the button that was pressed.
            ( pick [] model, Klar.focus "invitations-bulk" Focused, [] )

        Focused ->
            ( model, Cmd.none, [] )

        Reply from response ->
            case selected model of
                Just invitation ->
                    send ctx from response [ Replies.key invitation ] (Replies.respond (person model) { calendarId = invitation.occurrence.calendarId, eventId = invitation.occurrence.eventId } { response = response, comment = model.note, at = Nothing }) model

                Nothing ->
                    ( model, Cmd.none, [] )

        ReplyPicked response ->
            let
                ids =
                    picked model

                chosen =
                    List.filter (\i -> List.member (Replies.key i) ids) (rows model)
            in
            if List.isEmpty chosen then
                ( model, Cmd.none, [] )

            else
                send ctx Row response ids (Replies.respondMany (person model) response model.note chosen) model

        Replied from response ids (Ok ()) ->
            replied ctx from response ids { model | sending = False, keys = WriteKey.confirm model.keys }

        Replied _ _ _ (Err failure) ->
            ( { model | sending = False }, Cmd.none, [ Notify Theme.Danger (reason ctx failure) ] )


{-| An answer about the person's own invitations while somebody else's are shown says how many wait; any
other one comes too late.
-}
ownOrLate : String -> Result Failure Inbox -> Model -> ( Model, Cmd Msg, List Out )
ownOrLate whose result model =
    case ( whose, result ) of
        ( "", Ok inbox ) ->
            if List.any (\p -> p.email == person model) inbox.actsFor then
                ( { model | waiting = inbox.waiting, actsFor = inbox.actsFor }, Cmd.none, [] )

            else
                -- The delegation has ended: back to the own ones.
                let
                    fresh =
                        { init | waiting = inbox.waiting, actsFor = inbox.actsFor, keys = model.keys }
                in
                load fresh |> noOuts

        _ ->
            ( model, Cmd.none, [] )


got : Context -> Result Failure Inbox -> Model -> ( Model, Cmd Msg, List Out )
got ctx result model =
    let
        items =
            Remote.settle model.items (result |> Result.map .items |> Result.mapError Api.toProblem)

        counted =
            case result of
                Ok inbox ->
                    { model | items = items, total = inbox.total, waiting = ownWaiting inbox model, actsFor = inbox.actsFor }

                Err _ ->
                    { model | items = items }
    in
    if Maybe.map Replies.key (selected counted) == Nothing then
        follow ctx model { counted | queue = WorkQueue.setSelected Ids.string (rows counted |> List.head |> Maybe.map Replies.key) counted.queue }

    else
        -- The day may have changed with the list (another answer, a moved meeting).
        openDay ctx counted


{-| The number in the navigation stays the person's own.
-}
ownWaiting : Inbox -> Model -> Int
ownWaiting inbox model =
    if person model == "" then
        inbox.waiting

    else
        model.waiting


gotMore : Context -> Result Failure Inbox -> Model -> ( Model, Cmd Msg, List Out )
gotMore ctx result model =
    case result of
        Ok inbox ->
            ( { model | loadingMore = False, page = model.page + 1, total = inbox.total, items = Remote.map (\old -> old ++ List.filter (\i -> not (List.any (\o -> Replies.key o == Replies.key i) old)) inbox.items) model.items }, Cmd.none, [] )

        Err failure ->
            ( { model | loadingMore = False }, Cmd.none, [ Notify Theme.Danger (reason ctx failure) ] )


noOuts : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
noOuts ( model, cmd ) =
    ( model, cmd, [] )


reason : Context -> Failure -> String
reason ctx failure =
    if failure.message == "" then
        Copy.answerFailed (Context.locale ctx)

    else
        failure.message


{-| The invitations that are answered together: the checked rows of the queue.
-}
picked : Model -> List String
picked model =
    WorkQueue.checkedIds Ids.string (List.map Replies.key (rows model)) model.queue


pick : List String -> Model -> Model
pick ids model =
    { model | queue = WorkQueue.setCheckedIds Ids.string ids model.queue }


{-| One write at a time: a second press while the first is on its way does nothing.
-}
send : Context -> From -> String -> List String -> { path : String, body : Decode.Value } -> Model -> ( Model, Cmd Msg, List Out )
send ctx from response ids request model =
    if model.sending || not (mayReply ctx) then
        ( model, Cmd.none, [] )

    else
        let
            ( keys, key ) =
                WriteKey.for request.path request.body (WriteKey.start (Time.posixToMillis ctx.now) model.keys)
        in
        ( { model | sending = True, keys = keys }
        , Api.call { method = "POST", path = request.path, key = Just key, body = Just request.body } (Decode.succeed ()) (Replied from response ids)
        , []
        )


{-| The answer is stored: the row says so, the next unanswered invitation opens, and the shell
loads the lists again.
-}
replied : Context -> From -> String -> List String -> Model -> ( Model, Cmd Msg, List Out )
replied ctx from response ids model =
    let
        l =
            Context.locale ctx

        mark invitation =
            if List.member (Replies.key invitation) ids then
                { invitation | occurrence = Parts.setResponse response invitation.occurrence, comment = model.note }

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
                    Copy.answered l (other model) response one.occurrence.title

                _ ->
                    Copy.many l (other model) response (List.length ids)

        cleared =
            WorkQueue.setCheckedIds Ids.string [] model.queue

        answered =
            { model
                | items = Remote.map (List.map mark) model.items
                , note = ""
                , queue =
                    case next of
                        Just id ->
                            WorkQueue.setSelected Ids.string (Just id) cleared

                        Nothing ->
                            cleared
            }

        ( opened, cmd, _ ) =
            follow ctx model answered

        focus =
            case from of
                Row ->
                    WorkQueue.focusSelected opened.queue

                Detail ->
                    WorkQueue.focusDetail opened.queue
    in
    ( opened, Cmd.batch [ cmd, Cmd.map QueueMsg focus ], [ Notify Theme.Success text, Reload ] )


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
            , if person model == "" then
                Served.range { from = day, to = day, zone = ctx.zoneName, calendars = [ "primary" ], holidays = False } (GotDay day)

              else
                Served.rangeFor (person model) { from = day, to = day, zone = ctx.zoneName } (GotDay day)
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
                    [ Card.subtitle (other model |> Maybe.map (\name -> DelegatesCopy.inboxHelp name l) |> Maybe.withDefault (Copy.inboxHelp l)) ]

                else
                    []
               )
        )
        [ Layout.stack [ Layout.gap 4 ] [ whoseView ctx model, content ctx model ] ]


{-| Only a delegate has a choice.
-}
whoseView : Context -> Model -> Html Msg
whoseView ctx model =
    let
        l =
            Context.locale ctx
    in
    if List.isEmpty model.actsFor then
        Html.text ""

    else
        Layout.row []
            [ Select.view WhoseMsg
                [ Select.label (DelegatesCopy.whose l)
                , Select.options (Select.option "" (DelegatesCopy.myOwn l) :: List.map (\p -> Select.option p.email p.name) model.actsFor)
                , Select.settings ctx.settings
                ]
                model.whose
            ]


content : Context -> Model -> Html Msg
content ctx model =
    let
        l =
            Context.locale ctx
    in
    case model.items of
        Remote.Loaded [] ->
            EmptyState.view
                [ EmptyState.settings ctx.settings
                , EmptyState.icon Icon.mail
                , EmptyState.title (Copy.empty l (other model))
                , EmptyState.description (Copy.emptyHelp l (other model))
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
        , selected = List.length (picked model)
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
         , WorkQueue.meta (Parts.facts l)
         ]
            ++ (if mayReply ctx then
                    [ WorkQueue.selectable ]

                else
                    []
               )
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
            , if other model /= Nothing then
                -- The event page is the caller's own view; as a delegate there may be none.
                Html.text ""

              else
                Button.view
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
                , Just (DescriptionList.text (Copy.yourReply l (other model)) (Copy.answerNames l o.response))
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
            Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Copy.clashes l (other model) invitation.clashes)

          else
            Html.text ""
        , if mayReply ctx then
            answerForm ctx model

          else
            Html.text ""
        , Parts.dayView { grid = GridMsg, retry = RetryDay } ctx { other = other model, dayItems = model.dayItems, grid = model.grid } invitation
        ]


answerForm : Context -> Model -> Html Msg
answerForm ctx model =
    let
        l =
            Context.locale ctx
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
                        ([ Button.id ("invitation-" ++ response), Button.settings ctx.settings, Button.loading model.sending, Button.onClick (Reply Detail response) ]
                            ++ (if response == "accepted" then
                                    [ Button.primary ]

                                else
                                    []
                               )
                        )
                        (Copy.answerNames l response)
                )
                Replies.answers
            )
        ]
