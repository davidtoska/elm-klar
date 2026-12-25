module Page.Customer exposing (Msg, Out(..), State, init, open, update, view)

{-| The customer page (screen 9): facts, four stat tiles and the tabs Tickets (a client
table, the customer's newest 200 tickets, then a link to the filtered list), Activity (a
`Timeline` of tickets and ratings) and Notes (an `InlineEdit`).
-}

import Api
import Api.Tickets as Api
import Copy
import Copy.CustomerForm as Text
import Copy.Customers as Copy
import Copy.Session as Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Time
import Url
import Url.Builder as Builder


type Out
    = Stay
    | Expired


type Tab
    = TicketsTab
    | ActivityTab
    | NotesTab


type alias State =
    { id : Int
    , detail : Remote Api.CustomerDetail
    , tickets : Remote (Api.Page Api.Ticket)
    , table : Table.State Int
    , tabs : Tabs.State Tab
    , notes : InlineEdit.State
    , writes : Int
    , key : Maybe String
    }


type Msg
    = GotCustomer Int (Result Api.Failure Api.CustomerDetail)
    | GotTickets Int (Result Api.Failure (Api.Page Api.Ticket))
    | TableMsg Table.Msg
    | TabsMsg (Tabs.Msg Tab)
    | NotesMsg InlineEdit.Msg
    | NotesSaved (Result Api.Failure Api.Customer)
    | Retry


init : State
init =
    { id = 0
    , detail = Remote.NotAsked
    , tickets = Remote.NotAsked
    , table = Table.init "customer-tickets"
    , tabs = Tabs.init "customer-tabs" TicketsTab
    , notes = InlineEdit.init "customer-notes" ""
    , writes = 0
    , key = Nothing
    }


open : Locale -> Int -> State -> ( State, Cmd Msg, Out )
open l id state =
    ( { state | id = id, detail = Remote.Loading, tickets = Remote.Loading, key = Nothing }
    , Cmd.batch
        [ Api.get l ("/api/customers/" ++ String.fromInt id) Api.customerDetail (GotCustomer id)
        , Api.get l
            (Builder.absolute [ "api", "tickets" ] [ Builder.int "customer" id, Builder.int "pageSize" ticketLimit, Builder.string "sort" "created", Builder.string "dir" "desc" ])
            (Api.page Api.ticket)
            (GotTickets id)
        ]
    , Stay
    )


