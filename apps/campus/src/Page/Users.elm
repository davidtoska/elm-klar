module Page.Users exposing (Model, Msg, enter, init, overlays, update, view)

{-| Screen 28, the users: every account with its role and whether it is active, searchable by name
or email. A drawer creates an account (with its first password) or changes one: name, email, role,
active, and a new password if one is typed. The server refuses what must not happen: deactivating
oneself, demoting the last administrator.
-}

import Api
import Api.Admin exposing (User)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.UsersSpec as Spec
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int User
    , asked : Bool
    , drawer : Drawer.State
    , form : Form.State ()
    , editing : Maybe User
    , keys : Api.Keys
    }


type Msg
    = ListMsg (ServerList.Msg User)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer User))
    | OpenNew
    | OpenEdit User
    | Close
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure User)


init : String -> Model
init nonce =
    { list = (ServerList.init "users" []).state
    , asked = False
    , drawer = Drawer.init "user-drawer"
    , form = blank
    , editing = Nothing
    , keys = Api.initKeys nonce
    }


blank : Form.State ()
blank =
    Form.init Spec.form
        |> Form.set Spec.fields.role (Just "teacher")
        |> Form.set Spec.fields.active True
        |> Form.markClean


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        OpenNew ->
            let
                ( drawer, cmd ) =
                    Drawer.open "user-new" (Drawer.setInitialFocus [ "user-name" ] model.drawer)
            in
            ( { model | drawer = drawer, form = blank, editing = Nothing }, Cmd.map DrawerMsg cmd, NoEffect )

        OpenEdit user ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("user-edit-" ++ String.fromInt user.id) (Drawer.setInitialFocus [ "user-name" ] model.drawer)
            in
            ( { model | drawer = drawer, form = Form.init Spec.form |> Spec.fill user |> Form.markClean, editing = Just user }
            , Cmd.map DrawerMsg cmd
            , NoEffect
            )

        Close ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                ( method, path, version ) =
                    case model.editing of
                        Just user ->
                            ( "PUT", "/api/users/" ++ String.fromInt user.id, user.version )

                        Nothing ->
                            ( "POST", "/api/users", 0 )

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = method
                        , path = path
                        , key = key
                        , body = Just (Spec.encode version r.values)
                        , decoder = Api.Admin.userDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Maybe.map send attempt.request |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) Spec.form model.form

                settled =
                    { model | form = state, keys = Api.settleKey result model.keys }

                locale =
                    Settings.locale context.settings
            in
            case result of
                Ok user ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer

                        ( list, listCmd, _ ) =
                            follow context { settled | drawer = drawer, form = Form.markClean state } (ServerList.refresh model.list)
                    in
                    ( list
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd, listCmd ]
                    , Notice (text locale "Bruker lagret" "User saved") user.name
                    )

                Err failure ->
                    ( settled
                    , Cmd.map FormMsg cmd
                    , if failure.status == 401 then
                        Unauthorized

                      else
                        NoEffect
                    )


follow : Context -> Model -> ServerList.Step Int User -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "users"
                , route = Route.AdminUsers
                , params = []
                , decoder = Api.Admin.userDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


roleName : Locale -> String -> String
roleName locale role =
    case role of
        "administrator" ->
            text locale "Administrator" "Administrator"

        "registrar" ->
            text locale "Registrar" "Registrar"

        "teacher" ->
            text locale "Lærer" "Teacher"

        _ ->
            text locale "Verge" "Guardian"


columns : Settings.Settings -> Locale -> List (Table.Column User Msg)
columns settings locale =
    [ Table.text (Table.columnId "name")
        (text locale "Navn" "Name")
        .name
        [ Table.minWidth 200
        , Table.cell
            (\u ->
                if u.role == "guardian" then
                    Html.text u.name

                else
                    Button.view [ Button.ghost, Button.small, Button.onClick (OpenEdit u), Button.settings settings ] u.name
            )
        ]
    , Table.text (Table.columnId "email") (text locale "E-post" "Email") .email [ Table.minWidth 220 ]
    , Table.text (Table.columnId "role") (text locale "Rolle" "Role") (\u -> roleName locale u.role) [ Table.width 140 ]
    , Table.text (Table.columnId "active")
        (text locale "Status" "Status")
        (\u ->
            if u.active then
                text locale "Aktiv" "Active"

            else
                text locale "Deaktivert" "Deactivated"
        )
        [ Table.width 130
        , Table.unsortable
        , Table.cell
            (\u ->
                if u.active then
                    Badge.view [ Badge.tone Theme.Success, Badge.settings settings ] (text locale "Aktiv" "Active")

                else
                    Badge.view [ Badge.tone Theme.Neutral, Badge.settings settings ] (text locale "Deaktivert" "Deactivated")
            )
        ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Brukere" "Users"
        , intro = text locale "Kontoene som kan logge inn. Roller er kode: de kan ikke redigeres her." "The accounts that can sign in. Roles are code: they cannot be edited here."
        , actions =
            [ Button.view
                [ Button.primary
                , Button.icon Icon.plus
                , Button.id "user-new"
                , Button.onClick OpenNew
                , Button.settings settings
                ]
                (text locale "Ny bruker" "New user")
            ]
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Brukere" "Users")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter navn eller e-post" "Search by name or email")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "name", "email", "role" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen brukere funnet" "No users found") ]
            ]
            model.list
        )


{-| The drawer of the user form, for the shell's overlays.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close
        , Drawer.busy (saving model)
        , Drawer.large
        , Drawer.settings settings
        ]
        model.drawer
        (case model.editing of
            Just user ->
                user.name

            Nothing ->
                text locale "Ny bruker" "New user"
        )
        [ viewForm context model ]
    ]


viewForm : Context -> Model -> Html Msg
viewForm context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        busy =
            saving model
    in
    FormLayout.view
        [ FormLayout.id "user-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 2
            [ Form.textInput bound f.name [ TextInput.autofocus, TextInput.id "user-name", TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.select bound
                f.role
                (Remote.Loaded (List.map (\r -> Select.option r (roleName locale r)) [ "administrator", "registrar", "teacher" ]))
                [ Select.settings settings ]
            , Form.passwordInput bound f.password [ PasswordInput.newPassword, PasswordInput.settings settings ]
            ]
        , Form.switch bound f.active [ Switch.settings settings ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "user-cancel", Button.onClick Close, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.submit, Button.loading busy, Button.id "user-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]
