module Page.Tickets exposing (Msg, Options, State, addressChanged, fields, init, open, overlays, query, refresh, update, view)

{-| The ticket list: filter bar, saved views, table, bulk actions and export over one
`ServerList`, its query in the address. The list waits for the options of its filters
(queues, reasons, people, tags, macros) and for the saved views before its first request,
so a queue or assignee filter in a pasted address is honoured.

Pattern for every later list (customers, organisations, audit): one `ServerList`, one
`fetch`, one `follow` that turns a step into requests, the address and the saved views'
writes.

-}

import Api
import Api.Session as Session
import Api.Tickets as Tickets exposing (QueueInfo, Ticket)
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import ListAddress
import Page.Tickets.Bulk as Bulk exposing (Action, Done, Preview)
import Page.Tickets.Controls as Controls
import Page.Tickets.Fields as Fields
import Page.Tickets.Saved as Saved exposing (ViewRow)
import Route
import Url.Builder as Builder


{-| What the filters of the list choose from.
-}
type alias Options =
    Fields.Options


{-| The filter fields of the list, for the address and the tests.
-}
fields : Locale -> Options -> List (Rule.Field Ticket)
fields =
    Fields.fields


type alias State =
    { list : ServerList.State Int Ticket
    , ready : Bool
    , waiting : Maybe String
    , queues : Remote (List QueueInfo)
    , topics : Remote (List Tickets.Topic)
    , users : Remote (List Session.User)
    , tags : Remote (List Tickets.Tag)
    , macros : Remote (List Tickets.Macro)
    , viewRows : Remote (List ViewRow)
    , lastUrl : String
    , bulkMenu : Menu.State
    , confirm : ConfirmDialog.State
    , pending : Maybe ( Action, List ( String, E.Value ), Preview )
    , done : Maybe Done
    , result : Modal.State
    , toasts : Toast.State Msg
    , undoing : Int
    , busy : Bool
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Ticket)
    | GotList ServerList.Request (Result Remote.Problem (ServerList.Answer Ticket))
    | GotQueues (Result Remote.Problem (List QueueInfo))
    | GotTopics (Result Remote.Problem (List Tickets.Topic))
    | GotUsers (Result Remote.Problem (List Session.User))
    | GotTags (Result Remote.Problem (List Tickets.Tag))
    | GotMacros (Result Remote.Problem (List Tickets.Macro))
    | GotViews (Result Remote.Problem (List ViewRow))
    | ViewWritten (KlarApi.Reply ())
    | BulkMenuMsg Menu.Msg
    | BulkPick Action
    | GotPreview (KlarApi.Reply Preview)
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmBulk
    | CancelBulk
    | GotBulk (KlarApi.Reply Done)
    | DismissDone
    | ResultMsg Modal.Msg
    | ToastMsg Toast.Msg
    | UndoBulk (List Bulk.UndoStep)
    | GotUndo (KlarApi.Reply Done)


init : KlarApi.Keys -> State
init keys =
    { list = (ServerList.init "tickets" []).state |> ServerList.setDefaultSort [ ( Table.columnId "created", Table.Descending ) ] |> .state
    , ready = False
    , waiting = Nothing
    , queues = Remote.NotAsked
    , topics = Remote.NotAsked
    , users = Remote.NotAsked
    , tags = Remote.NotAsked
    , macros = Remote.NotAsked
    , viewRows = Remote.NotAsked
    , lastUrl = ""
    , bulkMenu = Menu.init "bulk-menu"
    , confirm = ConfirmDialog.init "bulk-confirm"
    , pending = Nothing
    , done = Nothing
    , result = Modal.init "bulk-result-dialog"
    , toasts = Toast.init "ticket-toasts"
    , undoing = 0
    , busy = False
    , keys = keys
    , forms = keys
    }
        -- the views are written with `forms` (`Api.behind`), so the rest begins with names of its own
        |> Api.newKeys


{-| The list's query, for the back link of a ticket.
-}
query : State -> String
query state =
    ServerList.toQueryString state.list