ticketLimit : Int
ticketLimit =
    200


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        GotCustomer id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | detail = Remote.settle state.detail (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok detail ->
                        ( { state | detail = Remote.settle state.detail (Ok detail), notes = InlineEdit.setValue detail.customer.notes state.notes }, Cmd.none, Stay )

        GotTickets id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | tickets = Remote.settle state.tickets (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok page ->
                        ( { state | tickets = Remote.settle state.tickets (Ok page) }, Cmd.none, Stay )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Stay )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }, Cmd.map TabsMsg cmd, Stay )

        NotesMsg inner ->
            let
                ( notes, cmd ) =
                    InlineEdit.update inner state.notes

                starts =
                    InlineEdit.isSaving notes && not (InlineEdit.isSaving state.notes)
            in
            case ( starts, InlineEdit.pending notes, Remote.toMaybe state.detail ) of
                ( True, Just text, Just detail ) ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( seed ++ "-notes-" ++ String.fromInt (state.writes + 1), state.writes + 1 )
                    in
                    ( { state | notes = notes, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map NotesMsg cmd
                        , Api.write l "PUT" key ("/api/customers/" ++ String.fromInt state.id) (encode text detail.customer) Api.customer NotesSaved
                        ]
                    , Stay
                    )

                _ ->
                    ( { state | notes = notes }, Cmd.map NotesMsg cmd, Stay )

        NotesSaved (Ok saved) ->
            ( { state
                | notes = InlineEdit.saved state.notes
                , key = Nothing
                , detail = Remote.map (\d -> { d | customer = saved }) state.detail
              }
            , Cmd.none
            , Stay
            )

        NotesSaved (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                ( { state | notes = InlineEdit.failed error.problem state.notes, key = Nothing }, Cmd.none, Stay )

        Retry ->
            open l state.id { state | detail = Remote.refresh state.detail, tickets = Remote.refresh state.tickets }


encode : String -> Api.Customer -> E.Value
encode notes c =
    E.object
        [ ( "name", E.string c.name )
        , ( "email", E.string c.email )
        , ( "phone", E.string c.phone )
        , ( "orgId", E.int c.orgId )
        , ( "language", E.string c.language )
        , ( "notes", E.string notes )
        , ( "blocked", E.bool c.blocked )
        , ( "version", E.int c.version )
        ]


unauthorized : Api.Failure -> Out
unauthorized error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay



-- VIEW


view : Settings -> Bool -> State -> Html Msg
view settings canWrite state =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe state.detail |> Maybe.map (.customer >> .name) |> Maybe.withDefault (Route.title l (Route.Customer state.id))
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href (Route.Customers ""), label = Copy.backToCustomers l }
             , PageHeader.actions
                (if canWrite && not (Remote.isFailed state.detail) then
                    [ Html.a [ Attr.id "customer-edit", Attr.href (Route.href (Route.CustomerEdit state.id)) ] [ Html.text (Text.editCustomer l) ] ]

                 else
                    []
                )
             ]
                ++ (case Remote.toMaybe state.detail of
                        Just d ->
                            if d.customer.blocked then
                                [ PageHeader.badges [ Badge.status Theme.Danger (Copy.p l "Blokkert" "Blocked") ] ]

                            else
                                []

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4, Layout.id "customer-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "customer-region", RemoteView.loadingLabel (Copy.loadingCustomer l), RemoteView.settings settings ]
                state.detail
                (\detail ->
                    [ statRow settings detail
                    , facts settings detail.customer
                    , Tabs.view TabsMsg
                        [ Tabs.ariaLabel (Copy.p l "Kundens faner" "Customer tabs")
                        , Tabs.settings settings
                        , Tabs.tabs
                            [ Tabs.tab TicketsTab (Copy.ticketsOf l) |> Tabs.withPanel (\_ -> ticketsPanel settings state)
                            , Tabs.tab ActivityTab (Copy.p l "Aktivitet" "Activity") |> Tabs.withPanel (\_ -> activityPanel settings state)
                            , Tabs.tab NotesTab (Copy.p l "Notater" "Notes") |> Tabs.withPanel (\_ -> notesPanel settings canWrite state)
                            ]
                        ]
                        state.tabs
                    ]
                )
            )
        ]


statRow : Settings -> Api.CustomerDetail -> Html Msg
statRow settings d =
    let
        l =
            Settings.locale settings
    in
    Stat.row
        [ Stat.view [ Stat.label (Copy.p l "Saker" "Tickets"), Stat.int d.customer.tickets, Stat.id "customer-stat-tickets", Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.p l "Åpne" "Open"), Stat.int d.customer.open, Stat.id "customer-stat-open", Stat.settings settings ]
        , Stat.view
            ([ Stat.label (Copy.p l "Kundetilfredshet" "CSAT"), Stat.id "customer-stat-csat", Stat.settings settings ]
                ++ (case d.csatAverage of
                        Just avg ->
                            [ Stat.decimal 1 avg, Stat.unit "/ 5", Stat.caption (Copy.counted l d.csatCount { nb = ( "vurdering", "vurderinger" ), en = ( "rating", "ratings" ) }) ]

                        Nothing ->
                            [ Stat.value "–", Stat.caption (Copy.p l "Ingen vurderinger" "No ratings") ]
                   )
            )
        , Stat.view
            [ Stat.label (Copy.p l "Gjenåpnet" "Reopen rate")
            , Stat.decimal 0 (d.reopenRate * 100)
            , Stat.unit "%"
            , Stat.id "customer-stat-reopen"
            , Stat.settings settings
            ]
        ]


facts : Settings -> Api.Customer -> Html Msg
facts settings customer =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.details l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l customer.tickets customer.open) ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.nameLabel l) customer.name
            , DescriptionList.text (Copy.email l) customer.email
            , DescriptionList.text (Copy.phone l) customer.phone
            , DescriptionList.text (Copy.language l) (String.toUpper customer.language)
            , DescriptionList.html (Copy.org l) (Html.a [ Attr.href (Route.href (Route.Organisation customer.orgId)) ] [ Html.text customer.org ])
            , DescriptionList.text (Copy.created l) (Fmt.dateTime settings customer.createdAt)
            , DescriptionList.text (Copy.p l "Siste kontakt" "Last contact")
                (customer.lastContactAt |> Maybe.map (Fmt.dateTime settings) |> Maybe.withDefault "–")
            ]
        ]


