module Page.Admin.Users exposing (Msg, State, init, open, overlays, update, view)

{-| The users (screen 27): a server list with search and a role filter, and "New user" in a
dialog. The person page is `Page.Admin.UserEdit`.
-}

import Api
import Api.Admin as Admin
import Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , role : Form.Field (Maybe String)
    , password : Form.Field String
    }


type alias Values =
    { name : String, email : String, role : String, password : String }


roles : List String
roles =
    [ "observer", "agent", "editor", "lead", "admin" ]


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "new-user" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Copy.p l "E-post" "Email") |> Spec.required |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Rolle" "Role") |> Spec.required |> Spec.initial (Just "agent") |> Spec.serverKey "role")
        |> Spec.with (Spec.password (Copy.p l "Passord" "Password") |> Spec.required |> Spec.rules [ Validate.minLength 10 ] |> Spec.serverKey "password")
        |> Spec.build


type alias State =
    { list : ServerList.State Int Admin.Person
    , lastUrl : String
    , modal : Modal.State
    , form : Form.State ()
    , key : Maybe String
    , writes : Int
    }


type Msg
    = ListMsg (ServerList.Msg Admin.Person)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Admin.Person))
    | OpenNew
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Admin.Saved)
    | Cancel


init : Locale -> State
init l =
    { list = (ServerList.init "users" []).state
    , lastUrl = ""
    , modal = Modal.init "new-user-dialog"
    , form = Form.init (form l)
    , key = Nothing
    , writes = 0
    }


open : Locale -> State -> ( State, Cmd Msg, Bool )
open l state =
    follow l (ServerList.refresh state.list) state


follow : Locale -> ServerList.Step Int Admin.Person -> State -> ( State, Cmd Msg, Bool )
follow l plan state =
    ( { state | list = plan.state, lastUrl = List.reverse plan.requests |> List.head |> Maybe.map (url l) |> Maybe.withDefault state.lastUrl }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch l) plan.requests)
    , False
    )


fields : Locale -> List (Rule.Field Admin.Person)
fields l =
    [ Rule.choiceField "role" (Copy.p l "Rolle" "Role") (List.map (\r -> { value = r, label = roleName l r }) roles) .role
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "active"
        (Copy.p l "Status" "Status")
        [ { value = "yes", label = Copy.p l "Aktiv" "Active" }, { value = "no", label = Copy.p l "Deaktivert" "Deactivated" } ]
        (\p ->
            if p.active then
                "yes"

            else
                "no"
        )
        |> Rule.withOperators [ Rule.Is ]
    ]


url : Locale -> ServerList.Request -> String
url l request =
    Api.listUrl "users" (fields l) [ "role", "active" ] [] request


fetch : Locale -> ServerList.Request -> Cmd Msg
fetch l request =
    Api.get l
        (url l request)
        (D.map2 ServerList.Answer (D.field "items" (D.list Admin.person)) (D.map Just (D.field "total" D.int)))
        (GotList request)


{-| The third part is `True` when the session ended.
-}
update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Bool )
update l seed msg state =
    case msg of
        ListMsg inner ->
            follow l (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow l (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Remote.kind error.problem == Remote.unauthorized then
                ( state, Cmd.none, True )

            else
                follow l (ServerList.update (ServerList.got request (Err error.problem)) state.list) state

        OpenNew ->
            let
                ( modal, cmd ) =
                    Modal.open "user-new" state.modal
            in
            ( { state | modal = modal, form = Form.init (form l), key = Nothing }, Cmd.map ModalMsg cmd, False )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, False )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( seed ++ "-user-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                        v =
                            request.values
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l
                            "POST"
                            key
                            "/api/users"
                            (E.object [ ( "name", E.string v.name ), ( "email", E.string v.email ), ( "role", E.string v.role ), ( "password", E.string v.password ) ])
                            Admin.saved
                            (Saved request.ticket)
                        ]
                    , False
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\saved -> Copy.p l (saved.person.name ++ " er opprettet.") (saved.person.name ++ " was created.")) |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok _ ->
                    let
                        ( closed, closeCmd ) =
                            Modal.close state.modal

                        ( refreshed, listCmd, _ ) =
                            follow l (ServerList.refresh state.list) { state | form = Form.markClean next, key = Nothing, modal = closed }
                    in
                    ( refreshed, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd, listCmd ], False )

                Err error ->
                    ( { state | form = next }, Cmd.map FormMsg cmd, Api.expired error )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Brukere" "Users")
            , PageHeader.subtitle (Copy.p l "Ansatte, roller og køer." "Staff, roles and queues.")
            , PageHeader.badges
                (ServerList.total state.list
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (String.fromInt total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.small, Button.id "roles-link", Button.href (Link.internal (Route.href Route.Roles)), Button.settings settings ] (Copy.p l "Roller" "Roles")
                , Button.view [ Button.primary, Button.small, Button.id "user-new", Button.onClick OpenNew, Button.settings settings ] (Copy.p l "Ny bruker" "New user")
                ]
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fields l), FilterBar.settings settings, FilterBar.ariaLabel (Copy.p l "Filtrer brukere" "Filter users") ]
            state.list
        , ServerList.viewTable ListMsg
            [ Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.searchable
            , Table.searchPlaceholder (Copy.p l "Søk etter navn eller e-post" "Search name or email")
            , Table.ariaLabel (Copy.p l "Brukere" "Users")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen brukere passer" "No users match"), EmptyState.settings settings ]
            ]
            state.list
        ]


columns : Settings -> List (Table.Column Admin.Person msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "name")
        (Copy.p l "Navn" "Name")
        (\p ->
            Html.span [ Attr.style "display" "inline-flex", Attr.style "align-items" "center", Attr.style "gap" "8px", Attr.style "min-width" "0" ]
                [ Avatar.view [ Avatar.settings settings ] p.name
                , Html.a [ Attr.href (Route.href (Route.UserEdit p.id)) ] [ Html.text p.name ]
                ]
        )
        [ Table.minWidth 220, Table.sortText .name ]
    , Table.text (id "email") (Copy.p l "E-post" "Email") .email [ Table.minWidth 220 ]
    , Table.text (id "role") (Copy.p l "Rolle" "Role") (.role >> roleName l) [ Table.width 140 ]
    , Table.text (id "status")
        (Copy.p l "Status" "Status")
        (\p ->
            if p.active then
                Copy.p l "Aktiv" "Active"

            else
                Copy.p l "Deaktivert" "Deactivated"
        )
        [ Table.width 130, Table.unsortable ]
    , Table.int (id "tickets") (Copy.p l "Åpne saker" "Open tickets") .activeTickets [ Table.width 120 ]
    ]


roleName : Locale -> String -> String
roleName l role =
    case role of
        "observer" ->
            Copy.p l "Observatør" "Observer"

        "agent" ->
            "Agent"

        "editor" ->
            Copy.p l "Redaktør" "Editor"

        "lead" ->
            Copy.p l "Teamleder" "Team lead"

        "admin" ->
            Copy.p l "Administrator" "Administrator"

        other ->
            other


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.settings settings ]
        state.modal
        (Copy.p l "Ny bruker" "New user")
        [ FormLayout.view [ FormLayout.id "new-user-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Ny bruker" "New user") ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.settings settings ]
            , Form.select bound f.role (Remote.Loaded (List.map (\r -> Select.option r (roleName l r)) roles)) [ Select.settings settings ]
            , Form.passwordInput bound f.password [ PasswordInput.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "user-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "user-submit", Button.loading busy, Button.settings settings ] (Copy.p l "Opprett bruker" "Create user")
                ]
            ]
        ]
    ]
