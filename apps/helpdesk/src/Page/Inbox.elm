module Page.Inbox exposing (Msg(..), State, answered, badges, changed, init, needsReply, notice, open, overlays, refresh, seen, update, view)

{-| The inbox (screen 3, F2): five views as tabs with counts, a `WorkQueue` ordered by
the next due time, and the selected ticket in the detail pane (the ticket page's
conversation, reply box and properties, drawn by `Page.Ticket.pane` from Main's ticket
state). The selected ticket is in the address (`?t=`). A saved view of the ticket list can be pinned (`/views`): it follows as a tab
and is worked with the same keys. The keys are declared in `Keys`
and arrive here as messages. After an action the next ticket is selected and a toast
names what happened, with Undo for status and assignee changes. What others do never moves
the selection or the focus: the open ticket is held where it is (`Page.Inbox.Held`).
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
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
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
import Page.Inbox.Held as Held
import Page.Inbox.Row as Row exposing (Before)
import Page.Inbox.Views as Views
import Page.Inbox.Zero as Zero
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
    , keys : KlarApi.Keys
    , busy : Bool
    , held : Maybe Int

    -- The ticket and the time of the last snooze (`Api.snoozeUntil`).
    , snoozed : Maybe ( Int, Int )
    }


{-| Which rows were asked for: a further page, all that are loaded once more, or those after the
person's own change of this ticket.
-}
type Asked
    = Page Int
    | Again
    | AfterMine Int


type Msg
    = QueueMsg WorkQueue.Msg
    | TabsMsg (Tabs.Msg String)
    | Got String Asked (Result Remote.Problem (Api.Page Inbox.Item))
    | GotCounts (Result Remote.Problem (Dict String Int))
    | GotSaved (Result Remote.Problem (List Inbox.Saved))
    | LoadMore
    | Retry
    | Move Int
    | Assign
    | Unassign
    | Pending
    | Solve
    | Snooze
    | TakeNext
    | Took (KlarApi.Reply Inbox.Took)
    | Changed Before (KlarApi.Reply Api.Detail)
    | Undo Int Api.Ticket Before
    | Undone (KlarApi.Reply Api.Detail)
    | ToastMsg Toast.Msg
    | Focused
    | FocusQueue
    | Reply Bool
    | Measured Bool (Result Dom.Error Dom.Element)


{-| How many tickets wait for my reply, for the navigation.
-}
needsReply : State -> Int
needsReply state =
    Views.countOf "needsReply" state


queueId : String
queueId =
    "inbox-queue"


init : KlarApi.Keys -> State
init keys =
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
    , keys = keys
    , busy = False
    , held = Nothing
    , snoozed = Nothing
    }


{-| The route changed to the inbox. A change of the selected ticket alone (the address
follows the selection) asks for nothing, unless its row is not here ("Take next" in Mine).
-}
open : Locale -> String -> Maybe Int -> State -> ( State, Cmd Msg )
open l viewKey wanted state =
    let
        selection =
            WorkQueue.setSelected Ids.int wanted state.queue
    in
    if viewKey == state.view && Remote.toMaybe state.items /= Nothing then
        ( letGo { state | queue = selection }
        , if wanted == Nothing || List.any (\i -> Just i.ticket.id == wanted) (loaded state) then
            Cmd.none

          else
            fetchPages l Again state
        )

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
            , held = Nothing
          }
        , Cmd.batch [ fetch l viewKey 1, badges l ]
        )


{-| The live refresh: the loaded pages are asked again; rows stay until the answer comes,
and the open ticket is held when it left the view.
-}
refresh : Locale -> State -> ( State, Cmd Msg )
refresh l state =
    ( { state | items = Remote.refresh state.items }
    , Cmd.batch [ fetchPages l Again state, fetchCounts l ]
    )


pageSize : Int
pageSize =
    30


fetch : Locale -> String -> Int -> Cmd Msg
fetch l viewKey page =
    Api.get l
        (Builder.absolute [ "api", "inbox" ] [ Builder.string "view" viewKey, Builder.int "page" page, Builder.int "pageSize" pageSize ])
        (Api.page Inbox.item)
        (Got viewKey (Page page))


