module Page.Tickets exposing (Msg, Options, State, fields, init, open, overlays, query, update, view)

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
import Copy.Topic
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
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
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui
import Url.Builder as Builder


{-| A saved view as the server keeps it.
-}
type alias ViewRow =
    { key : String
    , name : String
    , json : String
    , params : String
    , shared : Bool
    , mine : Bool
    , version : Int
    }


{-| One bulk action: what the menu offered, and the fields the server needs for it.
-}
type alias BulkAction =
    { label : String
    , fields : List ( String, E.Value )
    }


type alias Preview =
    { wouldChange : Int, wouldSendReplies : Int, skipped : List Skip }


type alias Skip =
    { id : Int, reason : String }


type alias Done =
    { label : String, changed : Int, skipped : List Skip }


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
    , pending : Maybe ( BulkAction, List ( String, E.Value ), Preview )
    , done : Maybe Done
    , busy : Bool
    , writes : Int
    }


type Msg
    = ListMsg (ServerList.Msg Ticket)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Ticket))
    | GotQueues (Result Api.Failure (List QueueInfo))
    | GotTopics (Result Api.Failure (List Tickets.Topic))
    | GotUsers (Result Api.Failure (List Session.User))
    | GotTags (Result Api.Failure (List Tickets.Tag))
    | GotMacros (Result Api.Failure (List Tickets.Macro))
    | GotViews (Result Api.Failure (List ViewRow))
    | ViewWritten (Result Api.Failure ())
    | ShareView String Bool
    | BulkMenuMsg Menu.Msg
    | BulkPick BulkAction
    | GotPreview (Result Api.Failure Preview)
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmBulk
    | CancelBulk
    | GotBulk (Result Api.Failure Done)
    | DismissDone


