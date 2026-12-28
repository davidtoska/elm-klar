module Page.Macros exposing (Msg, Out(..), State, init, isForm, open, openEditor, update, view, viewEditor)

{-| Macros (screen 17): a client table grouped by queue with the languages, the actions, how
often a macro was used and a switch for active. Team leads and editors write macros; the
create and edit screen is `Page.Macro`, kept in this state so that one message type serves
both addresses (`/macros`, `/macros/new`, `/macros/:id`).
-}

import Api
import Api.Macros as Macros exposing (Macro)
import Api.Session as Session
import Api.Tickets as Tickets
import Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Macro
import Route exposing (Route)


type Out
    = Stay
    | Expired
    | Navigate Route


type alias State =
    { macros : Remote (List Macro)
    , tags : List ( String, String )
    , table : Table.State Int
    , editor : Page.Macro.State
    , notice : Maybe ( Theme.Tone, String )
    , confirming : Maybe Int
    , pending : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Focused
    | Got (Result Remote.Problem (List Macro))
    | GotTags (Result Remote.Problem (List Tickets.Tag))
    | Retry
    | TableMsg Table.Msg
    | Toggle Macro Bool
    | Toggled (KlarApi.Reply Macro)
    | AskDelete Int
    | CancelDelete
    | Delete Int
    | Deleted (KlarApi.Reply ())
    | DismissNotice
    | EditorMsg Page.Macro.Msg


{-| Whether a message is of the editor, which begins anew at every address.
-}
isForm : Msg -> Bool
isForm msg =
    case msg of
        EditorMsg _ ->
            True

        _ ->
            False


init : KlarApi.Keys -> State
init before =
    let
        ( keys, part ) =
            Api.parts before
    in
    { macros = Remote.NotAsked
    , tags = []
    , table = Table.init "macros"
    , editor = Page.Macro.init (part "editor") Locale.en
    , notice = Nothing
    , confirming = Nothing
    , pending = False
    , keys = keys
    }


open : Settings -> State -> ( State, Cmd Msg, Out )
open settings state =
    let
        l =
            Settings.locale settings
    in
    ( { state | macros = Remote.refresh state.macros, confirming = Nothing }
    , Cmd.batch [ Api.get l "/api/macros" Macros.list Got, Api.get l "/api/tags" Tickets.tags GotTags ]
    , Stay
    )


openEditor : Settings -> Page.Macro.Target -> State -> ( State, Cmd Msg, Out )
openEditor settings target state =
    let
        ( editor, cmd ) =
            Page.Macro.open (Settings.locale settings) target state.editor
    in
    ( { state | editor = editor, notice = Nothing }, Cmd.map EditorMsg cmd, Stay )


update : Settings -> Msg -> State -> ( State, Cmd Msg, Out )
update settings msg state =
    let
        l =
            Settings.locale settings

        failed error next =
            if KlarApi.sessionEnded error then
                ( next, Cmd.none, Expired )

            else
                ( next, Cmd.none, Stay )
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Stay )

        Got (Ok macros) ->
            ( { state | macros = Remote.settle state.macros (Ok macros) }, Cmd.none, Stay )

        Got (Err error) ->
            failed error { state | macros = Remote.settle state.macros (Err error) }

        GotTags (Ok tags) ->
            ( { state | tags = List.map (\t -> ( String.fromInt t.id, t.name )) tags }, Cmd.none, Stay )

        GotTags (Err error) ->
            failed error state

        Retry ->
            open settings state

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Stay )

        Toggle macro active ->
            let
                ( next, cmd ) =
                    Api.write l { method = "PUT", url = "/api/macros/" ++ String.fromInt macro.id, body = Just (encodeActive macro active) } Macros.macro Toggled state
            in
            ( next, cmd, Stay )

        Toggled reply ->
            case Api.settle reply state of
                ( next, Ok _ ) ->
                    ( next, Api.get l "/api/macros" Macros.list Got, Stay )

                ( next, Err error ) ->
                    failed error { next | notice = Just ( Theme.Danger, Api.message l error ) }

        AskDelete id ->
            ( { state | confirming = Just id }, Cmd.none, Stay )

        CancelDelete ->
            ( { state | confirming = Nothing }
            , state.confirming |> Maybe.map (\id -> Klar.focus ("macro-delete-" ++ String.fromInt id) Focused) |> Maybe.withDefault Cmd.none
            , Stay
            )

        Delete id ->
            let
                ( next, cmd ) =
                    Api.write l { method = "DELETE", url = "/api/macros/" ++ String.fromInt id, body = Nothing } Api.empty Deleted state
            in
            ( { next | pending = True }, cmd, Stay )

        Deleted reply ->
            case Api.settle reply state of
                ( next, Ok () ) ->
                    ( { next | pending = False, confirming = Nothing, notice = Just ( Theme.Success, Copy.p l "Makroen er slettet." "The macro is deleted." ) }
                    , Cmd.batch [ Api.get l "/api/macros" Macros.list Got, Klar.focus "macro-new" Focused ]
                    , Stay
                    )

                ( next, Err error ) ->
                    failed error { next | pending = False, confirming = Nothing, notice = Just ( Theme.Danger, Api.message l error ) }

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, Stay )

        EditorMsg inner ->
            let
                ( editor, cmd, out ) =
                    Page.Macro.update l inner state.editor

                next =
                    { state | editor = editor }
            in
            case out of
                Page.Macro.Done name ->
                    ( { next | notice = Just ( Theme.Success, Copy.p l ("Makroen «" ++ name ++ "» er lagret.") ("The macro \"" ++ name ++ "\" is saved.") ) }
                    , Cmd.map EditorMsg cmd
                    , Navigate Route.Macros
                    )

                Page.Macro.Cancelled ->
                    ( next, Cmd.map EditorMsg cmd, Navigate Route.Macros )

                Page.Macro.Expired ->
                    ( next, Cmd.map EditorMsg cmd, Expired )

                Page.Macro.Stay ->
                    ( next, Cmd.map EditorMsg cmd, Stay )


