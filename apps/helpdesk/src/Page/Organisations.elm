module Page.Organisations exposing (Msg, Out(..), State, init, openDetail, openList, update, viewDetail, viewList)

{-| The organisation list (plan filter, search, sorting) and the organisation detail with
its plan and customers.
-}

import Api
import Api.Session as Session
import Copy
import Copy.Customers as Copy
import Copy.Session as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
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
    { list : ServerList.State Int Api.Organisation
    , id : Int
    , organisation : Remote Api.Organisation
    , customers : Remote (List Api.Customer)
    , table : Table.State Int
    , managers : Remote (List Session.User)
    , waiting : Maybe String
    , lastUrl : String
    }


type Msg
    = ListMsg (ServerList.Msg Api.Organisation)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Api.Organisation))
    | GotOrganisation Int (Result Api.Failure Api.Organisation)
    | GotCustomers Int (Result Api.Failure (Api.Page Api.Customer))
    | TableMsg Table.Msg
    | GotManagers (Result Api.Failure (List Session.User))
    | Retry


init : State
init =
    { list = (ServerList.init "organisations" []).state
    , id = 0
    , organisation = Remote.NotAsked
    , customers = Remote.NotAsked
    , table = Table.init "organisation-customers"
    , managers = Remote.NotAsked
    , waiting = Nothing
    , lastUrl = ""
    }


plans : List String
plans =
    [ "standard", "business", "enterprise" ]


filterIds : List String
filterIds =
    [ "plan", "breached", "manager" ]


fields : Locale -> Remote (List Session.User) -> List (Rule.Field Api.Organisation)
fields l managers =
    [ Rule.choiceField "plan" (Copy.plan l) (List.map (\value -> { value = value, label = Copy.planName l value }) plans) .plan
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "breached"
        (Copy.p l "Brutt SLA nå" "Has breached tickets")
        [ { value = "true", label = Copy.p l "Ja" "Yes" } ]
        (\o ->
            if o.breached > 0 then
                "true"

            else
                ""
        )
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "manager"
        (Copy.p l "Kundeansvarlig" "Account manager")
        (Remote.toMaybe managers |> Maybe.withDefault [] |> List.map (\u -> { value = String.fromInt u.id, label = u.name }))
        (\o -> o.accountManagerId |> Maybe.map String.fromInt |> Maybe.withDefault "")
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    ]



-- LOADING


openList : Locale -> String -> State -> ( State, Cmd Msg, Out )
openList l query state =
    case state.managers of
        Remote.Loaded _ ->
            openNow l query state

        _ ->
            -- the manager filter's choices come first, so a pasted address keeps its filter
            ( { state | waiting = Just query, managers = Remote.Loading }
            , Api.get l "/api/users" Session.users GotManagers
            , Stay
            )


openNow : Locale -> String -> State -> ( State, Cmd Msg, Out )
openNow l query state =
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
    ( { state | id = id, organisation = Remote.Loading, customers = Remote.Loading }
    , Cmd.batch
        [ Api.get l ("/api/organisations/" ++ String.fromInt id) Api.organisation (GotOrganisation id)
        , Api.get l
            (Builder.absolute [ "api", "customers" ] [ Builder.int "org" id, Builder.int "pageSize" 100 ])
            (Api.page Api.customer)
            (GotCustomers id)
        ]
    , Stay
    )


follow : Locale -> String -> ServerList.Step Int Api.Organisation -> State -> ( State, Cmd Msg, Out )
follow l current plan state =
    let
        query =
            ServerList.toQueryString plan.state

        urls =
            List.map (url l state) plan.requests
    in
    ( { state | list = plan.state, lastUrl = List.reverse urls |> List.head |> Maybe.withDefault state.lastUrl }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map2 (fetch l) plan.requests urls)
    , if query /= current then
        Address query

      else
        Stay
    )


url : Locale -> State -> ServerList.Request -> String
url l state request =
    Api.listUrl "organisations" (fields l state.managers) filterIds [] request


fetch : Locale -> ServerList.Request -> String -> Cmd Msg
fetch l request address =
    Api.get l
        address
        (D.map2 ServerList.Answer (D.field "items" (D.list Api.organisation)) (D.map Just (D.field "total" D.int)))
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

        GotOrganisation id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | organisation = Remote.settle state.organisation (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok organisation ->
                        ( { state | organisation = Remote.settle state.organisation (Ok organisation) }, Cmd.none, Stay )

        GotCustomers id result ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Err error ->
                        ( { state | customers = Remote.settle state.customers (Err error.problem) }, Cmd.none, unauthorized error )

                    Ok page ->
                        ( { state | customers = Remote.settle state.customers (Ok page.items) }, Cmd.none, Stay )

        GotManagers result ->
            let
                loaded =
                    { state | managers = Remote.Loaded (Result.withDefault [] result), waiting = Nothing }
            in
            case state.waiting of
                Just query ->
                    openNow l query loaded

                Nothing ->
                    ( loaded, Cmd.none, Stay )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Stay )

        Retry ->
            openDetail l state.id { state | organisation = Remote.refresh state.organisation, customers = Remote.refresh state.customers }