init : State
init =
    { list = (ServerList.init "tickets" []).state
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
    , busy = False
    , writes = 0
    }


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
                , Api.get l "/api/views" viewsDecoder GotViews
                ]
    in
    if not state.ready then
        ( { loading | waiting = Just address }, loads, Nothing )

    else
        let
            plan =
                if query state == address && not (Remote.isFailed (ServerList.rows state.list)) && Remote.toMaybe (ServerList.rows state.list) /= Nothing then
                    ServerList.refresh state.list

                else
                    let
                        fromAddress =
                            ServerList.fromQueryString address state.list
                    in
                    if List.isEmpty fromAddress.requests then
                        ServerList.refresh fromAddress.state

                    else
                        fromAddress

            ( next, cmd, out ) =
                follow context address (ServerList.savedViews state.list) plan loading
        in
        ( next, Cmd.batch [ cmd, loads ], out )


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
            Remote.withDefault [] state.viewRows |> List.filterMap (toSavedView (fields l (options state)))

        sorted =
            (ServerList.init "tickets" views).state
                |> ServerList.setDefaultSort [ ( Table.columnId "created", Table.Descending ) ]

        fromAddress =
            ServerList.fromQueryString address sorted.state

        plan =
            if List.isEmpty fromAddress.requests then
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
                    set (Result.mapError .problem result) state
            in
            case ( state.waiting, result ) of
                ( _, Err error ) ->
                    if Api.expired error then
                        ( next, Cmd.none, Just SessionEnded )

                    else
                        proceed next

                _ ->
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
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else
                follow context address (ServerList.savedViews state.list) (ServerList.update (ServerList.got request (Err error.problem)) state.list) state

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
                                List.filterMap (toSavedView (fields l (options state))) rows
                        in
                        follow context address (ServerList.savedViews state.list) (ServerList.setViews views state.list) settledState

                    else
                        proceed settledState

                Err error ->
                    resource (Err error) (\r s -> { s | viewRows = Remote.settle s.viewRows r })

        ViewWritten (Ok ()) ->
            ( state, Api.get l "/api/views" viewsDecoder GotViews, Nothing )

        ViewWritten (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else
                ( state, Api.get l "/api/views" viewsDecoder GotViews, Just (Notify Theme.Danger error.message) )

        ShareView key shared ->
            case List.filter (\row -> row.key == key) (Remote.withDefault [] state.viewRows) of
                row :: _ ->
                    ( { state | writes = state.writes + 1 }
                    , Api.write l
                        "PUT"
                        (context.keySeed ++ "-view-" ++ String.fromInt state.writes)
                        ("/api/views/" ++ key)
                        (E.object
                            [ ( "name", E.string row.name )
                            , ( "json", E.string row.json )
                            , ( "params", E.string row.params )
                            , ( "shared", E.bool shared )
                            , ( "pinned", E.bool False )
                            , ( "version", E.int row.version )
                            ]
                        )
                        (D.succeed ())
                        ViewWritten
                    , Nothing
                    )

                [] ->
                    ( state, Cmd.none, Nothing )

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
                                    [ ( "filter", E.string (filterOf state.lastUrl) ), ( "except", E.list E.int except ) ]

                        body fields_ preview =
                            E.object (targetFields ++ action.fields ++ [ ( "preview", E.bool preview ) ] ++ fields_)
                    in
                    ( { state | busy = True, done = Nothing, pending = Just ( action, targetFields, { wouldChange = 0, wouldSendReplies = 0, skipped = [] } ) }
                    , Api.write l "POST" (context.keySeed ++ "-bulk-p" ++ String.fromInt state.writes) "/api/tickets/bulk" (body [] True) previewDecoder GotPreview
                    , Nothing
                    )

        GotPreview (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else
                ( { state | busy = False, pending = Nothing, writes = state.writes + 1 }, Cmd.none, Just (Notify Theme.Danger error.message) )

        GotPreview (Ok preview) ->
            case state.pending of
                Nothing ->
                    ( { state | busy = False }, Cmd.none, Nothing )

                Just ( action, targetFields, _ ) ->
                    let
                        withPreview =
                            { state | pending = Just ( action, targetFields, preview ), writes = state.writes + 1 }
                    in
                    if preview.wouldChange == 0 then
                        ( { withPreview | busy = False, pending = Nothing, done = Just { label = action.label, changed = 0, skipped = preview.skipped } }, Cmd.none, Nothing )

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

        GotBulk (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else if ConfirmDialog.isOpen state.confirm then
                ( { state | busy = False, confirm = ConfirmDialog.setFailed error.problem state.confirm }, Cmd.none, Nothing )

            else
                ( { state | busy = False, pending = Nothing }, Cmd.none, Just (Notify Theme.Danger error.message) )

        GotBulk (Ok done) ->
            let
                ( dialog, dialogCmd ) =
                    ConfirmDialog.close state.confirm

                cleared =
                    ServerList.mapTable Table.clearSelection state.list

                ( next, cmd, out ) =
                    follow context address (ServerList.savedViews state.list) (ServerList.refresh cleared.state) { state | busy = False, pending = Nothing, confirm = dialog, done = Just done }
            in
            ( next
            , Cmd.batch [ cmd, Cmd.map ConfirmMsg dialogCmd, Cmd.map ListMsg cleared.cmd ]
            , case out of
                Nothing ->
                    Just (Notify Theme.Success (Copy.p l (String.fromInt done.changed ++ " saker endret.") (String.fromInt done.changed ++ " tickets changed.")))

                other ->
                    other
            )

        DismissDone ->
            ( { state | done = Nothing }, Cmd.none, Nothing )


applyBulk : Context -> State -> ( State, Cmd Msg, Maybe Out )
applyBulk context state =
    case state.pending of
        Nothing ->
            ( state, Cmd.none, Nothing )

        Just ( action, targetFields, _ ) ->
            ( { state | busy = True, writes = state.writes + 1 }
            , Api.write (Context.locale context)
                "POST"
                (context.keySeed ++ "-bulk-a" ++ String.fromInt state.writes)
                "/api/tickets/bulk"
                (E.object (targetFields ++ action.fields ++ [ ( "preview", E.bool False ) ]))
                (doneDecoder action.label)
                GotBulk
            , Nothing
            )


{-| The one place that turns what the list asks for into requests, the address and the
writes of its saved views. `before` is the views as they were.
-}
follow : Context -> String -> List SavedViews.SavedView -> ServerList.Step Int Ticket -> State -> ( State, Cmd Msg, Maybe Out )
follow context address before plan state =
    let
        l =
            Context.locale context

        fs =
            fields l (options state)

        next =
            ServerList.toQueryString plan.state

        urls =
            List.map (urlFor context state) plan.requests

        writes =
            case plan.save of
                Just saved ->
                    SavedViews.changes before saved |> List.indexedMap (writeView context state fs)

                Nothing ->
                    []
    in
    ( { state
        | list = plan.state
        , lastUrl = List.reverse urls |> List.head |> Maybe.withDefault state.lastUrl
        , writes = state.writes + List.length writes
      }
    , Cmd.batch
        (Cmd.map ListMsg plan.cmd
            :: List.map2 (\request url -> fetch l request url) plan.requests urls
            ++ writes
        )
    , if next /= address then
        Just (Address (Route.Tickets next))

      else
        Nothing
    )


writeView : Context -> State -> List (Rule.Field Ticket) -> Int -> SavedViews.Change -> Cmd Msg
writeView context state fs index change =
    let
        l =
            Context.locale context

        key =
            context.keySeed ++ "-view-" ++ String.fromInt (state.writes + index)

        rows =
            Remote.withDefault [] state.viewRows

        body view_ row =
            E.object
                [ ( "name", E.string view_.name )
                , ( "json", E.string (E.encode 0 (SavedViews.encode view_)) )
                , ( "params", E.string (paramsOf fs view_.rule) )
                , ( "shared", E.bool view_.isShared )
                , ( "pinned", E.bool False )
                , ( "version", E.int row.version )
                ]
    in
    case change of
        SavedViews.Created view_ ->
            Api.write l "POST" key "/api/views" (body view_ { version = 1 }) (D.succeed ()) ViewWritten

        SavedViews.Updated view_ ->
            case view_.key |> Maybe.andThen (\k -> List.head (List.filter (\row -> row.key == k) rows)) of
                Just row ->
                    Api.write l "PUT" key ("/api/views/" ++ row.key) (body view_ row) (D.succeed ()) ViewWritten

                Nothing ->
                    Cmd.none

        SavedViews.Deleted viewKey ->
            Api.write l "DELETE" key ("/api/views/" ++ viewKey) E.null (D.succeed ()) ViewWritten


filterIds : List String
filterIds =
    [ "status", "priority", "sla", "queue", "assignee", "topic", "type", "channel", "plan", "awaiting", "rating", "when", "tag" ]


urlFor : Context -> State -> ServerList.Request -> String
urlFor context state request =
    let
        l =
            Context.locale context
    in
    Api.listUrl "tickets" (fields l (options state)) filterIds [] request


fetch : Locale -> ServerList.Request -> String -> Cmd Msg
fetch l request url =
    Api.get l
        url
        (D.map2 ServerList.Answer (D.field "items" (D.list Tickets.ticket)) (D.map Just (D.field "total" D.int)))
        (GotList request)


{-| The filters of a list address (what follows the `?`), without paging.
-}
filterOf : String -> String
filterOf url =
    case String.split "?" url of
        _ :: rest :: _ ->
            rest

        _ ->
            ""


{-| The filter parameters of a rule, as a query string without the `?`.
-}
paramsOf : List (Rule.Field Ticket) -> Rule.Rule -> String
paramsOf fs rule =
    filterIds
        |> List.filterMap
            (\name ->
                case Rule.valuesOf fs name rule of
                    Just ((_ :: _) as values) ->
                        Just (Builder.string name (String.join "," values))

                    _ ->
                        Nothing
            )
        |> Builder.toQuery
        |> String.dropLeft 1


{-| A rule from a list of parameters (`status=open&assignee=none`): the system views
and the ones the older Views screen made keep their filters this way.
-}
ruleOfParams : List (Rule.Field Ticket) -> String -> Rule.Rule
ruleOfParams fs params =
    let
        known =
            List.filter (\name -> List.any (\f -> Rule.fieldId f == name) fs) filterIds

        pairs =
            String.split "&" params
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                if List.member name known && value /= "" then
                                    Just (condition name (String.split "," value))

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )

        condition name values =
            case values of
                [ one ] ->
                    Rule.is name one

                many ->
                    Rule.isAnyOf name many
    in
    Rule.allOf pairs


toSavedView : List (Rule.Field Ticket) -> ViewRow -> Maybe SavedViews.SavedView
toSavedView fs row =
    let
        base =
            if String.isEmpty row.json then
                Just (SavedViews.savedView row.name (ruleOfParams fs row.params))

            else
                D.decodeString SavedViews.decoder row.json |> Result.toMaybe
    in
    base
        |> Maybe.map (\v -> { v | name = row.name })
        |> Maybe.map (SavedViews.withKey row.key)
        |> Maybe.map
            (\v ->
                if row.shared then
                    SavedViews.asShared v

                else
                    v
            )
        |> Maybe.map
            (\v ->
                if row.mine then
                    v

                else
                    SavedViews.asLocked v
            )


viewsDecoder : D.Decoder (List ViewRow)
viewsDecoder =
    D.field "items"
        (D.list
            (D.map7 ViewRow
                (D.field "key" D.string)
                (D.field "name" D.string)
                (D.field "json" D.string)
                (D.field "params" D.string)
                (D.field "shared" D.bool)
                (D.field "mine" D.bool)
                (D.field "version" D.int)
            )
        )


skipDecoder : D.Decoder Skip
skipDecoder =
    D.map2 Skip (D.field "id" D.int) (D.field "reason" D.string)


previewDecoder : D.Decoder Preview
previewDecoder =
    D.map3 Preview
        (D.field "wouldChange" D.int)
        (D.field "wouldSendReplies" D.int)
        (D.field "skipped" (D.list skipDecoder))


doneDecoder : String -> D.Decoder Done
doneDecoder label =
    D.map2 (\changed skipped -> { label = label, changed = List.length changed, skipped = skipped })
        (D.field "changed" (D.list D.int))
        (D.field "skipped" (D.list skipDecoder))



-- OPTIONS AND FIELDS


type alias Options =
    { queues : List QueueInfo
    , topics : List Tickets.Topic
    , users : List Session.User
    , tags : List Tickets.Tag
    }


options : State -> Options
options state =
    { queues = Remote.withDefault [] state.queues
    , topics = Remote.withDefault [] state.topics
    , users = Remote.withDefault [] state.users
    , tags = Remote.withDefault [] state.tags
    }


choices : List ( String, String ) -> List Rule.Choice
choices =
    List.map (\( value, label ) -> { value = value, label = label })


fields : Locale -> Options -> List (Rule.Field Ticket)
fields l o =
    let
        pick label opts accessor id =
            Rule.choiceField id label (choices opts) accessor
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        named values =
            List.map (\v -> ( v, Copy.statusName l v )) values
    in
    [ pick (Copy.filterStatus l) (named [ "new", "open", "pending", "solved", "closed" ]) .status "status"
    , pick (Copy.filterPriority l) (List.map (\s -> ( s, Copy.priorityName l s )) [ "urgent", "high", "normal", "low" ]) .priority "priority"
    , pick (Copy.filterSla l) (List.map (\s -> ( s, Copy.slaName l s )) [ "breached", "atRisk", "paused", "ok" ]) .sla "sla"
    , pick (Copy.filterQueue l) (List.map (\q -> ( String.fromInt q.id, q.name )) o.queues) (.queueId >> String.fromInt) "queue"
    , pick (Copy.filterAssignee l)
        (( "me", Copy.mine l ) :: ( "none", Copy.unassigned l ) :: List.map (\u -> ( String.fromInt u.id, u.name )) o.users)
        (\t -> Maybe.withDefault "" (Maybe.map String.fromInt t.assigneeId))
        "assignee"
    , pick (Copy.Topic.reason l)
        (o.topics |> List.filter (\t -> t.parentId /= Nothing) |> List.map (\t -> ( String.fromInt t.id, Copy.Topic.name l t )))
        (.topicId >> Maybe.map String.fromInt >> Maybe.withDefault "")
        "topic"
    , pick (Copy.p l "Type" "Type")
        (List.map (\v -> ( v, v )) [ "question", "incident", "problem", "task" ])
        (\_ -> "")
        "type"
    , pick (Copy.p l "Kanal" "Channel") (List.map (\v -> ( v, v )) [ "email", "web", "chat", "phone" ]) .channel "channel"
    , pick (Copy.p l "Kundeplan" "Customer plan") (List.map (\v -> ( v, v )) [ "standard", "business", "enterprise" ]) (\_ -> "") "plan"
    , pick (Copy.p l "Venter på" "Awaiting") [ ( "agent", Copy.p l "Oss" "Us" ), ( "customer", Copy.p l "Kunden" "The customer" ) ] .waitingOn "awaiting"
    , pick (Copy.p l "Vurdering" "Rating") [ ( "bad", Copy.p l "Dårlig vurdering" "Bad rating" ) ] (\_ -> "") "rating"
    , pick (Copy.p l "Tidsrom" "Period")
        [ ( "pending3", Copy.p l "Venter over 3 dager" "Pending over 3 days" ), ( "solvedWeek", Copy.p l "Løst denne uken" "Solved this week" ) ]
        (\_ -> "")
        "when"
    , pick (Copy.p l "Merke" "Tag") (List.map (\g -> ( String.fromInt g.id, g.name )) o.tags) (\_ -> "") "tag"
    ]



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

        o =
            options state

        tickets =
            state.list

        canBulk =
            context.can "ticket.bulk"

        active =
            ServerList.activeView tickets
    in
    Layout.stack [ Layout.gap 16 ]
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
        , Layout.row [ Layout.gap 8, Layout.wrap, Layout.alignBaseline ]
            (ServerList.viewSavedViews ListMsg
                [ SavedViews.settings settings
                , SavedViews.remote state.viewRows
                , SavedViews.label (Copy.p l "Lagrede visninger" "Saved views")
                ]
                tickets
                :: shareControl context active
            )
        , case state.done of
            Just done ->
                doneView settings done

            Nothing ->
                Html.text ""
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fields l o), FilterBar.settings settings, FilterBar.ariaLabel (Copy.ticketList l) ]
            tickets
        , ServerList.viewTable ListMsg
            ([ Table.columns (columns settings)
             , Table.rowId Ids.int .id
             , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
             , Table.searchable
             , Table.searchPlaceholder (Copy.searchTickets l)
             , Table.ariaLabel (Copy.ticketList l)
             , Table.pageSizes [ 25, 50, 100 ]
             , Table.columnChooser
             , Table.settings settings
             , Table.emptyState [ EmptyState.title (Locale.pick l { nb = "Ingen saker passer", en = "No tickets match" }), EmptyState.settings settings ]
             , Table.rowActions (rowMenu l)
             , Table.toolbarActions (exportLink context state)
             ]
                ++ (if canBulk then
                        [ Table.maxSelection 5000, Table.bulkActions [ bulkMenu context state ] ]

                    else
                        []
                   )
            )
            tickets
        ]