encodeActive : Macro -> Bool -> E.Value
encodeActive macro active =
    E.object
        [ ( "name", E.string macro.name )
        , ( "description", E.string macro.description )
        , ( "queueId", Maybe.map E.int macro.queueId |> Maybe.withDefault E.null )
        , ( "internal", E.bool macro.internal )
        , ( "active", E.bool active )
        , ( "bodies", E.dict identity E.string macro.bodies )
        , ( "actions", E.list (\a -> E.object [ ( "kind", E.string a.kind ), ( "value", E.string a.value ) ]) macro.actions )
        , ( "version", E.int macro.version )
        ]



-- VIEW


viewEditor : Settings -> State -> Html Msg
viewEditor settings state =
    Page.Macro.view settings state.editor |> Html.map EditorMsg


view : Settings -> Session.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings
    in
    if not (List.member "macro.write" user.permissions) then
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view [ PageHeader.title (Copy.p l "Makroer" "Macros") ]
            , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Bare teamledere og redaktører kan endre makroer." "Only team leads and editors can edit macros.")
            ]

    else
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view
                [ PageHeader.title (Copy.p l "Makroer" "Macros")
                , PageHeader.subtitle (Copy.p l "Ferdige svar med handlinger, på kundens språk. Plassholdere: {{customer.name}}, {{agent.name}}, {{ticket.id}}." "Canned replies with actions, in the customer's language. Placeholders: {{customer.name}}, {{agent.name}}, {{ticket.id}}.")
                , PageHeader.actions
                    [ Button.view [ Button.primary, Button.id "macro-new", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.MacroNew)), Button.settings settings ] (Copy.p l "Ny makro" "New macro") ]
                ]
            , state.notice
                |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings settings ] text)
                |> Maybe.withDefault (Html.text "")
            , Table.view TableMsg
                [ Table.columns (columns settings state)
                , Table.remote state.macros
                , Table.rowId Ids.int .id
                , Table.rowLabel .name
                , Table.groupBy (Table.columnId "queue")
                , Table.searchable
                , Table.searchPlaceholder (Copy.p l "Søk i makroer" "Search macros")
                , Table.ariaLabel (Copy.p l "Makroer" "Macros")
                , Table.onRetry Retry
                , Table.settings settings
                , Table.emptyState
                    [ EmptyState.title (Copy.p l "Ingen makroer ennå" "No macros yet")
                    , EmptyState.description (Copy.p l "En makro er et ferdig svar. Skriv {{customer.firstName}} der kundens fornavn skal stå." "A macro is a canned reply. Write {{customer.firstName}} where the customer's first name belongs.")
                    , EmptyState.settings settings
                    ]
                ]
                state.table
            ]


