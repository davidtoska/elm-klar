module Page.MyQueue exposing (Msg(..), Out(..), State, init, open, update, view)

{-| My queue: the tickets an agent works, ordered by the next SLA due time, with keyboard
triage. `j` and `k` move through the list (the work queue), `a` takes the ticket, `s` moves
it to the next status and `o` opens it. The shortcuts are declared in `Main` (one list for
the whole application) and arrive here as `Assign`, `Advance` and `OpenSelected`.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Copy
import Dict
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Route
import Ui
import Url.Builder as Builder


type Out
    = Stay
    | Expired
    | Navigate Int


type Scope
    = Mine
    | Unassigned


type alias State =
    { queue : WorkQueue.State
    , scope : Scope
    , items : Remote (List Api.Ticket)
    , notice : Maybe ( Theme.Tone, String )
    , busy : Bool
    , writes : Int
    }


type Msg
    = QueueMsg WorkQueue.Msg
    | SetScope String
    | Got Scope (Result Api.Failure (List Api.Ticket))
    | Retry
    | Assign
    | Advance
    | OpenSelected
    | Changed Int (Result Api.Failure Api.Detail)
    | DismissNotice


init : State
init =
    { queue = WorkQueue.init "my-queue"
    , scope = Mine
    , items = Remote.NotAsked
    , notice = Nothing
    , busy = False
    , writes = 0
    }


open : Locale.Locale -> State -> ( State, Cmd Msg, Out )
open l state =
    ( { state | items = Remote.refresh state.items, notice = Nothing }, fetch l state.scope, Stay )


fetch : Locale.Locale -> Scope -> Cmd Msg
fetch l scope =
    Api.get l
        (Builder.absolute [ "api", "tickets" ]
            [ Builder.string "assignee"
                (case scope of
                    Mine ->
                        "me"

                    Unassigned ->
                        "none"
                )
            , Builder.string "status" "new,open,pending"
            , Builder.string "sort" "due"
            , Builder.string "dir" "asc"
            , Builder.int "pageSize" 100
            ]
        )
        (D.field "items" (D.list Api.ticket))
        (Got scope)


selected : State -> Maybe Api.Ticket
selected state =
    WorkQueue.selected Ids.int state.queue
        |> Maybe.andThen (\id -> Remote.toMaybe state.items |> Maybe.andThen (List.filter (\t -> t.id == id) >> List.head))


{-| The next step of the triage: new, open, pending, solved.
-}
nextStatus : String -> Maybe String
nextStatus status =
    case status of
        "new" ->
            Just "open"

        "open" ->
            Just "pending"

        "pending" ->
            Just "solved"

        _ ->
            Nothing



-- UPDATE


update : Locale.Locale -> Api.User -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l user seed msg state =
    case msg of
        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner state.queue
            in
            ( { state | queue = queue }, Cmd.map QueueMsg cmd, Stay )

        SetScope key ->
            let
                scope =
                    if key == "unassigned" then
                        Unassigned

                    else
                        Mine
            in
            ( { state | scope = scope, items = Remote.Loading, notice = Nothing, queue = WorkQueue.setSelected Ids.int Nothing state.queue }, fetch l scope, Stay )

        Got scope (Ok items) ->
            if scope == state.scope then
                ( { state | items = Remote.settle state.items (Ok items) }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        Got scope (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else if scope == state.scope then
                ( { state | items = Remote.settle state.items (Err error.problem) }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        Retry ->
            ( { state | items = Remote.refresh state.items }, fetch l state.scope, Stay )

        Assign ->
            case selected state of
                Just ticket ->
                    if ticket.assigneeId == Just user.id then
                        ( { state | notice = Just ( Theme.Info, Copy.p l "Saken er allerede din." "This ticket is already yours." ) }, Cmd.none, Stay )

                    else
                        write l seed state ticket { assignee = Just user.id, status = ticket.status }

                Nothing ->
                    ( state, Cmd.none, Stay )

        Advance ->
            case selected state |> Maybe.andThen (\t -> nextStatus t.status |> Maybe.map (\s -> ( t, s ))) of
                Just ( ticket, status ) ->
                    write l seed state ticket { assignee = ticket.assigneeId, status = status }

                Nothing ->
                    ( state, Cmd.none, Stay )

        OpenSelected ->
            case selected state of
                Just ticket ->
                    ( state, Cmd.none, Navigate ticket.id )

                Nothing ->
                    ( state, Cmd.none, Stay )

        Changed _ (Ok detail) ->
            let
                gone =
                    detail.ticket.status == "solved" || detail.ticket.status == "closed" || (state.scope == Mine && detail.ticket.assigneeId /= Just user.id) || (state.scope == Unassigned && detail.ticket.assigneeId /= Nothing)

                replace tickets =
                    if gone then
                        List.filter (\t -> t.id /= detail.ticket.id) tickets

                    else
                        List.map
                            (\t ->
                                if t.id == detail.ticket.id then
                                    detail.ticket

                                else
                                    t
                            )
                            tickets
            in
            ( { state
                | busy = False
                , items = Remote.map replace state.items
                , notice = Just ( Theme.Success, Copy.p l ("Sak #" ++ String.fromInt detail.ticket.id ++ " er oppdatert.") ("Ticket #" ++ String.fromInt detail.ticket.id ++ " updated.") )
              }
            , Cmd.none
            , Stay
            )

        Changed _ (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else if error.status == 409 && error.code == "conflict" then
                ( { state | busy = False, notice = Just ( Theme.Warning, Copy.conflict l ), items = Remote.refresh state.items }, fetch l state.scope, Stay )

            else
                -- A solve without a contact reason is refused on field `topic`: say so (S11).
                ( { state | busy = False, notice = Just ( Theme.Danger, Maybe.withDefault error.message (Dict.get "topic" error.fields) ) }, Cmd.none, Stay )

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, Stay )


write : Locale.Locale -> String -> State -> Api.Ticket -> { assignee : Maybe Int, status : String } -> ( State, Cmd Msg, Out )
write l seed state ticket change =
    if state.busy then
        ( state, Cmd.none, Stay )

    else
        let
            key =
                seed ++ "-q" ++ String.fromInt (state.writes + 1)

            body =
                E.object
                    [ ( "subject", E.string ticket.subject )
                    , ( "status", E.string change.status )
                    , ( "priority", E.string ticket.priority )
                    , ( "queueId", E.int ticket.queueId )
                    , ( "assigneeId", Maybe.map E.int change.assignee |> Maybe.withDefault E.null )
                    , ( "tags", E.list (.id >> E.int) ticket.tags )
                    , ( "version", E.int ticket.version )
                    , ( "waitingOn"
                      , -- Triage by key means "I answered, now the customer's turn"; the ticket page asks whom.
                        if change.status == "pending" && ticket.status /= "pending" then
                            E.string "customer"

                        else
                            E.string ""
                      )
                    ]
        in
        ( { state | busy = True, writes = state.writes + 1, notice = Nothing }
        , Api.write l "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) body Api.detail (Changed ticket.id)
        , Stay
        )



-- VIEW


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings

        count =
            Remote.toMaybe state.items |> Maybe.map List.length
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Min kø" "My queue")
            , PageHeader.subtitle (Copy.p l "Sortert etter neste SLA-frist. Tastatur: j og k flytter, a tar saken, s setter neste status, o åpner." "Ordered by the next SLA due time. Keys: j and k move, a takes the ticket, s sets the next status, o opens it.")
            , PageHeader.badges (count |> Maybe.map (\n -> [ Badge.status Theme.Neutral (String.fromInt n) ]) |> Maybe.withDefault [])
            ]
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , SegmentedControl.view
            [ SegmentedControl.id "queue-scope"
            , SegmentedControl.settings settings
            , SegmentedControl.label (Copy.p l "Visning" "Show")
            , SegmentedControl.labelHidden
            , SegmentedControl.options
                [ SegmentedControl.option "mine" (Copy.p l "Mine saker" "Assigned to me")
                , SegmentedControl.option "unassigned" (Copy.p l "Ikke tildelt" "Unassigned")
                ]
            , SegmentedControl.selected
                (case state.scope of
                    Mine ->
                        "mine"

                    Unassigned ->
                        "unassigned"
                )
            , SegmentedControl.onChange SetScope
            ]
        , WorkQueue.view QueueMsg
            [ WorkQueue.searchable, WorkQueue.onRetry Retry, WorkQueue.settings settings ]
            { label = Copy.p l "Mine saker etter frist" "My tickets by due time"
            , items = state.items
            , ids = Ids.int
            , id = .id
            , title = \t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject
            , summary = \t -> t.customer ++ " · " ++ Copy.statusName l t.status ++ " · " ++ Fmt.nextDue settings t
            , detail = ticketPane settings user state
            }
            state.queue
        ]


ticketPane : Settings -> Api.User -> State -> Api.Ticket -> Html Msg
ticketPane settings user state ticket =
    let
        l =
            Settings.locale settings

        mine =
            ticket.assigneeId == Just user.id
    in
    Layout.stack [ Layout.gap 12 ]
        [ Text.headingAt 2 ("#" ++ String.fromInt ticket.id ++ " " ++ ticket.subject)
        , Layout.row [ Layout.gap 8, Layout.wrap ]
            [ Badge.status (Fmt.statusTone ticket.status) (Copy.statusName l ticket.status)
            , Badge.status (Fmt.priorityTone ticket.priority) (Copy.priorityName l ticket.priority)
            , Ui.slaChip settings ticket
            ]
        , DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.customer l) ticket.customer
            , DescriptionList.text (Copy.queue l) ticket.queue
            , DescriptionList.maybe (Copy.filterAssignee l) ticket.assignee
            , DescriptionList.text (Copy.p l "Neste frist" "Next due") (Fmt.nextDue settings ticket)
            , DescriptionList.text (Copy.created l) (Fmt.dateTime settings ticket.createdAt)
            ]
        , Layout.row [ Layout.gap 8, Layout.wrap ]
            [ Button.view
                [ Button.secondary, Button.id "queue-assign", Button.onClick Assign, Button.disabled (mine || state.busy), Button.settings settings ]
                (Copy.p l "Ta saken (a)" "Take it (a)")
            , case nextStatus ticket.status of
                Just status ->
                    Button.view
                        [ Button.primary, Button.id "queue-status", Button.onClick Advance, Button.disabled state.busy, Button.loading state.busy, Button.settings settings ]
                        (Copy.p l ("Sett til " ++ String.toLower (Copy.statusName l status) ++ " (s)") ("Mark " ++ String.toLower (Copy.statusName l status) ++ " (s)"))

                Nothing ->
                    Html.text ""
            , Html.a [ Attr.href (Route.href (Route.Ticket ticket.id)), Attr.id "queue-open" ] [ Html.text (Copy.p l "Åpne saken (o)" "Open ticket (o)") ]
            ]
        ]
