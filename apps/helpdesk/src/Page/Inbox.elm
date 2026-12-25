module Page.Inbox exposing (Before, Msg(..), State, badges, beforeOf, changed, init, needsReply, open, overlays, pins, refresh, update, view)

{-| The inbox (screen 3, F2): five views as tabs with counts, a `WorkQueue` ordered by
the next due time, and the selected ticket in the detail pane (the ticket page's
conversation, reply box and properties, drawn by `Page.Ticket.pane` from Main's ticket
state). The selected ticket is in the address (`?t=`). A saved view of the ticket list can be pinned (`/views`): it follows as a tab
and is worked with the same keys. The keys are declared in `Keys`
and arrive here as messages. After an action the next ticket is selected and a toast
names what happened, with Undo for status and assignee changes.
-}

import Api
import Api.Inbox as Inbox
import Api.Tickets as Api
import Browser.Dom as Dom
import Context exposing (Context, Out(..))
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Toast as Toast
import Klar.WorkQueue as WorkQueue
import Page.Inbox.Row as Row
import Route exposing (Route(..))
import Route.Inbox
import Task
import Time
import Url.Builder as Builder


type alias State =
    { view : String
    , queue : WorkQueue.State
    , tabs : Tabs.State String
    , items : Remote (List Inbox.Item)
    , total : Int
    , page : Int
    , loadingMore : Bool
    , counts : Dict String Int
    , saved : List Inbox.Saved
    , toasts : Toast.State Msg
    , writes : Int
    , busy : Bool
    }


type alias Before =
    Row.Before


type Msg
    = QueueMsg WorkQueue.Msg
    | TabsMsg (Tabs.Msg String)
    | Got String Int (Result Api.Failure (Api.Page Inbox.Item))
    | GotCounts (Result Api.Failure (Dict String Int))
    | GotSaved (Result Api.Failure (List Inbox.Saved))
    | LoadMore
    | Retry
    | Move Int
    | Assign
    | Unassign
    | Pending
    | Solve
    | Snooze
    | TakeNext
    | Took (Result Api.Failure Inbox.Took)
    | Changed Before (Result Api.Failure Api.Detail)
    | Undo Int Api.Ticket Before
    | Undone (Result Api.Failure Api.Detail)
    | ToastMsg Toast.Msg
    | Focused
    | FocusQueue
    | Reply Bool
    | Measured Bool (Result Dom.Error Dom.Element)


{-| The saved views I pinned, with their counts, for the tabs and the navigation.
-}
pins : State -> List { key : String, name : String, count : Int }
pins state =
    state.saved
        |> List.filter .pinned
        |> List.map (\v -> { key = v.key, name = v.name, count = countOf v.key state })


countOf : String -> State -> Int
countOf key state =
    Dict.get ("inbox." ++ key) state.counts |> Maybe.withDefault 0


{-| The keys of the tabs: the built-in views, the pinned ones, and an open view that is
neither (a link to a view that is not pinned).
-}
tabKeys : State -> List String
tabKeys state =
    let
        fixed =
            Route.Inbox.views ++ List.map .key (pins state)
    in
    if List.member state.view fixed then
        fixed

    else
        fixed ++ [ state.view ]


{-| How many tickets wait for my reply, for the navigation.
-}
needsReply : State -> Int
needsReply state =
    countOf "needsReply" state


viewName : Locale -> State -> String -> String
viewName l state key =
    case key of
        "mine" ->
            Copy.p l "Mine" "Mine"

        "unassigned" ->
            Copy.p l "Ikke tildelt" "Unassigned"

        "breaching" ->
            Copy.p l "Snart brudd" "Breaching soon"

        "snoozed" ->
            Copy.p l "Utsatt" "Snoozed"

        "needsReply" ->
            Copy.p l "Trenger svar" "Needs reply"

        _ ->
            state.saved
                |> List.filter (\v -> v.key == key)
                |> List.head
                |> Maybe.map .name
                |> Maybe.withDefault (Copy.p l "Lagret visning" "Saved view")


queueId : String
queueId =
    "inbox-queue"


init : State
init =
    { view = "needsReply"
    , queue = WorkQueue.init queueId
    , tabs = Tabs.init "inbox-tabs" "needsReply"
    , items = Remote.NotAsked
    , total = 0
    , page = 1
    , loadingMore = False
    , counts = Dict.empty
    , saved = []
    , toasts = Toast.init "inbox-toasts"
    , writes = 0
    , busy = False
    }