columns : Settings -> State -> List (Table.Column Macro Msg)
columns settings state =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.link (id "name") (Copy.p l "Navn" "Name") { text = .name, target = \m -> Link.internal (Route.href (Route.MacroEdit m.id)) } []
    , Table.text (id "queue") (Copy.p l "Synlig for" "Visible to") (queueLabel l) [ Table.hiddenByDefault ]
    , Table.text (id "description") (Copy.p l "Beskrivelse" "Description") .description []
    , Table.text (id "languages") (Copy.p l "Språk" "Languages") languages []
    , Table.text (id "actions") (Copy.p l "Handlinger" "Actions") (\m -> Macros.actionSummary l state.tags m.actions) []
    , Table.int (id "used") (Copy.p l "Brukt" "Used") .usageCount []
    , Table.custom (id "active") (Copy.p l "Aktiv" "Active") (activeSwitch settings) [ Table.sortWith (\a b -> compare (boolInt a.active) (boolInt b.active)) ]
    , Table.actions (id "row")
        (Copy.p l "Slett" "Delete")
        (deleteControls settings state)
        [ Table.width
            (if state.confirming == Nothing then
                120

             else
                240
            )
        ]
    ]


queueLabel : Locale.Locale -> Macro -> String
queueLabel l macro =
    if macro.queue == "" then
        Copy.p l "Alle køer" "All queues"

    else
        macro.queue


boolInt : Bool -> Int
boolInt b =
    if b then
        1

    else
        0


languages : Macro -> String
languages macro =
    if Dict.member "nb" macro.bodies then
        "EN, NB"

    else
        "EN"


activeSwitch : Settings -> Macro -> Html Msg
activeSwitch settings macro =
    Switch.view
        [ Switch.id ("macro-active-" ++ String.fromInt macro.id)
        , Switch.ariaLabel (macro.name ++ ": " ++ Copy.p (Settings.locale settings) "aktiv" "active")
        , Switch.checked macro.active
        , Switch.onCheck (Toggle macro)
        , Switch.settings settings
        ]


deleteControls : Settings -> State -> Macro -> List (Html Msg)
deleteControls settings state macro =
    let
        l =
            Settings.locale settings

        id =
            String.fromInt macro.id
    in
    if state.confirming == Just macro.id then
        [ Button.view [ Button.danger, Button.small, Button.id ("macro-confirm-" ++ id), Button.onClick (Delete macro.id), Button.loading state.pending, Button.settings settings ] (Copy.p l "Bekreft sletting" "Confirm delete")
        , Button.view [ Button.secondary, Button.small, Button.id ("macro-keep-" ++ id), Button.onClick CancelDelete, Button.settings settings ] (Copy.p l "Behold" "Keep")
        ]

    else
        [ Button.view [ Button.secondary, Button.small, Button.id ("macro-delete-" ++ id), Button.icon Icon.trash, Button.onClick (AskDelete macro.id), Button.settings settings ] (Copy.p l "Slett" "Delete") ]
