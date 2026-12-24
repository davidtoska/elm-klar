module Page.Audit exposing (Msg, Out(..), State, init, open, overlays, update, view)

{-| The audit log (team lead): who did what and when. Server paging, search and sorting
through `ServerList`; the log is not kept in the address.
-}

import Api
import Api.Session as Api
import Copy
import Fmt
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Time
import Url.Builder as Builder


type Out
    = Stay
    | Expired


type alias Entry =
    { id : Int
    , at : Time.Posix
    , actor : String
    , action : String
    , entity : String
    , entityId : Int
    , detail : String
    , changes : List ( String, Maybe String, Maybe String )
    }


type alias State =
    { list : ServerList.State Int Entry
    , drawer : Drawer.State
    , selected : Maybe Entry
    , lastUrl : String
    , people : List Api.User
    }


type Msg
    = ListMsg (ServerList.Msg Entry)
    | OpenEntry Entry
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | GotUsers (Result Api.Failure (List Api.User))
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Entry))


init : State
init =
    { list = (ServerList.init "audit" []).state, drawer = Drawer.init "audit-drawer", selected = Nothing, lastUrl = "", people = [] }


entry : Decoder Entry
entry =
    D.map8 Entry
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "user" D.string)
        (D.field "action" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "summary" D.string)
        (D.field "detail" D.string |> D.map (D.decodeString changesDecoder >> Result.withDefault []))


{-| The `{"changes":[{field, from, to}]}` the server stored with an edit.
-}
changesDecoder : Decoder (List ( String, Maybe String, Maybe String ))
changesDecoder =
    let
        text value =
            case D.decodeValue (D.nullable D.string) value of
                Ok shown ->
                    shown

                Err _ ->
                    Just (E.encode 0 value)
    in
    D.field "changes" (D.list (D.map3 (\field from to -> ( field, text from, text to )) (D.field "field" D.string) (D.field "from" D.value) (D.field "to" D.value)))


open : Locale -> State -> ( State, Cmd Msg, Out )
open l state =
    let
        ( next, cmd, out ) =
            follow l (ServerList.refresh state.list) state
    in
    ( next, Cmd.batch [ cmd, Api.get l "/api/users" Api.users GotUsers ], out )


follow : Locale -> ServerList.Step Int Entry -> State -> ( State, Cmd Msg, Out )
follow l plan state =
    ( { state | list = plan.state, lastUrl = List.reverse plan.requests |> List.head |> Maybe.map (url l state.people) |> Maybe.withDefault state.lastUrl }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch l state.people) plan.requests)
    , Stay
    )


filterIds : List String
filterIds =
    [ "entity", "action", "user" ]