{-| Open the list at the query of the address. The first time it loads what the filters
need and starts when all of it has answered; after that the same query with rows
already shown refreshes them, and another query (a pasted address) starts from the
address.
-}
open : Context -> String -> State -> ( State, Cmd Msg, Maybe Out )
open context address state =
    let
        l =
            Context.locale context

        loading =
            { state
                | queues = Remote.refresh state.queues
                , topics = Remote.refresh state.topics
                , users = Remote.refresh state.users
                , tags = Remote.refresh state.tags
                , macros = Remote.refresh state.macros
                , viewRows = Remote.refresh state.viewRows
            }

        loads =
            Cmd.batch
                [ Api.get l "/api/queues" Tickets.queue GotQueues
                , Api.get l "/api/topics" Tickets.topics GotTopics
                , Api.get l "/api/users" Session.users GotUsers
                , Api.get l "/api/tags" Tickets.tags GotTags
                , Api.get l "/api/macros" Tickets.macro GotMacros
                , Api.get l "/api/views" Saved.viewsDecoder GotViews
                ]
    in
    if not state.ready then
        ( { loading | waiting = Just address }, loads, Nothing )

    else
        let
            plan =
                ListAddress.opened (Saved.localAddress l address) state.list

            ( next, cmd, out ) =
                follow context address (ServerList.savedViews state.list) plan loading
        in
        ( next, Cmd.batch [ cmd, loads ], out )


{-| The address changed while the list is open: Back, a link, or the list's own query, which
asks for nothing.
-}
addressChanged : Context -> String -> State -> ( State, Cmd Msg, Maybe Out )
addressChanged context address state =
    if state.ready then
        follow context address (ServerList.savedViews state.list) (ServerList.fromQueryString (Saved.localAddress (Context.locale context) address) state.list) state

    else
        ( { state | waiting = Just address }, Cmd.none, Nothing )


{-| A live update: the rows of the list are asked for again at the same query. The filters,
the views and any open dialog are left alone.
-}
refresh : Context -> String -> State -> ( State, Cmd Msg, Maybe Out )
refresh context address state =
    if state.ready then
        follow context address (ServerList.savedViews state.list) (ServerList.refresh state.list) state

    else
        ( state, Cmd.none, Nothing )


{-| Does the list already say what this address asks for? Before the first request a person
may be typing in the search field: that list is kept, not made again from the address.
-}
asKept : String -> State -> Bool
asKept address state =
    String.isEmpty address || address == query state


{-| Everything the filters need has answered (or failed): the first request can go.
-}
settled : State -> Bool
settled state =
    not
        (Remote.isLoading state.queues
            || Remote.isLoading state.topics
            || Remote.isLoading state.users
            || Remote.isLoading state.tags
            || Remote.isLoading state.macros
            || Remote.isLoading state.viewRows
        )


start : Context -> String -> State -> ( State, Cmd Msg, Maybe Out )
start context address state =
    let
        l =
            Context.locale context

        views =
            Remote.withDefault [] state.viewRows |> List.filterMap (Saved.toSavedView l (Fields.fields l (options state)))

        withViews =
            (ServerList.setViews views state.list).state

        fromAddress =
            ServerList.fromQueryString (Saved.localAddress l address) withViews

        plan =
            if asKept address state then
                ServerList.refresh withViews

            else if List.isEmpty fromAddress.requests then
                ServerList.refresh fromAddress.state

            else
                fromAddress
    in
    follow context address [] plan { state | ready = True, waiting = Nothing }


