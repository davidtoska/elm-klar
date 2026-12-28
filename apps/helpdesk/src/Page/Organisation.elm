module Page.Organisation exposing (Msg, State, init, open, update, view)

{-| The organisation page (screen 12): facts with the SLA plans that apply, four tiles (the
ticket tile with a sparkline of twelve months), the open tickets that are due first and the
customers. A team lead edits plan, MRR, account manager and notes on the form page.
-}

import Api
import Api.Organisations as Organisations
import Context exposing (Context, Out(..))
import Copy
import Copy.Customers as Copy
import Copy.Session as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Url.Builder as Builder


type alias State =
    { id : Int
    , detail : Remote Organisations.Detail
    , customers : Remote (List Api.Customer)
    , tickets : Table.State Int
    , contacts : Table.State Int
    }


type Msg
    = GotDetail Int (Result Remote.Problem Organisations.Detail)
    | GotCustomers Int (Result Remote.Problem (Api.Page Api.Customer))
    | TicketsMsg Table.Msg
    | ContactsMsg Table.Msg
    | Retry


init : State
init =
    { id = 0
    , detail = Remote.NotAsked
    , customers = Remote.NotAsked
    , tickets = Table.init "organisation-tickets"
    , contacts = Table.init "organisation-customers"
    }


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        base =
            if id == state.id then
                { state | detail = Remote.refresh state.detail, customers = Remote.refresh state.customers }

            else
                { init | id = id, detail = Remote.Loading, customers = Remote.Loading }

        l =
            Context.locale context
    in
    ( base
    , Cmd.batch
        [ Api.get l ("/api/organisations/" ++ String.fromInt id) Organisations.detail (GotDetail id)
        , Api.get l
            (Builder.absolute [ "api", "customers" ] [ Builder.int "org" id, Builder.int "pageSize" 100 ])
            (Api.page Api.customer)
            (GotCustomers id)
        ]
    )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case msg of
        GotDetail id result ->
            answered id result state (\r -> { state | detail = Remote.settle state.detail r })

        GotCustomers id result ->
            answered id (Result.map .items result) state (\r -> { state | customers = Remote.settle state.customers r })

        TicketsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.tickets
            in
            ( { state | tickets = table }, Cmd.map TicketsMsg cmd, Nothing )

        ContactsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.contacts
            in
            ( { state | contacts = table }, Cmd.map ContactsMsg cmd, Nothing )

        Retry ->
            open context state.id state |> (\( next, cmd ) -> ( next, cmd, Nothing ))


answered : Int -> Result Remote.Problem a -> State -> (Result Remote.Problem a -> State) -> ( State, Cmd Msg, Maybe Out )
answered id result state store =
    if id /= state.id then
        ( state, Cmd.none, Nothing )

    else
        ( store result
        , Cmd.none
        , case result of
            Err failure ->
                if KlarApi.sessionEnded failure then
                    Just SessionEnded

                else
                    Nothing

            Ok _ ->
                Nothing
        )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        loaded =
            Remote.toMaybe state.detail
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            (List.concat
                [ [ PageHeader.title (loaded |> Maybe.map (.organisation >> .name) |> Maybe.withDefault (Route.title l (Route.Organisation state.id)))
                  , PageHeader.backLink { href = Route.href (Route.Organisations ""), label = Copy.backToOrganisations l }
                  ]
                , case loaded of
                    Just detail ->
                        PageHeader.badges [ planBadge l detail.organisation.plan ]
                            :: (if detail.canEdit then
                                    [ PageHeader.actions
                                        [ Html.a [ Attr.id "organisation-edit", Attr.href (Route.href (Route.OrganisationEdit state.id)) ] [ Html.text (Copy.p l "Rediger" "Edit") ] ]
                                    ]

                                else
                                    []
                               )

                    Nothing ->
                        []
                ]
            )
        , Layout.stack [ Layout.gap 4, Layout.id "organisation-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "organisation-region", RemoteView.loadingLabel (Copy.loadingOrganisation l), RemoteView.settings settings ]
                state.detail
                (body settings state)
            )
        ]