{-| A refresh asks for everything loaded so far in one page.
-}
fetchPages : Locale -> Asked -> State -> Cmd Msg
fetchPages l asked state =
    Api.get l
        (Builder.absolute [ "api", "inbox" ] [ Builder.string "view" state.view, Builder.int "pageSize" (min 200 (pageSize * state.page)) ])
        (Api.page Inbox.item)
        (Got state.view asked)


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


{-| The ticket a key changed, for the detail pane.
-}
answered : Msg -> Maybe Api.Detail
answered msg =
    case msg of
        Changed _ reply ->
            KlarApi.result reply |> Result.toMaybe

        _ ->
            Nothing


{-| A newer version of a ticket, with nothing in it for the queue to act on: its row shows it.
-}
seen : Api.Ticket -> State -> State
seen ticket state =
    { state
        | items =
            Remote.map
                (List.map
                    (\i ->
                        if i.ticket.id == ticket.id then
                            { i | ticket = ticket }

                        else
                            i
                    )
                )
                state.items
    }


{-| Another ticket is selected: the one that was only held leaves the list.
-}
letGo : State -> State
letGo state =
    case state.held of
        Just id ->
            if WorkQueue.selected Ids.int state.queue == Just id then
                state

            else
                { state | held = Nothing, items = Remote.map (Held.without id) state.items }

        Nothing ->
            state


{-| `writing`: somebody is writing a reply in the pane at this moment.
-}
update : Context -> Bool -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context writing msg state =
    let
        ( next, cmd, out ) =
            step context writing msg state
    in
    ( letGo next, cmd, out )


step : Context -> Bool -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
step context writing msg state =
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

        Got viewKey asked result ->
            if viewKey /= state.view then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok answer ->
                        let
                            ( items, held ) =
                                Held.merge
                                    { open = WorkQueue.selected Ids.int state.queue
                                    , held = state.held
                                    , further = further
                                    }
                                    (loaded state)
                                    answer.items

                            ( further, pages ) =
                                case asked of
                                    Page page ->
                                        ( page > 1, page )

                                    _ ->
                                        ( False, state.page )

                            next =
                                { state
                                    | items = Remote.settle state.items (Ok items)
                                    , total = answer.total
                                    , held = held
                                    , page = pages
                                    , loadingMore = False
                                }
                        in
                        case ( asked, held, writing ) of
                            ( AfterMine id, Just gone, False ) ->
                                if id == gone then
                                    leave id next

                                else
                                    ( next, Cmd.none, Nothing )

                            _ ->
                                ( next, Cmd.none, Nothing )

                    Err error ->
                        if KlarApi.sessionEnded error then
                            ( state, Cmd.none, Just SessionEnded )

                        else
                            ( { state | items = Remote.settle state.items (Err error), loadingMore = False }, Cmd.none, Nothing )

        GotCounts result ->
            ( { state | counts = Result.withDefault state.counts result }, Cmd.none, Nothing )

        GotSaved result ->
            ( { state | saved = Result.withDefault state.saved result }, Cmd.none, Nothing )

        LoadMore ->
            if state.loadingMore then
                ( state, Cmd.none, Nothing )

            else
                ( { state | loadingMore = True }, fetch l state.view (state.page + 1), Nothing )

        Retry ->
            ( { state | items = Remote.refresh state.items }, Cmd.batch [ fetch l state.view 1, fetchCounts l ], Nothing )

        Move delta ->
            let
                current =
                    WorkQueue.selected Ids.int state.queue

                target =
                    Held.step delta current (loaded state)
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
                            Api.snoozeUntil context.settings t.id state.snoozed

                        ( next, cmd ) =
                            snooze l t.id (Just until) (Changed (Row.beforeOf t |> (\before -> { before | snoozing = True }))) { state | snoozed = Just ( t.id, until ) }
                    in
                    ( { next | busy = True }, cmd, Nothing )
                )

        TakeNext ->
            let
                ( next, cmd ) =
                    Api.write l { method = "POST", url = "/api/inbox/next", body = Nothing } Inbox.took Took state
            in
            ( { next | busy = True }, cmd, Nothing )

        Took reply ->
            case idle (Api.settle reply state) of
                ( rested, Ok (Just ticket) ) ->
                    toast Theme.Success
                        (Copy.p l ("Sak #" ++ String.fromInt ticket.id ++ " er din nå.") ("Ticket #" ++ String.fromInt ticket.id ++ " is yours now."))
                        Nothing
                        rested
                        |> (\( next, cmd, _ ) -> ( next, cmd, Just (Address (Inbox "mine" (Just ticket.id))) ))

                ( rested, Ok Nothing ) ->
                    toast Theme.Info (Copy.p l "Ingen saker å ta i køene dine." "Nothing to take in your queues.") Nothing rested

                ( rested, Err error ) ->
                    failed l error rested

        Changed before reply ->
            case idle (Api.settle reply state) of
                ( rested, Ok detail ) ->
                    changed context writing before detail rested

                ( rested, Err error ) ->
                    failed l error rested

        Undo id ticket before ->
            let
                ( next, cmd ) =
                    if before.snoozing then
                        snooze l id Nothing Undone state

                    else
                        Api.write l { method = "PUT", url = "/api/tickets/" ++ String.fromInt id, body = Just (Row.change ticket before) } Api.detail Undone state
            in
            if ticket.id /= id then
                ( state, Cmd.none, Nothing )

            else
                ( next, cmd, Nothing )

        Undone reply ->
            case Api.settle reply state of
                ( settled, Ok detail ) ->
                    let
                        ( next, cmd ) =
                            refresh l settled
                    in
                    ( next, cmd, address next (Just detail.ticket.id) )

                ( settled, Err error ) ->
                    failed l error settled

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