ticketsPanel : Settings -> State -> Html Msg
ticketsPanel settings state =
    let
        l =
            Settings.locale settings

        more =
            case state.tickets of
                Remote.Loaded page ->
                    if page.total > List.length page.items then
                        [ Html.a [ Attr.id "customer-all-tickets", Attr.href (Route.href (Route.Tickets ("search=" ++ Url.percentEncode (Remote.toMaybe state.detail |> Maybe.map (.customer >> .email) |> Maybe.withDefault "")))) ]
                            [ Html.text (Copy.p l ("Se alle " ++ String.fromInt page.total ++ " sakene") ("See all " ++ String.fromInt page.total ++ " tickets")) ]
                        ]

                    else
                        []

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 2 ]
        (Table.view TableMsg
            [ Table.columns (ticketColumns settings)
            , Table.remote (Remote.map .items state.tickets)
            , Table.rowId Ids.int .id
            , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
            , Table.ariaLabel (Copy.ticketsOfCustomer l)
            , Table.onRetry Retry
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.noTicketsForCustomer l), EmptyState.settings settings ]
            ]
            state.table
            :: more
        )


activityPanel : Settings -> State -> Html Msg
activityPanel settings state =
    let
        l =
            Settings.locale settings

        events page =
            List.concatMap (eventsOf settings) page.items
                |> List.sortBy (\( time, _ ) -> negate (toFloat time))
                |> List.map Tuple.second
    in
    Timeline.viewRemote
        [ Timeline.emptyTitle (Copy.noTicketsForCustomer l), Timeline.maxHeight 480, Timeline.settings settings ]
        (Remote.map events state.tickets)


eventsOf : Settings -> Api.Ticket -> List ( Int, Timeline.Event msg )
eventsOf settings t =
    let
        l =
            Settings.locale settings

        label =
            "#" ++ String.fromInt t.id ++ " " ++ t.subject

        key suffix =
            "ticket-" ++ String.fromInt t.id ++ "–" ++ suffix

        millis =
            Time.posixToMillis
    in
    [ ( millis t.createdAt
      , Timeline.event (key "opened") t.createdAt (Copy.p l "Åpnet " "Opened " ++ label)
            |> Timeline.withHref (Route.href (Route.Ticket t.id))
      )
    ]
        ++ (case t.resolvedAt of
                Just at ->
                    [ ( millis at
                      , Timeline.event (key "solved") at (Copy.p l "Løst " "Solved " ++ label)
                            |> Timeline.withTone Theme.Success
                            |> Timeline.withHref (Route.href (Route.Ticket t.id))
                      )
                    ]

                Nothing ->
                    []
           )
        ++ (case t.csat of
                Just score ->
                    [ ( millis (Maybe.withDefault t.updatedAt t.resolvedAt) + 1
                      , Timeline.event (key "rated") (Maybe.withDefault t.updatedAt t.resolvedAt) (Copy.p l "Vurdering " "Rated " ++ String.fromInt score ++ "/5 " ++ label)
                            |> Timeline.withTone
                                (if score <= 2 then
                                    Theme.Danger

                                 else
                                    Theme.Neutral
                                )
                            |> Timeline.withDescription t.csatComment
                      )
                    ]

                Nothing ->
                    []
           )


notesPanel : Settings -> Bool -> State -> Html Msg
notesPanel settings canWrite state =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.p l "Notater" "Notes"), Card.headingLevel 2, Card.id "customer-notes-card" ]
        [ InlineEdit.view NotesMsg
            [ InlineEdit.ariaLabel (Copy.p l "Notater om kunden" "Notes about the customer")
            , InlineEdit.multiline
            , InlineEdit.emptyText (Copy.p l "Ingen notater ennå" "No notes yet")
            , InlineEdit.maxLength 2000
            , InlineEdit.disabled (not canWrite)
            , InlineEdit.settings settings
            ]
            state.notes
        ]


ticketColumns : Settings -> List (Table.Column Api.Ticket msg)
ticketColumns settings =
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
    , Table.text (id "subject") (Copy.subject l) .subject [ Table.minWidth 240 ]
    , Table.status (id "status") (Copy.filterStatus l) (\t -> ( Fmt.statusTone t.status, Copy.statusName l t.status )) [ Table.width 140 ]
    , Table.badge (id "priority") (Copy.priority l) (\t -> ( Fmt.priorityTone t.priority, Copy.priorityName l t.priority )) [ Table.width 110 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 170 ]
    ]