shareControl : Context -> Maybe SavedViews.SavedView -> List (Html Msg)
shareControl context active =
    let
        l =
            Context.locale context
    in
    case active of
        Just v ->
            case ( v.key, v.isLocked, context.can "view.share" ) of
                ( Just key, False, True ) ->
                    [ Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id "share-view"
                        , Button.onClick (ShareView key (not v.isShared))
                        , Button.settings context.settings
                        ]
                        (if v.isShared then
                            Copy.p l "Slutt å dele visningen" "Stop sharing this view"

                         else
                            Copy.p l "Del visningen med teamet" "Share this view with the team"
                        )
                    ]

                _ ->
                    []

        Nothing ->
            []


rowMenu : Locale -> Ticket -> List (Menu.Item Msg)
rowMenu l t =
    [ Menu.link (Copy.p l "Åpne saken" "Open ticket") (Link.internal (Route.href (Route.Ticket t.id)))
    , Menu.link (Copy.p l "Åpne kunden" "Open customer") (Link.internal (Route.href (Route.Customer t.customerId)))
    ]


exportLink : Context -> State -> List (Html Msg)
exportLink context state =
    let
        l =
            Context.locale context
    in
    if context.can "ticket.export" && not (String.isEmpty state.lastUrl) then
        [ Button.view
            [ Button.secondary
            , Button.small
            , Button.id "export-tickets"
            , Button.icon Icon.download
            , Button.href (Link.serverFile { url = "/api/tickets/export.csv?" ++ filterOf state.lastUrl, fileName = "tickets.csv" })
            , Button.settings context.settings
            ]
            (Copy.p l "Eksporter alle (CSV)" "Export all (CSV)")
        ]

    else
        []