{-| The route changed to the inbox. A change of the selected ticket alone (the address
follows the selection) asks for nothing.
-}
open : Locale -> String -> Maybe Int -> State -> ( State, Cmd Msg )
open l viewKey wanted state =
    let
        selection =
            WorkQueue.setSelected Ids.int wanted state.queue
    in
    if viewKey == state.view && Remote.toMaybe state.items /= Nothing then
        ( { state | queue = selection }, Cmd.none )

    else
        ( { state
            | view = viewKey
            , tabs = Tabs.setActive viewKey state.tabs
            , queue = selection
            , items =
                if viewKey == state.view then
                    Remote.refresh state.items

                else
                    Remote.Loading
            , page = 1
          }
        , Cmd.batch [ fetch l viewKey 1, badges l ]
        )


{-| The live refresh: the loaded pages are asked again; rows stay until the answer comes,
and the queue reports a selected ticket that left the view.
-}
refresh : Locale -> State -> ( State, Cmd Msg )
refresh l state =
    ( { state | items = Remote.refresh state.items }
    , Cmd.batch [ fetchPages l state.view state.page, fetchCounts l ]
    )


pageSize : Int
pageSize =
    30


fetch : Locale -> String -> Int -> Cmd Msg
fetch l viewKey page =
    Api.get l
        (Builder.absolute [ "api", "inbox" ] [ Builder.string "view" viewKey, Builder.int "page" page, Builder.int "pageSize" pageSize ])
        (Api.page Inbox.item)
        (Got viewKey page)


{-| A refresh asks for everything loaded so far in one page.
-}
fetchPages : Locale -> String -> Int -> Cmd Msg
fetchPages l viewKey pages =
    Api.get l
        (Builder.absolute [ "api", "inbox" ] [ Builder.string "view" viewKey, Builder.int "pageSize" (min 200 (pageSize * pages)) ])
        (Api.page Inbox.item)
        (Got viewKey 0)


fetchCounts : Locale -> Cmd Msg
fetchCounts l =
    Api.get l "/api/counts" Inbox.counts GotCounts


{-| What the navigation shows of the inbox: the counts and the pinned views.
-}
badges : Locale -> Cmd Msg
badges l =
    Cmd.batch [ fetchCounts l, Api.get l "/api/views" Inbox.saved GotSaved ]


loaded : State -> List Inbox.Item
loaded state =
    Remote.toMaybe state.items |> Maybe.withDefault []


selectedItem : State -> Maybe Inbox.Item
selectedItem state =
    WorkQueue.selected Ids.int state.queue
        |> Maybe.andThen (\id -> loaded state |> List.filter (\i -> i.ticket.id == id) |> List.head)


address : State -> Maybe Int -> Maybe Out
address state id =
    Just (Address (Inbox state.view id))


{-| The row of the selected ticket (a narrow queue shows its list again), or the queue.
-}
focusQueue : WorkQueue.State -> Cmd Msg
focusQueue queue =
    if WorkQueue.selected Ids.int queue == Nothing then
        Task.attempt (\_ -> Focused) (Dom.focus queueId)

    else
        Cmd.map QueueMsg (WorkQueue.focusSelected queue)