withSelected : State -> (Api.Ticket -> ( State, Cmd Msg, Maybe Out )) -> ( State, Cmd Msg, Maybe Out )
withSelected state go =
    case loaded state |> List.filter (\i -> Just i.ticket.id == WorkQueue.selected Ids.int state.queue) of
        item :: _ ->
            if state.busy then
                ( state, Cmd.none, Nothing )

            else
                go item.ticket

        [] ->
            ( state, Cmd.none, Nothing )


only : Bool -> a -> Maybe a
only wanted value =
    if wanted then
        Just value

    else
        Nothing


{-| The write has its answer: the keys work again.
-}
idle : ( State, a ) -> ( State, a )
idle =
    Tuple.mapFirst (\state -> { state | busy = False })


{-| Until when a ticket is snoozed, or nothing to wake it. It says how the ticket shall be, so it may be
sent twice.
-}
snooze : Locale -> Int -> Maybe Int -> (KlarApi.Reply Api.Detail -> Msg) -> State -> ( State, Cmd Msg )
snooze l id until =
    Api.writeAnew l
        { method = "POST"
        , url = "/api/tickets/" ++ String.fromInt id ++ "/snooze"
        , body = Just (E.object [ ( "snoozedUntilAt", Maybe.map E.int until |> Maybe.withDefault E.null ) ])
        }
        Api.detail


write : Context -> State -> Api.Ticket -> { status : String, assigneeId : Maybe Int, waitingOn : String } -> ( State, Cmd Msg, Maybe Out )
write context state ticket wanted =
    let
        ( next, cmd ) =
            Api.write (Context.locale context) { method = "PUT", url = "/api/tickets/" ++ String.fromInt ticket.id, body = Just (Row.change ticket wanted) } Api.detail (Changed (Row.beforeOf ticket)) state
    in
    ( { next | busy = True }, cmd, Nothing )


failed : Locale -> Remote.Problem -> State -> ( State, Cmd Msg, Maybe Out )
failed l error state =
    if KlarApi.sessionEnded error then
        ( state, Cmd.none, Just SessionEnded )

    else
        -- What is refused on a field (a solve without a contact reason) says why: the toast repeats it.
        toast Theme.Danger (Dict.values (KlarApi.fields error) |> List.head |> Maybe.withDefault (Api.message l error)) Nothing state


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