fields : Locale -> List Api.User -> List (Rule.Field Entry)
fields l people =
    [ Rule.choiceField "entity" (Copy.p l "Objekt" "Entity") (List.map (\value -> { value = value, label = value }) [ "automation", "customer", "macro", "sla", "tag", "ticket", "user", "view" ]) .entity
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "action" (Copy.p l "Handling" "Action") (List.map (\value -> { value = value, label = value }) actions) .action
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "user" (Copy.p l "Hvem" "Actor") (List.map (\u -> { value = String.fromInt u.id, label = u.name }) people) (always "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.dateField "at" (Copy.p l "Tidsrom" "Period") (always Nothing) |> Rule.withOperators [ Rule.Between ]
    ]


actions : List String
actions =
    [ "auth.switch", "automation.create", "automation.update", "customer.create", "customer.update", "macro.delete", "organisation.update", "sla.update", "tag.create", "ticket.bulk", "ticket.create", "ticket.followers", "ticket.macro", "ticket.snooze", "ticket.takeNext", "ticket.update", "user.create", "user.preferences", "user.profile", "user.update", "view.create", "view.delete", "view.update" ]


url : Locale -> List Api.User -> ServerList.Request -> String
url l people request =
    let
        fs =
            fields l people

        period =
            case List.map .values (Rule.conditionsOn fs "at" request.rule) of
                [ from, to ] :: _ ->
                    [ Builder.string "from" from, Builder.string "to" to ]

                _ ->
                    []
    in
    Api.listUrl "audit" fs filterIds period request


{-| The list's address without its page and page size: the file holds every row.
-}
exportAddress : String -> String
exportAddress lastUrl =
    case String.split "?" lastUrl of
        _ :: rest :: _ ->
            String.split "&" rest
                |> List.filter (\part -> not (String.startsWith "page=" part || String.startsWith "pageSize=" part))
                |> String.join "&"

        _ ->
            ""


fetch : Locale -> List Api.User -> ServerList.Request -> Cmd Msg
fetch l people request =
    Api.get l
        (url l people request)
        (D.map2 ServerList.Answer (D.field "items" (D.list entry)) (D.map Just (D.field "total" D.int)))
        (GotList request)


update : Locale -> Msg -> State -> ( State, Cmd Msg, Out )
update l msg state =
    case msg of
        ListMsg inner ->
            follow l (ServerList.update inner state.list) state

        OpenEntry target ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" state.drawer
            in
            ( { state | drawer = drawer, selected = Just target }, Cmd.map DrawerMsg cmd, Stay )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay )

        CloseDrawer ->
            let
                ( drawer, cmd ) =
                    Drawer.close state.drawer
            in
            ( { state | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay )

        GotUsers (Ok people) ->
            ( { state | people = people }, Cmd.none, Stay )

        GotUsers (Err error) ->
            ( state
            , Cmd.none
            , if Remote.kind error.problem == Remote.unauthorized then
                Expired

              else
                Stay
            )

        GotList request (Ok answer) ->
            follow l (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, Expired )

            else
                follow l (ServerList.update (ServerList.got request (Err error.problem)) state.list) state


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings
    in
    if user.role == "agent" then
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view [ PageHeader.title (Copy.p l "Revisjonslogg" "Audit log") ]
            , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Bare teamledere kan lese revisjonsloggen." "Only team leads can read the audit log.")
            ]

    else
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view
                [ PageHeader.title (Copy.p l "Revisjonslogg" "Audit log")
                , PageHeader.subtitle (Copy.p l "Hvem gjorde hva, og når. Nyeste først." "Who did what, and when. Newest first.")
                , PageHeader.badges
                    (ServerList.total state.list
                        |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                        |> Maybe.withDefault []
                    )
                , PageHeader.actions
                    [ Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id "export-audit"
                        , Button.icon Icon.download
                        , Button.href (Link.serverFile { url = "/api/audit/export.csv?" ++ exportAddress state.lastUrl, fileName = "audit.csv" })
                        , Button.settings settings
                        ]
                        (Copy.p l "Eksporter (CSV)" "Export (CSV)")
                    ]
                ]
            , ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l state.people), FilterBar.settings settings, FilterBar.ariaLabel (Copy.p l "Filtrer revisjonsloggen" "Filter the audit log") ]
                state.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns settings)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\e -> e.action ++ " " ++ e.entity ++ " " ++ String.fromInt e.entityId)
                , Table.searchable
                , Table.onRowClick OpenEntry
                , Table.searchPlaceholder (Copy.p l "Søk i loggen" "Search the log")
                , Table.ariaLabel (Copy.p l "Revisjonslogg" "Audit log")
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.settings settings
                , Table.emptyState [ EmptyState.title (Copy.p l "Ingen oppføringer passer" "No entries match"), EmptyState.settings settings ]
                ]
                state.list
            ]


columns : Settings -> List (Table.Column Entry msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.text (id "at") (Copy.p l "Tid" "Time") (.at >> Fmt.dateTime settings) [ Table.width 170 ]
    , Table.text (id "actor") (Copy.p l "Hvem" "Actor") .actor [ Table.width 170 ]
    , Table.text (id "action") (Copy.p l "Handling" "Action") .action [ Table.width 170 ]
    , Table.text (id "entity") (Copy.p l "Objekt" "Entity") (\e -> e.entity ++ " #" ++ String.fromInt e.entityId) [ Table.width 150 ]
    , Table.text (id "detail") (Copy.p l "Detaljer" "Detail") .detail [ Table.minWidth 240, Table.unsortable ]
    ]


overlays : Settings -> State -> List (Overlay.Overlay Msg)
overlays settings state =
    case state.selected of
        Nothing ->
            []

        Just e ->
            let
                l =
                    Settings.locale settings
            in
            [ Drawer.view DrawerMsg
                [ Drawer.subtitle (Fmt.dateTime settings e.at)
                , Drawer.onRequestClose CloseDrawer
                , Drawer.footer [ Button.view [ Button.onClick CloseDrawer, Button.settings settings ] (Copy.p l "Lukk" "Close") ]
                , Drawer.settings settings
                ]
                state.drawer
                e.action
                [ DescriptionList.view [ DescriptionList.settings settings ]
                    [ DescriptionList.text (Copy.p l "Hvem" "Actor") e.actor
                    , DescriptionList.text (Copy.p l "Objekt" "Entity") (e.entity ++ " #" ++ String.fromInt e.entityId)
                    , DescriptionList.text (Copy.p l "Sammendrag" "Summary") e.detail
                    ]
                , if List.isEmpty e.changes then
                    Text.paragraph (Copy.p l "Oppføringen har ingen feltendringer." "This entry has no field changes.")

                  else
                    Diff.viewStatic [ Diff.ariaLabel (Copy.p l "Endringer" "Changes"), Diff.showUnchangedFields, Diff.settings settings ]
                        (Diff.fields (List.map (\( field, from, to ) -> { label = field, before = from, after = to }) e.changes))
                ]
            ]