-- UPDATE


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        me =
            context.user.id
    in
    case msg of
        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner state.queue

                now =
                    WorkQueue.selected Ids.int queue
            in
            ( { state | queue = queue }
            , Cmd.map QueueMsg cmd
            , if now /= WorkQueue.selected Ids.int state.queue then
                address state now

              else
                Nothing
            )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }
            , Cmd.map TabsMsg cmd
            , if Tabs.active tabs /= state.view then
                Just (Address (Inbox (Tabs.active tabs) Nothing))

              else
                Nothing
            )

        Got viewKey page result ->
            if viewKey /= state.view then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        let
                            items =
                                if page > 1 then
                                    loaded state ++ answer.items

                                else
                                    answer.items
                        in
                        ( { state
                            | items = Remote.settle state.items (Ok items)
                            , total = answer.total
                            , page = max state.page page
                            , loadingMore = False
                          }
                        , Cmd.none
                        , Nothing
                        )

                    Err error ->
                        if Api.expired error then
                            ( state, Cmd.none, Just SessionEnded )

                        else
                            ( { state | items = Remote.settle state.items (Err error.problem), loadingMore = False }, Cmd.none, Nothing )

        GotCounts (Ok counts) ->
            ( { state | counts = counts }, Cmd.none, Nothing )

        GotCounts (Err _) ->
            ( state, Cmd.none, Nothing )

        GotSaved (Ok saved) ->
            ( { state | saved = saved }, Cmd.none, Nothing )

        GotSaved (Err _) ->
            ( state, Cmd.none, Nothing )

        LoadMore ->
            if state.loadingMore then
                ( state, Cmd.none, Nothing )

            else
                ( { state | loadingMore = True }, fetch l state.view (state.page + 1), Nothing )

        Retry ->
            ( { state | items = Remote.refresh state.items }, Cmd.batch [ fetch l state.view 1, fetchCounts l ], Nothing )

        Move delta ->
            let
                ids =
                    List.map (.ticket >> .id) (loaded state)

                current =
                    WorkQueue.selected Ids.int state.queue

                index =
                    current |> Maybe.andThen (\id -> indexOf id ids)

                target =
                    case index of
                        Just i ->
                            List.head (List.drop (clamp 0 (List.length ids - 1) (i + delta)) ids)

                        Nothing ->
                            List.head ids
            in
            if target == current || target == Nothing then
                ( state, Cmd.none, Nothing )

            else
                ( { state | queue = WorkQueue.setSelected Ids.int target state.queue }, Cmd.none, address state target )

        Assign ->
            withSelected state (\t -> write context state t { status = t.status, assigneeId = Just me, waitingOn = "" })

        Unassign ->
            withSelected state (\t -> write context state t { status = t.status, assigneeId = Nothing, waitingOn = "" })

        Pending ->
            withSelected state (\t -> write context state t { status = "pending", assigneeId = t.assigneeId, waitingOn = "customer" })

        Solve ->
            withSelected state (\t -> write context state t { status = "solved", assigneeId = t.assigneeId, waitingOn = "" })

        Snooze ->
            withSelected state
                (\t ->
                    let
                        until =
                            Time.posixToMillis (Maybe.withDefault (Time.millisToPosix 0) (Settings.now context.settings)) + 24 * 3600 * 1000

                        ( key, keyed ) =
                            freshKey context state
                    in
                    ( { keyed | busy = True }
                    , Api.write l "POST" key ("/api/tickets/" ++ String.fromInt t.id ++ "/snooze") (E.object [ ( "snoozedUntilAt", E.int until ) ]) Api.detail (Changed (snoozing (beforeOf t)))
                    , Nothing
                    )
                )

        TakeNext ->
            let
                ( key, keyed ) =
                    freshKey context state
            in
            ( { keyed | busy = True }, Api.write l "POST" key "/api/inbox/next" (E.object []) Inbox.took Took, Nothing )

        Took (Ok (Just ticket)) ->
            toast Theme.Success
                (Copy.p l ("Sak #" ++ String.fromInt ticket.id ++ " er din nå.") ("Ticket #" ++ String.fromInt ticket.id ++ " is yours now."))
                Nothing
                { state | busy = False }
                |> withOut (Just (Address (Inbox "mine" (Just ticket.id))))

        Took (Ok Nothing) ->
            toast Theme.Info (Copy.p l "Ingen saker å ta i køene dine." "Nothing to take in your queues.") Nothing { state | busy = False }

        Took (Err error) ->
            failed error { state | busy = False }

        Changed before (Ok detail) ->
            changed context before detail { state | busy = False }

        Changed _ (Err error) ->
            failed error { state | busy = False }

        Undo id ticket before ->
            let
                ( key, keyed ) =
                    freshKey context state
            in
            if ticket.id /= id then
                ( state, Cmd.none, Nothing )

            else if ticket.status /= before.status || ticket.assigneeId /= before.assigneeId then
                ( keyed, Api.write l "PUT" key ("/api/tickets/" ++ String.fromInt id) (body ticket before) Api.detail Undone, Nothing )

            else
                -- a snooze: clear it
                ( keyed, Api.write l "POST" key ("/api/tickets/" ++ String.fromInt id ++ "/snooze") (E.object [ ( "snoozedUntilAt", E.null ) ]) Api.detail Undone, Nothing )

        Undone (Ok detail) ->
            let
                ( next, cmd ) =
                    refresh l state
            in
            ( next, cmd, address next (Just detail.ticket.id) )

        Undone (Err error) ->
            failed error state

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Nothing )

        Focused ->
            ( state, Cmd.none, Nothing )

        FocusQueue ->
            ( state, focusQueue state.queue, Nothing )

        Reply internal ->
            ( state, Task.attempt (Measured internal) (Dom.getElement queueId), Nothing )

        Measured internal result ->
            -- A queue of at most 640 px shows its list or the ticket: the reply box is in the ticket.
            if WorkQueue.selected Ids.int state.queue == Nothing then
                ( state, Cmd.none, Nothing )

            else
                ( state
                , if (Result.map (.element >> .width) result |> Result.withDefault 1000) <= 640 then
                    Cmd.map QueueMsg (WorkQueue.focusDetail state.queue)

                  else
                    Cmd.none
                , Just (WriteReply internal)
                )


