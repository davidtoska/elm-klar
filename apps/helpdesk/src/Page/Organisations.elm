module Page.Organisations exposing (Msg, Out(..), State, addressChanged, init, openList, update, viewList)

{-| The organisation list (screen 11): plan, breached and manager filters, search, sorting.
-}

import Api
import Api.Session as Session
import Copy
import Copy.Customers as Copy
import Copy.Session as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import ListAddress
import Route
import Url.Builder as Builder


type Out
    = Stay
    | Expired
    | Address String


type alias State =
    { list : ServerList.State Int Api.Organisation
    , managers : Remote (List Session.User)
    , waiting : Maybe String
    , lastUrl : String
    }


type Msg
    = ListMsg (ServerList.Msg Api.Organisation)
    | GotList ServerList.Request (Result Remote.Problem (ServerList.Answer Api.Organisation))
    | GotManagers (Result Remote.Problem (List Session.User))


init : State
init =
    { list = (ServerList.init "organisations" []).state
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
    follow l query (ListAddress.opened query state.list) state


{-| The address changed while the list is open: Back, a link, or the list's own query.
-}
addressChanged : Locale -> String -> State -> ( State, Cmd Msg, Out )
addressChanged l query state =
    if state.waiting == Nothing then
        follow l query (ServerList.fromQueryString query state.list) state

    else
        ( { state | waiting = Just query }, Cmd.none, Stay )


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
    Builder.absolute [ "api", "organisations" ] (KlarApi.listParams (Api.filterParams (fields l state.managers) filterIds) request)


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
            if KlarApi.sessionEnded error then
                ( state, Cmd.none, Expired )

            else
                follow l current (ServerList.update (ServerList.got request (Err error)) state.list) state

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



-- VIEW


viewList : Settings -> Bool -> State -> Html Msg
viewList settings canWrite state =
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
            , PageHeader.actions
                (if canWrite then
                    [ Button.view [ Button.primary, Button.id "organisation-new", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.OrganisationNew)), Button.settings settings ] (Route.title l Route.OrganisationNew) ]

                 else
                    []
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
    , Table.text (id "csat") (Copy.p l "CSAT (90 d)" "CSAT (90 d)") (\o -> o.csat |> Maybe.map (\share -> Format.percent l 0 (share / 100)) |> Maybe.withDefault "–") [ Table.width 120, Table.unsortable ]
    , Table.text (id "manager") (Copy.p l "Kundeansvarlig" "Account manager") (\o -> Maybe.withDefault "–" o.accountManager) [ Table.minWidth 160 ]
    ]


planTone : String -> Theme.Tone
planTone plan =
    if plan == "enterprise" then
        Theme.Primary

    else
        Theme.Neutral