{-| The person changed a ticket of the inbox, by a key here or in the detail pane (Main passes
the ticket pane's new answer and what it was before). A ticket that left the view leaves the
list and the next one is selected, unless a reply is being written on it; the toast names the
change and offers Undo.
-}
changed : Context -> Bool -> Before -> Api.Detail -> State -> ( State, Cmd Msg, Maybe Out )
changed context writing before detail state =
    let
        l =
            Context.locale context

        ticket =
            detail.ticket

        stays =
            Row.staysIn state.view context.user.id detail

        counted =
            if stays || state.held == Just ticket.id then
                state

            else
                { state | total = max 0 (state.total - 1) }

        ( moved, moveCmd, out ) =
            if not stays && not (writing && WorkQueue.selected Ids.int state.queue == Just ticket.id) then
                leave ticket.id counted

            else
                ( seen ticket { counted | held = only (not stays) ticket.id }
                , if writing then
                    Cmd.none

                  else
                    focusQueue state.queue
                , Nothing
                )

        ( toasted, toastCmd, _ ) =
            toast Theme.Success
                (Row.describe l before ticket)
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
        , moveCmd
        , if Row.isServers state.view then
            fetchPages l (AfterMine ticket.id) state

          else
            Cmd.none
        ]
    , out
    )


{-| The person is done with this ticket and it is not in the view any more: its row goes, and the
next one has the selection and the focus.
-}
leave : Int -> State -> ( State, Cmd Msg, Maybe Out )
leave id state =
    let
        selected =
            WorkQueue.selected Ids.int state.queue

        next =
            if selected == Just id then
                Held.after id (loaded state)

            else
                selected

        moved =
            { state
                | items = Remote.map (Held.without id) state.items
                , held = state.held |> Maybe.andThen (\held -> only (held /= id) held)
                , queue = WorkQueue.setSelected Ids.int next state.queue
            }
    in
    ( moved
    , if loaded moved == [] then
        -- The row and its reply box are gone: the way on has the focus.
        Klar.focus
            (if isZero moved then
                Zero.takeNextId

             else
                "inbox-take-next"
            )
            Focused

      else
        focusQueue moved.queue
    , if next /= selected then
        address moved next

      else
        Nothing
    )



-- VIEW


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    [ Toast.view ToastMsg [ Toast.settings settings ] state.toasts ]


{-| Nothing left to answer: "Inbox zero". A saved or a snoozed view that is empty says so in the
queue itself.
-}
isZero : State -> Bool
isZero state =
    Remote.toMaybe state.items == Just [] && state.view /= "snoozed" && not (Route.Inbox.isSaved state.view)


{-| What the pane says over the reply box when the open ticket is not one of the view any more.
-}
notice : Context -> Remote Api.Detail -> State -> Html msg
notice context detail state =
    case Remote.toMaybe detail of
        Just open_ ->
            Held.notice context.settings { view = state.view, me = context.user.id, held = state.held == Just open_.ticket.id } open_

        Nothing ->
            Html.text ""


{-| `pane` draws the selected ticket (Main's ticket state, through `Page.Ticket.pane`).
-}
view : (Msg -> msg) -> Context -> State -> (Inbox.Item -> Html msg) -> Html msg
view toMsg context state pane =
    let
        settings =
            context.settings

        mayTake =
            context.can "ticket.assignSelf"

        l =
            Settings.locale settings

        -- the server counts the built-in and the pinned views; an open view that is
        -- neither is counted by its own list
        withKnownCount key =
            if Dict.member ("inbox." ++ key) state.counts || not (Route.Inbox.isSaved key) then
                Tabs.withCount (Views.countOf key state)

            else if Remote.toMaybe state.items /= Nothing then
                Tabs.withCount state.total

            else
                identity

        queue () =
            if isZero state then
                Zero.view settings (toMsg TakeNext) mayTake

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
                    { label = Row.viewName l state.saved state.view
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
        [ if mayTake then
            Layout.row [ Layout.gap 2, Layout.justifyEnd ]
                [ Button.view [ Button.secondary, Button.id "inbox-take-next", Button.onClick (toMsg TakeNext), Button.loading state.busy, Button.settings settings ] (Copy.p l "Ta neste (x)" "Take next (x)") ]

          else
            Html.text ""
        , Tabs.view (TabsMsg >> toMsg)
            [ Tabs.ariaLabel (Copy.p l "Innboksvisninger" "Inbox views")
            , Tabs.tabs (List.map (\key -> Tabs.tab key (Row.viewName l state.saved key) |> withKnownCount key |> Tabs.withPanel queue) (Views.keys state))
            , Tabs.settings settings
            ]
            state.tabs
        ]