update : Context -> String -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context address msg state =
    let
        l =
            Context.locale context

        resource result set =
            let
                next =
                    set result state
            in
            case result of
                Err error ->
                    if KlarApi.sessionEnded error then
                        ( next, Cmd.none, Just SessionEnded )

                    else
                        proceed next

                Ok _ ->
                    proceed next

        proceed next =
            case next.waiting of
                Just waitingAddress ->
                    if settled next then
                        start context waitingAddress next

                    else
                        ( next, Cmd.none, Nothing )

                Nothing ->
                    ( next, Cmd.none, Nothing )
    in
    case msg of
        ListMsg inner ->
            follow context address (ServerList.savedViews state.list) (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow context address (ServerList.savedViews state.list) (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if KlarApi.sessionEnded error then
                ( state, Cmd.none, Just SessionEnded )

            else
                follow context address (ServerList.savedViews state.list) (ServerList.update (ServerList.got request (Err error)) state.list) state

        GotQueues result ->
            resource result (\r s -> { s | queues = Remote.settle s.queues r })

        GotTopics result ->
            resource result (\r s -> { s | topics = Remote.settle s.topics r })

        GotUsers result ->
            resource result (\r s -> { s | users = Remote.settle s.users r })

        GotTags result ->
            resource result (\r s -> { s | tags = Remote.settle s.tags r })

        GotMacros result ->
            resource result (\r s -> { s | macros = Remote.settle s.macros r })

        GotViews result ->
            case result of
                Ok rows ->
                    let
                        settledState =
                            { state | viewRows = Remote.settle state.viewRows (Ok rows) }
                    in
                    if state.ready then
                        let
                            views =
                                List.filterMap (Saved.toSavedView l (Fields.fields l (options state))) rows
                        in
                        follow context address (ServerList.savedViews state.list) (ServerList.setViews views state.list) settledState

                    else
                        proceed settledState

                Err error ->
                    resource (Err error) (\r s -> { s | viewRows = Remote.settle s.viewRows r })

        ViewWritten reply ->
            case Api.behind (Api.settle reply) state of
                ( next, Ok () ) ->
                    ( next, Api.get l "/api/views" Saved.viewsDecoder GotViews, Nothing )

                ( next, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( next, Cmd.none, Just SessionEnded )

                    else
                        ( next, Api.get l "/api/views" Saved.viewsDecoder GotViews, Just (Notify Theme.Danger (Api.message l error)) )

        BulkMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner state.bulkMenu
            in
            ( { state | bulkMenu = menu }, Cmd.map BulkMenuMsg cmd, Nothing )

        BulkPick action ->
            case ServerList.target Ids.int state.list of
                Nothing ->
                    ( state, Cmd.none, Nothing )

                Just target ->
                    let
                        targetFields =
                            case target of
                                ServerList.Picked ids ->
                                    [ ( "ids", E.list E.int ids ) ]

                                ServerList.Matching { except } ->
                                    [ ( "filter", E.string (Fields.filterOf state.lastUrl) ), ( "except", E.list E.int except ) ]

                        body =
                            E.object (targetFields ++ action.fields ++ [ ( "preview", E.bool True ) ])

                        -- The preview changes nothing, so it is asked for anew each time.
                        ( next, cmd ) =
                            Api.writeAnew l { method = "POST", url = "/api/tickets/bulk", body = Just body } Bulk.previewDecoder GotPreview state
                    in
                    ( { next | busy = True, done = Nothing, pending = Just ( action, targetFields, { wouldChange = 0, wouldSendReplies = 0, skipped = [] } ) }
                    , cmd
                    , Nothing
                    )

        GotPreview reply ->
            let
                ( settledState, result ) =
                    Api.settle reply state
            in
            case ( result, state.pending ) of
                ( Err error, _ ) ->
                    if KlarApi.sessionEnded error then
                        ( settledState, Cmd.none, Just SessionEnded )

                    else
                        ( { settledState | busy = False, pending = Nothing }, Cmd.none, Just (Notify Theme.Danger (Api.message l error)) )

                ( Ok _, Nothing ) ->
                    ( { settledState | busy = False }, Cmd.none, Nothing )

                ( Ok preview, Just ( action, targetFields, _ ) ) ->
                    let
                        -- Every choice in the menu is a new wish: the same macro on the same tickets sends its
                        -- replies again. A second press in the dialog is the same wish and keeps its key.
                        withPreview =
                            Api.newKeys { settledState | pending = Just ( action, targetFields, preview ) }
                    in
                    if preview.wouldChange == 0 then
                        let
                            ( next, cmd ) =
                                showDone l { label = action.label, kind = action.kind, changed = [], skipped = preview.skipped, previous = [] } { withPreview | busy = False, pending = Nothing }
                        in
                        ( next, cmd, Nothing )

                    else if preview.wouldSendReplies > 0 || preview.wouldChange > 100 then
                        let
                            ( dialog, cmd ) =
                                ConfirmDialog.open (Menu.triggerId state.bulkMenu) state.confirm
                        in
                        ( { withPreview | busy = False, confirm = dialog }, Cmd.map ConfirmMsg cmd, Nothing )

                    else
                        applyBulk context withPreview

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = dialog }, Cmd.map ConfirmMsg cmd, Nothing )

        ConfirmBulk ->
            let
                ( next, cmd, out ) =
                    applyBulk context state
            in
            ( { next | confirm = ConfirmDialog.setBusy next.confirm }, cmd, out )

        CancelBulk ->
            if ConfirmDialog.isBusy state.confirm then
                ( state, Cmd.none, Nothing )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close state.confirm
                in
                ( { state | confirm = dialog, pending = Nothing }, Cmd.map ConfirmMsg cmd, Nothing )

        GotBulk reply ->
            case Api.settle reply state of
                ( settledState, Err error ) ->
                    if KlarApi.sessionEnded error then
                        ( settledState, Cmd.none, Just SessionEnded )

                    else if ConfirmDialog.isOpen state.confirm then
                        ( { settledState | busy = False, confirm = ConfirmDialog.setFailed error state.confirm }, Cmd.none, Nothing )

                    else
                        ( { settledState | busy = False, pending = Nothing }, Cmd.none, Just (Notify Theme.Danger (Api.message l error)) )

                ( settledState, Ok done ) ->
                    let
                        ( dialog, dialogCmd ) =
                            ConfirmDialog.close state.confirm

                        cleared =
                            ServerList.mapTable Table.clearSelection state.list

                        ( refreshed, cmd, out ) =
                            follow context address (ServerList.savedViews state.list) (ServerList.refresh cleared.state) { settledState | busy = False, pending = Nothing, confirm = dialog }

                        ( next, showCmd ) =
                            showDone l done refreshed
                    in
                    ( next
                    , Cmd.batch [ cmd, Cmd.map ConfirmMsg dialogCmd, Cmd.map ListMsg cleared.cmd, showCmd ]
                    , out
                    )

        DismissDone ->
            let
                ( result, cmd ) =
                    Modal.close state.result
            in
            ( { state | done = Nothing, result = result }, Cmd.map ResultMsg cmd, Nothing )

        ResultMsg inner ->
            let
                ( result, cmd ) =
                    Modal.update inner state.result
            in
            ( { state | result = result }, Cmd.map ResultMsg cmd, Nothing )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner state.toasts
            in
            ( { state | toasts = toasts }, Cmd.map ToastMsg cmd, Nothing )

        UndoBulk steps ->
            let
                -- Each step sets what the tickets had before, so it may be done twice.
                ( next, cmds ) =
                    inTurn
                        (\step ->
                            Api.writeAnew l
                                { method = "POST", url = "/api/tickets/bulk", body = Just (Bulk.undoBody step) }
                                (Bulk.doneDecoder { label = "", kind = Bulk.ApplyMacro, fields = [] })
                                GotUndo
                        )
                        steps
                        state
            in
            ( { next | undoing = List.length steps }, cmds, Nothing )

        GotUndo reply ->
            let
                ( settledState, result ) =
                    Api.settle reply state

                remaining =
                    max 0 (state.undoing - 1)
            in
            case result of
                Err error ->
                    if KlarApi.sessionEnded error then
                        ( settledState, Cmd.none, Just SessionEnded )

                    else
                        ( { settledState | undoing = remaining }, Cmd.none, Just (Notify Theme.Danger (Api.message l error)) )

                Ok _ ->
                    let
                        ( next, cmd, out ) =
                            follow context address (ServerList.savedViews state.list) (ServerList.refresh state.list) { settledState | undoing = remaining }
                    in
                    ( next
                    , cmd
                    , if remaining == 0 && out == Nothing then
                        Just (Notify Theme.Success (Copy.p l "Endringen er angret." "The change was undone."))

                      else
                        out
                    )


{-| One write for each item, all sent at once, each with a key of its own.
-}
inTurn : (a -> State -> ( State, Cmd Msg )) -> List a -> State -> ( State, Cmd Msg )
inTurn send items state =
    List.foldl
        (\item ( before, cmds ) -> send item before |> Tuple.mapSecond (\cmd -> cmd :: cmds))
        ( state, [] )
        items
        |> Tuple.mapSecond Cmd.batch


{-| The result dialog, and the Undo toast (30 seconds) when the change can be taken back.
-}
showDone : Locale -> Done -> State -> ( State, Cmd Msg )
showDone l done state =
    let
        ( result, resultCmd ) =
            Modal.open (Menu.triggerId state.bulkMenu) state.result

        steps =
            Bulk.undoSteps done

        ( toasts, toastCmd ) =
            if List.isEmpty steps then
                ( state.toasts, Cmd.none )

            else
                Toast.push
                    [ Toast.tone Theme.Success
                    , Toast.message (done.label ++ ": " ++ String.fromInt (List.length done.changed) ++ Copy.p l " endret" " changed")
                    , Toast.action (Copy.p l "Angre" "Undo") (UndoBulk steps)
                    , Toast.duration 30000
                    , Toast.key "bulk-undo"
                    ]
                    state.toasts
    in
    ( { state | done = Just done, result = result, toasts = toasts }
    , Cmd.batch [ Cmd.map ResultMsg resultCmd, Cmd.map ToastMsg toastCmd ]
    )


applyBulk : Context -> State -> ( State, Cmd Msg, Maybe Out )
applyBulk context state =
    case state.pending of
        Nothing ->
            ( state, Cmd.none, Nothing )

        Just ( action, targetFields, _ ) ->
            let
                ( next, cmd ) =
                    Api.write (Context.locale context)
                        { method = "POST", url = "/api/tickets/bulk", body = Just (E.object (targetFields ++ action.fields ++ [ ( "preview", E.bool False ) ])) }
                        (Bulk.doneDecoder action)
                        GotBulk
                        state
            in
            ( { next | busy = True }, cmd, Nothing )


{-| The one place that turns what the list asks for into requests, the address and the
writes of its saved views. `before` is the views as they were.
-}
follow : Context -> String -> List SavedViews.SavedView -> ServerList.Step Int Ticket -> State -> ( State, Cmd Msg, Maybe Out )
follow context address before plan state =
    let
        l =
            Context.locale context

        fs =
            Fields.fields l (options state)

        next =
            ServerList.toQueryString plan.state

        urls =
            List.map (urlFor context state) plan.requests

        ( written, viewCmds ) =
            case plan.save of
                Just saved ->
                    inTurn (Saved.writeView l state.viewRows fs ViewWritten >> Api.behind) (SavedViews.changes before saved) state

                Nothing ->
                    ( state, Cmd.none )
    in
    ( { written
        | list = plan.state
        , lastUrl = List.reverse urls |> List.head |> Maybe.withDefault state.lastUrl
      }
    , Cmd.batch
        (Cmd.map ListMsg plan.cmd
            :: viewCmds
            :: List.map2 (\request url -> fetch l request url) plan.requests urls
        )
    , if next /= address then
        Just (Address (Route.Tickets next))

      else
        Nothing
    )


urlFor : Context -> State -> ServerList.Request -> String
urlFor context state request =
    Builder.absolute [ "api", "tickets" ] (listParams (Fields.fields (Context.locale context) (options state)) request)


{-| What the server is asked: the page, the search, the order and the filters it knows.
-}
listParams : List (Rule.Field Ticket) -> ServerList.Request -> List Builder.QueryParameter
listParams fs =
    KlarApi.listParams (\rule -> Api.filterParams fs Fields.filterIds rule ++ Fields.createdParams fs rule)


fetch : Locale -> ServerList.Request -> String -> Cmd Msg
fetch l request url =
    Api.get l
        url
        (D.map2 ServerList.Answer (D.field "items" (D.list Tickets.ticket)) (D.map Just (D.field "total" D.int)))
        (GotList request)


options : State -> Options
options state =
    { queues = Remote.withDefault [] state.queues
    , topics = Remote.withDefault [] state.topics
    , users = Remote.withDefault [] state.users
    , tags = Remote.withDefault [] state.tags
    }



-- VIEW


{-| `canCreate` is `ticket.create`, `canBulk` is `ticket.bulk`, `canExport` is
`ticket.export` and `canShare` is `view.share`: without them the controls are not drawn.
-}
view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        tickets =
            state.list

        canBulk =
            context.can "ticket.bulk"
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.ticketsTitle l)
            , PageHeader.badges
                (ServerList.total tickets
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (Format.int l total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                (if context.can "ticket.create" then
                    [ Button.view [ Button.primary, Button.id "new-ticket", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.NewTicket)), Button.settings settings ] (Copy.newTicketAction l) ]

                 else
                    []
                )
            ]
        , Layout.row []
            [ ServerList.viewSavedViews ListMsg
                ([ SavedViews.settings settings
                 , SavedViews.remote state.viewRows
                 , SavedViews.label (Copy.p l "Lagrede visninger" "Saved views")
                 ]
                    ++ (if context.can "view.share" then
                            [ SavedViews.shareable ]

                        else
                            []
                       )
                )
                tickets
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (Fields.fieldsOf l (options state) (ServerList.rule tickets)), FilterBar.settings settings, FilterBar.ariaLabel (Copy.ticketList l) ]
            tickets
        , ServerList.viewTable ListMsg
            ([ Table.columns (Fields.columns settings)
             , Table.rowId Ids.int .id
             , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
             , Table.searchPlaceholder (Copy.searchTickets l)
             , Table.ariaLabel (Copy.ticketList l)
             , Table.pageSizes [ 25, 50, 100 ]
             , Table.columnChooser
             , Table.settings settings
             , Table.emptyState [ EmptyState.title (Locale.pick l { nb = "Ingen saker passer", en = "No tickets match" }), EmptyState.settings settings ]
             , Table.rowActions (Controls.rowMenu l)
             , Table.toolbarActions (Controls.exportLink context state.lastUrl)
             ]
                ++ (if Maybe.map (\address -> asKept address state) state.waiting |> Maybe.withDefault True then
                        [ Table.searchable ]

                    else
                        -- The search of the address is about to replace what is typed here.
                        []
                   )
                ++ (if canBulk then
                        [ Table.maxSelection 5000, Table.bulkActions (Controls.mergeTwo context (Table.selectedIds Ids.int (ServerList.table state.list)) ++ [ bulkMenu context state ]) ]

                    else
                        []
                   )
            )
            tickets
        ]


bulkMenu : Context -> State -> Html Msg
bulkMenu context state =
    Bulk.menuView
        { settings = context.settings
        , userId = context.user.id
        , tags = Remote.withDefault [] state.tags
        , macros = Remote.withDefault [] state.macros
        , toMsg = BulkMenuMsg
        , pick = BulkPick
        }
        state.bulkMenu


{-| The confirmation of a bulk action that sends replies or changes more than 100
tickets, the result dialog and the Undo toast.
-}
overlays : Settings.Settings -> State -> List (Overlay Msg)
overlays settings state =
    List.filterMap identity
        [ state.pending
            |> Maybe.map
                (\( action, _, preview ) ->
                    Bulk.confirmView { settings = settings, toMsg = ConfirmMsg, onConfirm = ConfirmBulk, onCancel = CancelBulk } state.confirm ( action, preview )
                )
        , Just (Bulk.resultView { settings = settings, toMsg = ResultMsg, onClose = DismissDone } state.result state.done)
        , Just (Toast.view ToastMsg [ Toast.settings settings ] state.toasts)
        ]