withOut : Maybe Out -> ( State, Cmd Msg, Maybe Out ) -> ( State, Cmd Msg, Maybe Out )
withOut out ( state, cmd, _ ) =
    ( state, cmd, out )


withSelected : State -> (Api.Ticket -> ( State, Cmd Msg, Maybe Out )) -> ( State, Cmd Msg, Maybe Out )
withSelected state go =
    case selectedItem state of
        Just item ->
            if state.busy then
                ( state, Cmd.none, Nothing )

            else
                go item.ticket

        Nothing ->
            ( state, Cmd.none, Nothing )


indexOf : a -> List a -> Maybe Int
indexOf x list =
    List.indexedMap Tuple.pair list |> List.filter (\( _, y ) -> y == x) |> List.head |> Maybe.map Tuple.first


beforeOf : Api.Ticket -> Before
beforeOf t =
    { status = t.status, assigneeId = t.assigneeId, waitingOn = t.waitingOn, snoozing = False }


snoozing : Before -> Before
snoozing before =
    { before | snoozing = True }


freshKey : Context -> State -> ( String, State )
freshKey context state =
    ( context.keySeed ++ "-i" ++ String.fromInt (state.writes + 1), { state | writes = state.writes + 1 } )


body : Api.Ticket -> { a | status : String, assigneeId : Maybe Int, waitingOn : String } -> E.Value
body ticket wanted =
    E.object
        [ ( "subject", E.string ticket.subject )
        , ( "status", E.string wanted.status )
        , ( "priority", E.string ticket.priority )
        , ( "queueId", E.int ticket.queueId )
        , ( "assigneeId", Maybe.map E.int wanted.assigneeId |> Maybe.withDefault E.null )
        , ( "tags", E.list (.id >> E.int) ticket.tags )
        , ( "version", E.int ticket.version )
        , ( "waitingOn", E.string wanted.waitingOn )
        ]


write : Context -> State -> Api.Ticket -> { status : String, assigneeId : Maybe Int, waitingOn : String } -> ( State, Cmd Msg, Maybe Out )
write context state ticket wanted =
    let
        ( key, keyed ) =
            freshKey context state
    in
    ( { keyed | busy = True }
    , Api.write (Context.locale context) "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) (body ticket wanted) Api.detail (Changed (beforeOf ticket))
    , Nothing
    )


failed : Api.Failure -> State -> ( State, Cmd Msg, Maybe Out )
failed error state =
    if Api.expired error then
        ( state, Cmd.none, Just SessionEnded )

    else
        -- A solve without a contact reason is refused on field `topic`: the toast says so.
        toast Theme.Danger (Maybe.withDefault error.message (Dict.get "topic" error.fields)) Nothing state


toast : Theme.Tone -> String -> Maybe ( String, Msg ) -> State -> ( State, Cmd Msg, Maybe Out )
toast tone text undo state =
    let
        ( toasts, cmd ) =
            Toast.push
                ([ Toast.tone tone, Toast.message text, Toast.duration 8000 ]
                    ++ (case undo of
                            Just ( label, msg ) ->
                                [ Toast.action label msg ]

                            Nothing ->
                                []
                       )
                )
                state.toasts
    in
    ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Nothing )