bulkMenu : Context -> State -> Html Msg
bulkMenu context state =
    let
        l =
            Context.locale context

        o =
            options state

        pick label fields_ =
            Menu.item label (BulkPick { label = label, fields = fields_ })

        statusItem status =
            pick (Copy.p l "Sett status: " "Set status: " ++ Copy.statusName l status) [ ( "action", E.string "status" ), ( "status", E.string status ) ]

        priorityItem priority =
            pick (Copy.p l "Sett prioritet: " "Set priority: " ++ Copy.priorityName l priority) [ ( "action", E.string "priority" ), ( "priority", E.string priority ) ]
    in
    Menu.view BulkMenuMsg
        [ Menu.label (Copy.p l "Massehandling" "Bulk action")
        , Menu.items
            ([ Menu.heading (Copy.p l "Tildel" "Assign")
             , pick (Copy.p l "Tildel meg" "Assign to me") [ ( "action", E.string "assign" ), ( "assigneeId", E.int context.user.id ) ]
             , pick (Copy.p l "Fjern ansvarlig" "Unassign") [ ( "action", E.string "assign" ), ( "assigneeId", E.null ) ]
             , Menu.heading (Copy.p l "Status" "Status")
             ]
                ++ List.map statusItem [ "open", "pending", "solved" ]
                ++ (Menu.heading (Copy.p l "Prioritet" "Priority") :: List.map priorityItem [ "urgent", "high", "normal", "low" ])
                ++ (Menu.heading (Copy.p l "Legg til merke" "Add tag")
                        :: List.map (\g -> pick g.name [ ( "action", E.string "addTag" ), ( "tagId", E.int g.id ) ]) o.tags
                   )
                ++ (Menu.heading (Copy.p l "Bruk makro (sender svar)" "Apply macro (sends a reply)")
                        :: List.map (\m -> pick m.name [ ( "action", E.string "macro" ), ( "macroId", E.int m.id ) ]) (Remote.withDefault [] state.macros)
                   )
            )
        , Menu.settings context.settings
        ]
        state.bulkMenu