unauthorized : Api.Failure -> Out
unauthorized error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay



-- VIEW


planBadge : Locale -> String -> Html msg
planBadge l plan =
    Badge.status
        (if plan == "enterprise" then
            Theme.Primary

         else
            Theme.Neutral
        )
        (Copy.planName l plan)


viewList : Settings -> State -> Html Msg
viewList settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.organisationsTitle l)
            , PageHeader.badges
                (ServerList.total state.list
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                    |> Maybe.withDefault []
                )
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fields l state.managers), FilterBar.settings settings, FilterBar.ariaLabel (Copy.organisationList l) ]
            state.list
        , ServerList.viewTable ListMsg
            [ Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchOrganisations l)
            , Table.ariaLabel (Copy.organisationList l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.noOrganisationsMatch l), EmptyState.settings settings ]
            ]
            state.list
        ]


columns : Settings -> List (Table.Column Api.Organisation msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "name")
        (Copy.nameLabel l)
        (\o -> Html.a [ Attr.href (Route.href (Route.Organisation o.id)) ] [ Html.text o.name ])
        [ Table.minWidth 220, Table.sortText .name ]
    , Table.badge (id "plan") (Copy.plan l) (\o -> ( planTone o.plan, Copy.planName l o.plan )) [ Table.width 140 ]
    , Table.text (id "domain") (Copy.domain l) .domain [ Table.minWidth 200, Table.unsortable ]
    , Table.money (id "mrr") (Copy.p l "MRR" "MRR") .mrr [ Table.width 150 ]
    , Table.int (id "customers") (Copy.customerCount l) .customers [ Table.width 110 ]
    , Table.int (id "open") (Copy.openCount l) .open [ Table.width 100 ]
    , Table.int (id "breached") (Copy.p l "Brutt (30 d)" "Breached (30 d)") .breached [ Table.width 130, Table.unsortable ]
    , Table.text (id "csat") (Copy.p l "CSAT (90 d)" "CSAT (90 d)") (\o -> o.csat |> Maybe.map (\share -> Format.percent l 0 (share / 100)) |> Maybe.withDefault "-") [ Table.width 120, Table.unsortable ]
    , Table.text (id "manager") (Copy.p l "Kundeansvarlig" "Account manager") (\o -> Maybe.withDefault "-" o.accountManager) [ Table.minWidth 160 ]
    ]


planTone : String -> Theme.Tone
planTone plan =
    if plan == "enterprise" then
        Theme.Primary

    else
        Theme.Neutral


viewDetail : Settings -> State -> Html Msg
viewDetail settings state =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe state.organisation |> Maybe.map .name |> Maybe.withDefault (Route.title l (Route.Organisation state.id))
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title title, PageHeader.backLink { href = Route.href (Route.Organisations ""), label = Copy.backToOrganisations l } ]
                ++ (case Remote.toMaybe state.organisation of
                        Just organisation ->
                            [ PageHeader.badges [ planBadge l organisation.plan ] ]

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4, Layout.id "organisation-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "organisation-region", RemoteView.loadingLabel (Copy.loadingOrganisation l), RemoteView.settings settings ]
                state.organisation
                (\organisation ->
                    [ Card.view [ Card.title (Copy.details l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l organisation.tickets organisation.open) ]
                        [ DescriptionList.view [ DescriptionList.settings settings ]
                            [ DescriptionList.text (Copy.nameLabel l) organisation.name
                            , DescriptionList.html (Copy.plan l) (planBadge l organisation.plan)
                            , DescriptionList.text (Copy.domain l) organisation.domain
                            , DescriptionList.text (Copy.customerCount l) (String.fromInt organisation.customers)
                            ]
                        ]
                    , Layout.stack [ Layout.gap 2 ]
                        [ Text.headingAt 2 (Copy.customersOf l)
                        , Table.view TableMsg
                            [ Table.columns (customerColumns l)
                            , Table.remote state.customers
                            , Table.rowId Ids.int .id
                            , Table.rowLabel .name
                            , Table.ariaLabel (Copy.customersOf l)
                            , Table.onRetry Retry
                            , Table.settings settings
                            , Table.emptyState [ EmptyState.title (Copy.noCustomersInOrganisation l), EmptyState.settings settings ]
                            ]
                            state.table
                        ]
                    ]
                )
            )
        ]


customerColumns : Locale -> List (Table.Column Api.Customer msg)
customerColumns l =
    let
        id name =
            Table.columnId name
    in
    [ Table.custom (id "name")
        (Copy.nameLabel l)
        (\c -> Html.a [ Attr.href (Route.href (Route.Customer c.id)) ] [ Html.text c.name ])
        [ Table.minWidth 200, Table.sortText .name ]
    , Table.text (id "email") (Copy.email l) .email [ Table.minWidth 220 ]
    , Table.int (id "tickets") (Copy.ticketCount l) .tickets [ Table.width 100 ]
    , Table.int (id "open") (Copy.openCount l) .open [ Table.width 100 ]
    ]
