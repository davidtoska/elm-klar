module Page.Customers exposing (Msg, Out(..), State, addressChanged, init, openList, update, viewList)

{-| The customer list (screen 8): server paging, search and sorting through `ServerList`,
a filter bar (plan, language, blocked, has open tickets) and the server CSV export. The
customer page is `Page.Customer`.
-}

import Api
import Api.Tickets as Api
import Copy
import Copy.CustomerForm as Text
import Copy.CustomerImport as ImportCopy
import Copy.Customers as Copy
import Copy.Session as Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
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
    { list : ServerList.State Int Api.Customer
    , lastUrl : String
    }


type Msg
    = ListMsg (ServerList.Msg Api.Customer)
    | GotList ServerList.Request (Result Remote.Problem (ServerList.Answer Api.Customer))


init : State
init =
    { list = (ServerList.init "customers" []).state, lastUrl = "" }


filterIds : List String
filterIds =
    [ "plan", "language", "blocked", "hasOpen" ]


yesNo : Locale -> List { value : String, label : String }
yesNo l =
    [ { value = "true", label = Copy.p l "Ja" "Yes" }, { value = "false", label = Copy.p l "Nei" "No" } ]


fields : Locale -> List (Rule.Field Api.Customer)
fields l =
    [ Rule.choiceField "plan" (Copy.p l "Organisasjonens plan" "Organisation plan") (List.map (\value -> { value = value, label = Copy.planName l value }) [ "standard", "business", "enterprise" ]) (always "")
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "language" (Copy.language l) [ { value = "en", label = "EN" }, { value = "nb", label = "NB" } ] .language
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "blocked" (Copy.p l "Blokkert" "Blocked") (yesNo l) (\c -> boolText c.blocked)
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "hasOpen" (Copy.p l "Har åpne saker" "Has open tickets") (yesNo l) (\c -> boolText (c.open > 0))
        |> Rule.withOperators [ Rule.Is ]
    ]


boolText : Bool -> String
boolText b =
    if b then
        "true"

    else
        "false"



-- LOADING


openList : Locale -> String -> State -> ( State, Cmd Msg, Out )
openList l query state =
    follow l query (ListAddress.opened query state.list) state


{-| The address changed while the list is open: Back, a link, or the list's own query.
-}
addressChanged : Locale -> String -> State -> ( State, Cmd Msg, Out )
addressChanged l query state =
    follow l query (ServerList.fromQueryString query state.list) state


follow : Locale -> String -> ServerList.Step Int Api.Customer -> State -> ( State, Cmd Msg, Out )
follow l current plan state =
    let
        query =
            ServerList.toQueryString plan.state

        urls =
            List.map (url l) plan.requests
    in
    ( { state
        | list = plan.state
        , lastUrl = List.reverse urls |> List.head |> Maybe.withDefault state.lastUrl
      }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map2 (fetch l) plan.requests urls)
    , if query /= current then
        Address query

      else
        Stay
    )


url : Locale -> ServerList.Request -> String
url l request =
    Builder.absolute [ "api", "customers" ] (KlarApi.listParams (Api.filterParams (fields l) filterIds) request)


fetch : Locale -> ServerList.Request -> String -> Cmd Msg
fetch l request address =
    Api.get l
        address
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
            if KlarApi.sessionEnded error then
                ( state, Cmd.none, Expired )

            else
                follow l current (ServerList.update (ServerList.got request (Err error)) state.list) state



-- VIEW


viewList : Settings -> { canWrite : Bool, canExport : Bool, canImport : Bool } -> State -> Html Msg
viewList settings can state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.customersTitle l)
            , PageHeader.badges
                (ServerList.total state.list
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                ((if can.canImport then
                    [ Button.view [ Button.secondary, Button.id "customer-import", Button.icon Icon.upload, Button.href (Link.internal (Route.href Route.CustomerImport)), Button.settings settings ] (ImportCopy.open l) ]

                  else
                    []
                 )
                    ++ (if can.canWrite then
                            [ Html.a [ Attr.id "customer-new", Attr.href (Route.href Route.CustomerNew) ] [ Html.text (Text.newCustomerTitle l) ] ]

                        else
                            []
                       )
                )
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fields l), FilterBar.settings settings, FilterBar.ariaLabel (Copy.customerList l) ]
            state.list
        , ServerList.viewTable ListMsg
            [ Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchCustomers l)
            , Table.ariaLabel (Copy.customerList l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.toolbarActions (exportLink settings can.canExport state.lastUrl)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.noCustomersMatch l), EmptyState.settings settings ]
            ]
            state.list
        ]


exportLink : Settings -> Bool -> String -> List (Html msg)
exportLink settings canExport lastUrl =
    let
        l =
            Settings.locale settings

        query =
            case String.split "?" lastUrl of
                _ :: rest :: _ ->
                    removePaging rest

                _ ->
                    ""
    in
    if canExport && not (String.isEmpty lastUrl) then
        [ Button.view
            [ Button.secondary
            , Button.small
            , Button.id "export-customers"
            , Button.icon Icon.download
            , Button.href (Link.serverFile { url = "/api/customers/export.csv?" ++ query, fileName = "customers.csv" })
            , Button.settings settings
            ]
            (Copy.p l "Eksporter alle (CSV)" "Export all (CSV)")
        ]

    else
        []


{-| The list's address without its page and page size: the file holds every row.
-}
removePaging : String -> String
removePaging query =
    String.split "&" query
        |> List.filter (\part -> not (String.startsWith "page=" part || String.startsWith "pageSize=" part))
        |> String.join "&"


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
        (\c ->
            Html.span [ Attr.style "display" "inline-flex", Attr.style "align-items" "center", Attr.style "gap" "8px", Attr.style "min-width" "0" ]
                [ Avatar.view [ Avatar.settings settings ] c.name
                , Html.a [ Attr.href (Route.href (Route.Customer c.id)) ] [ Html.text c.name ]
                ]
        )
        [ Table.minWidth 240, Table.sortText .name ]
    , Table.text (id "email") (Copy.email l) .email [ Table.minWidth 220 ]
    , Table.custom (id "org")
        (Copy.org l)
        (\c -> Html.a [ Attr.href (Route.href (Route.Organisation c.orgId)) ] [ Html.text c.org ])
        [ Table.minWidth 180, Table.sortText .org ]
    , Table.text (id "language") (Copy.language l) (.language >> String.toUpper) [ Table.width 100 ]
    , Table.int (id "tickets") (Copy.ticketCount l) .tickets [ Table.width 100 ]
    , Table.int (id "open") (Copy.openCount l) .open [ Table.width 100 ]
    , Table.text (id "lastContact") (Copy.p l "Siste kontakt" "Last contact") (\c -> c.lastContactAt |> Maybe.map (Fmt.dateTime settings) |> Maybe.withDefault "–") [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 170 ]
    ]