doneView : Settings -> Done -> Html Msg
doneView settings done =
    let
        l =
            Settings.locale settings

        tone =
            if List.isEmpty done.skipped then
                Theme.Success

            else
                Theme.Warning
    in
    Layout.stack [ Layout.gap 8, Layout.id "bulk-result" ]
        [ Alert.view [ Alert.tone tone, Alert.onDismiss DismissDone, Alert.settings settings ]
            (done.label
                ++ ": "
                ++ Copy.p l (String.fromInt done.changed ++ " endret, " ++ String.fromInt (List.length done.skipped) ++ " hoppet over.") (String.fromInt done.changed ++ " changed, " ++ String.fromInt (List.length done.skipped) ++ " skipped.")
            )
        , if List.isEmpty done.skipped then
            Html.text ""

          else
            Html.ul [ Attr.id "bulk-skipped" ]
                (List.map (\s -> Html.li [] [ Html.a [ Attr.href (Route.href (Route.Ticket s.id)) ] [ Html.text ("#" ++ String.fromInt s.id) ], Html.text (": " ++ s.reason) ]) done.skipped)
        ]


{-| The confirmation of a bulk action that sends replies or changes more than 100 tickets.
-}
overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings
    in
    case state.pending of
        Just ( action, _, preview ) ->
            [ ConfirmDialog.view ConfirmMsg
                [ ConfirmDialog.tone Theme.Warning
                , ConfirmDialog.message (action.label ++ ": " ++ String.fromInt preview.wouldChange ++ " " ++ Copy.p l "saker" "tickets" ++ ".")
                , ConfirmDialog.consequences
                    (List.filterMap identity
                        [ Just (String.fromInt preview.wouldChange ++ " " ++ Copy.p l "saker endres" "tickets change")
                        , if preview.wouldSendReplies > 0 then
                            Just (String.fromInt preview.wouldSendReplies ++ " " ++ Copy.p l "kunder får et svar" "customers get a reply")

                          else
                            Nothing
                        , if List.isEmpty preview.skipped then
                            Nothing

                          else
                            Just (String.fromInt (List.length preview.skipped) ++ " " ++ Copy.p l "hoppes over" "are skipped")
                        ]
                    )
                , ConfirmDialog.confirmLabel (Copy.p l "Utfør" "Apply")
                , ConfirmDialog.typeToConfirm (String.fromInt preview.wouldChange)
                , ConfirmDialog.onConfirm ConfirmBulk
                , ConfirmDialog.onCancel CancelBulk
                , ConfirmDialog.settings settings
                ]
                state.confirm
                (Copy.p l "Utføre massehandlingen?" "Apply the bulk action?")
            ]

        Nothing ->
            []