body : Settings -> State -> Organisations.Detail -> List (Html Msg)
body settings state detail =
    let
        l =
            Settings.locale settings

        organisation =
            detail.organisation
    in
    [ tiles settings detail
    , Card.view [ Card.title (Copy.details l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.settings settings, DescriptionList.columns 2 ]
            [ DescriptionList.html (Copy.plan l) (planBadge l organisation.plan)
            , DescriptionList.text (Copy.p l "SLA-avtale for sakene" "SLA plan of its tickets") (String.join ", " detail.slaPlans)
            , DescriptionList.text (Copy.p l "Kundeansvarlig" "Account manager") (Maybe.withDefault "–" organisation.accountManager)
            , DescriptionList.text (Copy.domain l) organisation.domain
            , DescriptionList.fullWidth <|
                DescriptionList.text (Copy.p l "Notater" "Notes")
                    (if detail.notes == "" then
                        "–"

                     else
                        detail.notes
                    )
            ]
        ]
    , Layout.stack [ Layout.gap 2, Layout.id "organisation-open" ]
        [ Text.headingAt 2 (Copy.p l "Åpne saker" "Open tickets")
        , if organisation.open > List.length detail.openTickets then
            Text.muted
                (Copy.p l
                    ("De " ++ String.fromInt (List.length detail.openTickets) ++ " med nærmest frist av " ++ String.fromInt organisation.open ++ ".")
                    ("The " ++ String.fromInt (List.length detail.openTickets) ++ " that are due first, of " ++ String.fromInt organisation.open ++ ".")
                )

          else
            Html.text ""
        , Table.view TicketsMsg
            [ Table.columns (ticketColumns l)
            , Table.remote (Remote.Loaded detail.openTickets)
            , Table.rowId Ids.int .id
            , Table.rowLabel .subject
            , Table.ariaLabel (Copy.p l "Åpne saker" "Open tickets")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen åpne saker" "No open tickets"), EmptyState.settings settings ]
            ]
            state.tickets
        ]
    , Layout.stack [ Layout.gap 2 ]
        [ Text.headingAt 2 (Copy.customersOf l)
        , Table.view ContactsMsg
            [ Table.columns (customerColumns l)
            , Table.remote state.customers
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (Copy.customersOf l)
            , Table.onRetry Retry
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.noCustomersInOrganisation l), EmptyState.settings settings ]
            ]
            state.contacts
        ]
    ]


tiles : Settings -> Organisations.Detail -> Html Msg
tiles settings detail =
    let
        l =
            Settings.locale settings

        organisation =
            detail.organisation

        tile id label content =
            Stat.view (Stat.id id :: Stat.label label :: Stat.settings settings :: content)

        year =
            List.map Tuple.second detail.months
    in
    Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
        [ tile "organisation-year"
            (Copy.p l "Saker, 12 måneder" "Tickets, 12 months")
            [ Stat.int (List.sum year), Stat.trend (List.map toFloat year), Stat.caption (Copy.p l ("Åpne nå: " ++ String.fromInt organisation.open) ("Open now: " ++ String.fromInt organisation.open)) ]
        , tile "organisation-breached"
            (Copy.p l "Brutt SLA, 30 dager" "SLA breached, 30 days")
            [ Stat.int organisation.breached ]
        , tile "organisation-csat"
            (Copy.p l "Gode vurderinger, 90 dager" "Good ratings, 90 days")
            [ Stat.value (organisation.csat |> Maybe.map (\share -> Format.percent l 0 (share / 100)) |> Maybe.withDefault "–") ]
        , tile "organisation-mrr"
            "MRR"
            [ if Money.isZero organisation.mrr then
                Stat.value "–"

              else
                Stat.money organisation.mrr
            ]
        ]


planBadge : Locale -> String -> Html msg
planBadge l plan =
    Badge.status
        (if plan == "enterprise" then
            Theme.Primary

         else
            Theme.Neutral
        )
        (Copy.planName l plan)


ticketColumns : Locale -> List (Table.Column Organisations.OpenTicket msg)
ticketColumns l =
    let
        id =
            Table.columnId
    in
    [ Table.custom (id "subject")
        (Copy.p l "Sak" "Ticket")
        (\t -> Html.a [ Attr.href (Route.href (Route.Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id ++ " " ++ t.subject) ])
        [ Table.minWidth 260, Table.sortText .subject ]
    , Table.text (id "status") (Copy.statusLabel l) (.status >> Copy.statusName l) [ Table.minWidth 110 ]
    , Table.text (id "priority") (Copy.priority l) (.priority >> Copy.priorityName l) [ Table.minWidth 100 ]
    , Table.text (id "queue") (Copy.p l "Kø" "Queue") .queue [ Table.minWidth 130 ]
    , Table.text (id "plan") (Copy.p l "SLA-avtale" "SLA plan") .slaPlan [ Table.minWidth 130 ]
    , Table.text (id "assignee")
        (Copy.p l "Ansvarlig" "Assignee")
        (\t ->
            if t.assignee == "" then
                "–"

            else
                t.assignee
        )
        [ Table.minWidth 140 ]
    ]


customerColumns : Locale -> List (Table.Column Api.Customer msg)
customerColumns l =
    let
        id =
            Table.columnId
    in
    [ Table.custom (id "name")
        (Copy.nameLabel l)
        (\c -> Html.a [ Attr.href (Route.href (Route.Customer c.id)) ] [ Html.text c.name ])
        [ Table.minWidth 200, Table.sortText .name ]
    , Table.text (id "email") (Copy.email l) .email [ Table.minWidth 220 ]
    , Table.int (id "tickets") (Copy.ticketCount l) .tickets [ Table.width 100 ]
    , Table.int (id "open") (Copy.openCount l) .open [ Table.width 100 ]
    ]
