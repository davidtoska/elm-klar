module Page.Customers exposing (Msg, Out(..), State, init, openDetail, openList, update, viewDetail, viewList)

{-| The customer list (server paging, search and sorting through `ServerList`) and the
customer detail with its tickets.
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
import Json.Decode as D
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Url.Builder as Builder


type Out
    = Stay
    | Expired
    | Address String


type alias State =
    { list : ServerList.State Int Api.Customer
    , id : Int
    , customer : Remote Api.Customer
    , tickets : Remote (List Api.Ticket)
    , table : Table.State Int
    }


type Msg
    = ListMsg (ServerList.Msg Api.Customer)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Api.Customer))
    | GotCustomer Int (Result Api.Failure Api.Customer)
    | GotTickets Int (Result Api.Failure (Api.Page Api.Ticket))
    | TableMsg Table.Msg
    | Retry


init : State
init =
    { list = (ServerList.init "customers" []).state
    , id = 0
    , customer = Remote.NotAsked
    , tickets = Remote.NotAsked
    , table = Table.init "customer-tickets"
    }



-- LOADING


openList : Locale -> String -> State -> ( State, Cmd Msg, Out )
openList l query state =
    let
        plan =
            if ServerList.toQueryString state.list == query && Remote.toMaybe (ServerList.rows state.list) /= Nothing && not (Remote.isFailed (ServerList.rows state.list)) then
                ServerList.refresh state.list

            else
                let
                    fromAddress =
                        ServerList.fromQueryString query state.list
                in
                if List.isEmpty fromAddress.requests then
                    ServerList.refresh fromAddress.state

                else
                    fromAddress
    in
    follow l query plan state


openDetail : Locale -> Int -> State -> ( State, Cmd Msg, Out )
openDetail l id state =
    ( { state | id = id, customer = Remote.Loading, tickets = Remote.Loading }
    , Cmd.batch
        [ Api.get l ("/api/customers/" ++ String.fromInt id) Api.customer (GotCustomer id)
        , Api.get l
            (Builder.absolute [ "api", "tickets" ] [ Builder.int "customer" id, Builder.int "pageSize" 100, Builder.string "sort" "created", Builder.string "dir" "desc" ])
            (Api.page Api.ticket)
            (GotTickets id)
        ]
    , Stay
    )


follow : Locale -> String -> ServerList.Step Int Api.Customer -> State -> ( State, Cmd Msg, Out )
follow l current plan state =
    let
        query =
            ServerList.toQueryString plan.state
    in
    ( { state | list = plan.state }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch l) plan.requests)
    , if query /= current then
        Address query

      else
        Stay
    )


fetch : Locale -> ServerList.Request -> Cmd Msg
fetch l request =
    Api.get l
        (Api.listUrl "customers" [] [] [] request)
        (D.map2 ServerList.Answer (D.field "items" (D.list Api.customer)) (D.map Just (D.field "total" D.int)))
        (GotList request)



-- UPDATE


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l current msg state =
    case msg of
        ListMsg inner ->
            follow l current (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow l current (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                follow l current (ServerList.update (ServerList.got request (Err error.problem)) state.list) state

        GotCustomer id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | customer = Remote.settle state.customer (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok customer ->
                        ( { state | customer = Remote.settle state.customer (Ok customer) }, Cmd.none, Stay )

        GotTickets id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | tickets = Remote.settle state.tickets (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok page ->
                        ( { state | tickets = Remote.settle state.tickets (Ok page.items) }, Cmd.none, Stay )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Stay )

        Retry ->
            openDetail l state.id { state | customer = Remote.refresh state.customer, tickets = Remote.refresh state.tickets }


unauthorized : Api.Failure -> Out
unauthorized error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay



-- VIEW


viewList : Settings -> Bool -> State -> Html Msg
viewList settings canWrite state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.customersTitle l)
            , PageHeader.badges
                (ServerList.total state.list
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                (if canWrite then
                    [ Html.a [ Attr.id "customer-new", Attr.href (Route.href Route.CustomerNew) ] [ Html.text (Text.newCustomerTitle l) ] ]

                 else
                    []
                )
            ]
        , ServerList.viewTable ListMsg
            [ Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchCustomers l)
            , Table.ariaLabel (Copy.customerList l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.noCustomersMatch l), EmptyState.settings settings ]
            ]
            state.list
        ]


columns : Settings -> List (Table.Column Api.Customer msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "name")
        (Copy.nameLabel l)
        (\c -> Html.a [ Attr.href (Route.href (Route.Customer c.id)) ] [ Html.text c.name ])
        [ Table.minWidth 200, Table.sortText .name ]
    , Table.text (id "email") (Copy.email l) .email [ Table.minWidth 220 ]
    , Table.custom (id "org")
        (Copy.org l)
        (\c -> Html.a [ Attr.href (Route.href (Route.Organisation c.orgId)) ] [ Html.text c.org ])
        [ Table.minWidth 180, Table.sortText .org ]
    , Table.int (id "tickets") (Copy.ticketCount l) .tickets [ Table.width 100 ]
    , Table.int (id "open") (Copy.openCount l) .open [ Table.width 100, Table.unsortable ]
    ]


viewDetail : Settings -> Bool -> State -> Html Msg
viewDetail settings canWrite state =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe state.customer |> Maybe.map .name |> Maybe.withDefault (Route.title l (Route.Customer state.id))
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href (Route.Customers ""), label = Copy.backToCustomers l }
            , PageHeader.actions
                (if canWrite then
                    [ Html.a [ Attr.id "customer-edit", Attr.href (Route.href (Route.CustomerEdit state.id)) ] [ Html.text (Text.editCustomer l) ] ]

                 else
                    []
                )
            ]
        , Layout.stack [ Layout.gap 16, Layout.id "customer-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "customer-region", RemoteView.loadingLabel (Copy.loadingCustomer l), RemoteView.settings settings ]
                state.customer
                (\customer ->
                    [ Card.view [ Card.title (Copy.details l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l customer.tickets customer.open) ]
                        [ DescriptionList.view [ DescriptionList.settings settings ]
                            [ DescriptionList.text (Copy.nameLabel l) customer.name
                            , DescriptionList.text (Copy.email l) customer.email
                            , DescriptionList.text (Copy.phone l) customer.phone
                            , DescriptionList.text (Copy.language l) (String.toUpper customer.language)
                            , DescriptionList.html (Copy.org l) (Html.a [ Attr.href (Route.href (Route.Organisation customer.orgId)) ] [ Html.text customer.org ])
                            ]
                        ]
                    , Layout.stack [ Layout.gap 8 ]
                        [ Text.headingAt 2 (Copy.ticketsOf l)
                        , Table.view TableMsg
                            [ Table.columns (ticketColumns settings)
                            , Table.remote state.tickets
                            , Table.rowId Ids.int .id
                            , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
                            , Table.ariaLabel (Copy.ticketsOfCustomer l)
                            , Table.onRetry Retry
                            , Table.settings settings
                            , Table.emptyState [ EmptyState.title (Copy.noTicketsForCustomer l), EmptyState.settings settings ]
                            ]
                            state.table
                        ]
                    ]
                )
            )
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