columns : Settings -> List (Table.Column Ticket msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "id")
        "#"
        (\t -> Html.a [ Attr.href (Route.href (Route.Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id) ])
        [ Table.width 90, Table.sortNumber (.id >> toFloat) ]
    , Table.text (id "subject") (Locale.pick l { nb = "Emne", en = "Subject" }) .subject [ Table.minWidth 260 ]
    , Table.status (id "status") (Copy.filterStatus l) (\t -> ( Fmt.statusTone t.status, Copy.statusName l t.status )) [ Table.width 140 ]
    , Table.badge (id "priority") (Copy.priority l) (\t -> ( Fmt.priorityTone t.priority, Copy.priorityName l t.priority )) [ Table.width 110 ]
    , Table.badge (id "sla") (Copy.filterSla l) (Ui.slaCell settings) [ Table.width 200, Table.unsortable ]
    , Table.text (id "due") (Locale.pick l { nb = "Frist", en = "Due" }) (\t -> t.slaInfo.dueAt |> Maybe.map (Fmt.due settings) |> Maybe.withDefault "—") [ Table.width 130 ]
    , Table.text (id "queue") (Copy.queue l) .queue [ Table.width 120 ]
    , Table.text (id "assignee") (Copy.filterAssignee l) (\t -> Maybe.withDefault "—" t.assignee) [ Table.width 150 ]
    , Table.text (id "customer") (Copy.customer l) .customer [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 160 ]
    , Table.text (id "org") (Locale.pick l { nb = "Organisasjon", en = "Organisation" }) .org [ Table.width 170, Table.hiddenByDefault ]
    , Table.text (id "channel") (Locale.pick l { nb = "Kanal", en = "Channel" }) .channel [ Table.width 100, Table.hiddenByDefault, Table.unsortable ]
    , Table.text (id "topic") (Copy.Topic.reason l) (\t -> Maybe.withDefault "—" (Copy.Topic.ofTicket l t)) [ Table.width 190, Table.hiddenByDefault ]
    ]