{-| A ticket of the inbox changed, by a key here or in the detail pane (Main passes the
ticket pane's new answer and what it was before). A ticket that left the view leaves the
list and the next one is selected; the toast names the change and offers Undo.
-}
changed : Context -> Before -> Api.Detail -> State -> ( State, Cmd Msg, Maybe Out )
changed context before detail state =
    let
        l =
            Context.locale context

        ticket =
            detail.ticket

        stays =
            Row.staysIn state.view context.user.id detail

        ids =
            List.map (.ticket >> .id) (loaded state)

        next =
            if stays then
                Just ticket.id

            else
                case indexOf ticket.id ids of
                    Just i ->
                        List.head (List.drop (i + 1) ids)
                            |> orElse (List.head (List.drop (i - 1) ids))
                            |> Maybe.andThen
                                (\id ->
                                    if id == ticket.id then
                                        Nothing

                                    else
                                        Just id
                                )

                    Nothing ->
                        WorkQueue.selected Ids.int state.queue

        replace items =
            if stays then
                List.map
                    (\i ->
                        if i.ticket.id == ticket.id then
                            { i | ticket = ticket }

                        else
                            i
                    )
                    items

            else
                List.filter (\i -> i.ticket.id /= ticket.id) items

        moved =
            { state
                | items = Remote.map replace state.items
                , total =
                    if stays then
                        state.total

                    else
                        max 0 (state.total - 1)
                , queue = WorkQueue.setSelected Ids.int next state.queue
            }

        what =
            Row.describe l before ticket

        ( toasted, toastCmd, _ ) =
            toast Theme.Success
                what
                (if ticket.status /= before.status || ticket.assigneeId /= before.assigneeId || before.snoozing then
                    Just ( Copy.p l "Angre" "Undo", Undo ticket.id ticket before )

                 else
                    -- a sent reply is not undoable, and the toast does not pretend it is
                    Nothing
                )
                moved
    in
    ( toasted
    , Cmd.batch
        [ toastCmd
        , fetchCounts l
        , focusQueue toasted.queue
        , -- only the server knows whether the ticket still matches a saved view
          if Route.Inbox.isSaved state.view then
            fetchPages l state.view state.page

          else
            Cmd.none
        ]
    , if next /= WorkQueue.selected Ids.int state.queue then
        address moved next

      else
        Nothing
    )


orElse : Maybe a -> Maybe a -> Maybe a
orElse other first =
    case first of
        Just _ ->
            first

        Nothing ->
            other



-- VIEW


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    [ Toast.view ToastMsg [ Toast.settings settings ] state.toasts ]


{-| `pane` draws the selected ticket (Main's ticket state, through `Page.Ticket.pane`).
-}
view : (Msg -> msg) -> Settings -> State -> (Inbox.Item -> Html msg) -> Html msg
view toMsg settings state pane =
    let
        l =
            Settings.locale settings

        -- the server counts the built-in and the pinned views; an open view that is
        -- neither is counted by its own list
        withKnownCount key =
            if Dict.member ("inbox." ++ key) state.counts || not (Route.Inbox.isSaved key) then
                Tabs.withCount (countOf key state)

            else if Remote.toMaybe state.items /= Nothing then
                Tabs.withCount state.total

            else
                identity

        queue () =
            if Remote.toMaybe state.items == Just [] && state.view /= "snoozed" && not (Route.Inbox.isSaved state.view) then
                EmptyState.view
                    [ EmptyState.title (Copy.p l "Innboksen er tom" "Inbox zero")
                    , EmptyState.description (Copy.p l "Ta neste sak fra køene dine." "Take the next ticket from your queues.")
                    , EmptyState.actions [ Button.view [ Button.primary, Button.id "inbox-take-next-empty", Button.onClick (toMsg TakeNext), Button.settings settings ] (Copy.p l "Ta neste (x)" "Take next (x)") ]
                    , EmptyState.settings settings
                    ]

            else
                WorkQueue.view (QueueMsg >> toMsg)
                    [ WorkQueue.searchable
                    , WorkQueue.onRetry (toMsg Retry)
                    , WorkQueue.onLoadMore (toMsg LoadMore)
                    , WorkQueue.loadingMore state.loadingMore
                    , WorkQueue.totalCount state.total
                    , WorkQueue.meta (\i -> [ Row.meta settings i.ticket ])
                    , WorkQueue.settings settings
                    ]
                    { label = viewName l state state.view
                    , items = state.items
                    , ids = Ids.int
                    , id = .ticket >> .id
                    , title = \i -> "#" ++ String.fromInt i.ticket.id ++ " " ++ i.ticket.subject
                    , summary = Row.summary settings
                    , detail = pane
                    }
                    state.queue
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 2, Layout.justifyEnd ]
            [ Button.view [ Button.secondary, Button.id "inbox-take-next", Button.onClick (toMsg TakeNext), Button.loading state.busy, Button.settings settings ] (Copy.p l "Ta neste (x)" "Take next (x)") ]
        , Tabs.view (TabsMsg >> toMsg)
            [ Tabs.ariaLabel (Copy.p l "Innboksvisninger" "Inbox views")
            , Tabs.tabs (List.map (\key -> Tabs.tab key (viewName l state key) |> withKnownCount key |> Tabs.withPanel queue) (tabKeys state))
            , Tabs.settings settings
            ]
            state.tabs
        ]
