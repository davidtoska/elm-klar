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
import Copy.Admin as Words
import Html exposing (Html)
import Klar
import Klar.Api as KlarApi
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
import Klar.Locale exposing (Locale)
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
    , drawer : Drawer.State
    , form : Form.State ()
    , editing : Maybe User
    , theirs : Maybe User
    , keys : KlarApi.Keys

    -- new at every opening of the drawer for a new user
    , formKeys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg User)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer User))
    | OpenNew
    | OpenEdit User
    | Close
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply User)
    | LoadAgain
    | Focused


init : String -> Model
init nonce =
    { list = (ServerList.init "users" []).state
    , drawer = Drawer.init "user-drawer"
    , form = blank
    , editing = Nothing
    , theirs = Nothing
    , keys = KlarApi.keys nonce
    , formKeys = KlarApi.keys (nonce ++ "-form")
    }


blank : Form.State ()
blank =
    Form.init (Spec.form Nothing)
        |> Form.set Spec.fields.role (Just "teacher")
        |> Form.set Spec.fields.active True
        |> Form.markClean


{-| The form on a user as it is now.
-}
edit : User -> Model -> Model
edit user model =
    { model | form = Form.init (Spec.form (Just user)) |> Spec.fill user |> Form.markClean, editing = Just user, theirs = Nothing }


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    follow context model (ServerList.fromQueryString query model.list)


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

                ( keys, formKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | drawer = drawer, keys = keys, formKeys = formKeys, form = blank, editing = Nothing, theirs = Nothing }, Cmd.map DrawerMsg cmd, NoEffect )

        OpenEdit user ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("user-edit-" ++ String.fromInt user.id) (Drawer.setInitialFocus [ "user-name" ] model.drawer)
            in
            ( edit user { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        LoadAgain ->
            ( model.theirs |> Maybe.map (\user -> edit user model) |> Maybe.withDefault model, Klar.focus "user-name" Focused, NoEffect )

        Focused ->
            ( model, Cmd.none, NoEffect )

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
                    Form.update (Spec.form model.editing) inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) (Spec.form model.editing) model.form

                ( method, path, version ) =
                    case model.editing of
                        Just user ->
                            ( "PUT", "/api/users/" ++ String.fromInt user.id, user.version )

                        Nothing ->
                            ( "POST", "/api/users", 0 )

                ( formKeys, sending ) =
                    Api.whenValid attempt.request
                        (\r ->
                            { language = Context.language context.settings
                            , method = method
                            , path = path
                            , body = Just (Spec.encode version r.values)
                            , decoder = Api.Admin.userDecoder
                            , toMsg = Saved r.ticket
                            }
                        )
                        model.formKeys
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, formKeys = formKeys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) (Spec.form model.editing) model.form

                settled =
                    { model | form = state, formKeys = formKeys }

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
                    , Notice (Words.userSaved locale) user.name
                    )

                Err failure ->
                    let
                        refused =
                            { settled | theirs = Api.current Api.Admin.userDecoder failure }

                        -- somebody else was first: the list has the old record too
                        ( next, listCmd, _ ) =
                            if Remote.kind failure == Remote.conflict then
                                follow context refused (ServerList.refresh model.list)

                            else
                                ( refused, Cmd.none, NoEffect )
                    in
                    ( next
                    , Cmd.batch [ Cmd.map FormMsg cmd, listCmd ]
                    , Ui.ended result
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
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column User Msg)
columns settings locale =
    [ Table.text (Table.columnId "name")
        (Words.colName locale)
        .name
        [ Table.minWidth 200
        , Table.cell
            (\u ->
                if u.role == "guardian" then
                    Html.text u.name

                else
                    Button.view [ Button.ghost, Button.small, Button.id ("user-edit-" ++ String.fromInt u.id), Button.onClick (OpenEdit u), Button.settings settings ] u.name
            )
        ]
    , Table.text (Table.columnId "email") (Words.colEmail locale) .email [ Table.minWidth 220 ]
    , Table.text (Table.columnId "role") (Words.colRole locale) (\u -> Copy.roleName locale u.role) [ Table.width 140 ]
    , Table.text (Table.columnId "active")
        (Words.colStatus locale)
        (\u ->
            if u.active then
                Words.active locale

            else
                Words.deactivated locale
        )
        [ Table.width 130
        , Table.unsortable
        , Table.cell
            (\u ->
                if u.active then
                    Badge.view [ Badge.tone Theme.Success, Badge.settings settings ] (Words.active locale)

                else
                    Badge.view [ Badge.tone Theme.Neutral, Badge.settings settings ] (Words.deactivated locale)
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
        { title = Words.usersTitle locale
        , intro = Words.usersIntro locale
        , actions =
            [ Button.view
                [ Button.primary
                , Button.icon Icon.plus
                , Button.id "user-new"
                , Button.onClick OpenNew
                , Button.settings settings
                ]
                (Words.newUser locale)
            ]
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (Words.usersTitle locale)
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (Words.searchUsers locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "name", "email", "role" ])
            , Table.emptyState [ EmptyState.title (Words.noUsers locale) ]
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
                Words.newUser locale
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
            Form.bind locale FormMsg (Spec.form model.editing) model.form

        f =
            Spec.fields

        busy =
            saving model
    in
    FormLayout.view
        [ FormLayout.id "user-form", FormLayout.onSubmit Save, FormLayout.saving busy, FormLayout.settings settings ]
        [ if model.theirs == Nothing then
            Html.text ""

          else
            Ui.loadAgain settings { name = "user", onLoad = LoadAgain }
        , FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 2
            [ Form.textInput bound f.name [ TextInput.autofocus, TextInput.id "user-name", TextInput.settings settings ]
            , Form.textInput bound f.email [ TextInput.email, TextInput.settings settings ]
            , Form.select bound
                f.role
                (Remote.Loaded (List.map (\r -> Select.option r (Copy.roleName locale r)) [ "administrator", "registrar", "teacher", "bursar" ]))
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
                (Words.save locale)
            ]
        ]
