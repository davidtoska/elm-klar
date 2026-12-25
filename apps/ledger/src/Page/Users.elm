module Page.Users exposing (Model, Msg, init, overlays, update, view)

{-| The users (screen 26, S22): a table, a modal to create or edit one, and a confirmation to
deactivate or activate. Your own account and the last administrator show the action as disabled
with the reason in its label; the server refuses them as well.
-}

import Api
import Api.Admin exposing (UserRow)
import Api.Session
import Copy
import Copy.Admin as A
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui exposing (Effect(..))


type alias Model =
    { users : Remote (List UserRow)
    , table : Table.State Int
    , modal : Modal.State
    , editing : Maybe Int
    , name : String
    , email : String
    , role : String
    , password : PasswordInput.State
    , failure : Maybe Api.Failure
    , saving : Bool
    , dialog : ConfirmDialog.State
    , target : Maybe ( UserRow, Bool )
    , keys : Api.Keys
    }


type Msg
    = GotUsers (Result Api.Failure (List UserRow))
    | Reload
    | TableMsg Table.Msg
    | NewUser
    | EditUser UserRow
    | NameChanged String
    | EmailChanged String
    | RoleChosen String
    | PasswordMsg PasswordInput.Msg
    | Save
    | Saved (Result Api.Failure UserRow)
    | CloseModal
    | ModalMsg Modal.Msg
    | Ask UserRow Bool
    | Confirm
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Toggled (Result Api.Failure UserRow)


init : String -> ( Model, Cmd Msg )
init seed =
    ( { users = Remote.NotAsked |> Remote.refresh
      , table = Table.init "users-table"
      , modal = Modal.init "user-modal"
      , editing = Nothing
      , name = ""
      , email = ""
      , role = "accountant"
      , password = PasswordInput.init "user-password"
      , failure = Nothing
      , saving = False
      , dialog = ConfirmDialog.init "user-dialog"
      , target = Nothing
      , keys = Api.initKeys (seed ++ "-users")
      }
    , load
    )


load : Cmd Msg
load =
    Ui.get "/api/users" Api.Admin.usersDecoder GotUsers


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotUsers result ->
            let
                ( users, effect ) =
                    Ui.settle model.users result
            in
            ( { model | users = users }, Cmd.none, effect )

        Reload ->
            ( { model | users = Remote.refresh model.users }, load, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        NewUser ->
            openModal Nothing "" "" "accountant" model

        EditUser user ->
            openModal (Just user.id) user.name user.email user.role model

        NameChanged v ->
            ( { model | name = v, failure = Nothing }, Cmd.none, NoEffect )

        EmailChanged v ->
            ( { model | email = v, failure = Nothing }, Cmd.none, NoEffect )

        RoleChosen v ->
            ( { model | role = v, failure = Nothing }, Cmd.none, NoEffect )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password, failure = Nothing }, Cmd.map PasswordMsg cmd, NoEffect )

        Save ->
            if model.saving then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( key, keys ) =
                        Api.takeKey model.keys

                    ( method, path ) =
                        case model.editing of
                            Just id ->
                                ( "PUT", "/api/users/" ++ String.fromInt id )

                            Nothing ->
                                ( "POST", "/api/users" )
                in
                ( { model | saving = True, keys = keys, failure = Nothing }
                , Api.requestIn (Settings.locale settings)
                    { method = method
                    , path = path
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "name", Encode.string model.name )
                                , ( "email", Encode.string model.email )
                                , ( "role", Encode.string model.role )
                                , ( "password", Encode.string (PasswordInput.value model.password) )
                                ]
                            )
                    , decoder = Api.Admin.userDecoder
                    , toMsg = Saved
                    }
                , NoEffect
                )

        Saved (Ok _) ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            ( { model | saving = False, modal = modal, keys = Api.settleKey (Ok ()) model.keys, users = Remote.refresh model.users }
            , Cmd.batch [ Cmd.map ModalMsg cmd, load ]
            , NoEffect
            )

        Saved (Err failure) ->
            ( { model | saving = False, failure = Just failure, keys = Api.settleKey (Err failure) model.keys }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )

        CloseModal ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, NoEffect )

        Ask user activate ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "" (ConfirmDialog.clearFailure model.dialog)
            in
            ( { model | dialog = dialog, target = Just ( user, activate ) }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        CancelDialog ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, target = Nothing }, Cmd.map DialogMsg cmd, NoEffect )

        Confirm ->
            case model.target of
                Just ( user, activate ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                    , Api.requestIn (Settings.locale settings)
                        { method = "POST"
                        , path =
                            "/api/users/"
                                ++ String.fromInt user.id
                                ++ (if activate then
                                        "/activate"

                                    else
                                        "/deactivate"
                                   )
                        , key = key
                        , body = Just (Encode.object [])
                        , decoder = Api.Admin.userDecoder
                        , toMsg = Toggled
                        }
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Toggled (Ok _) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, target = Nothing, keys = Api.settleKey (Ok ()) model.keys, users = Remote.refresh model.users }
            , Cmd.batch [ Cmd.map DialogMsg cmd, load ]
            , NoEffect
            )

        Toggled (Err failure) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog, keys = Api.settleKey (Err failure) model.keys }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


openModal : Maybe Int -> String -> String -> String -> Model -> ( Model, Cmd Msg, Effect )
openModal editing name email role model =
    let
        ( modal, cmd ) =
            Modal.open "" model.modal
    in
    ( { model
        | modal = modal
        , editing = editing
        , name = name
        , email = email
        , role = role
        , password = PasswordInput.clear model.password
        , failure = Nothing
      }
    , Cmd.map ModalMsg cmd
    , NoEffect
    )



-- VIEW


roles : List String
roles =
    [ "admin", "controller", "accountant", "sales", "auditor" ]


view : Settings -> Api.Session.User -> Model -> Html Msg
view settings me model =
    let
        locale =
            Settings.locale settings

        adminCount =
            model.users |> Remote.toMaybe |> Maybe.map (List.filter (\u -> u.role == "admin" && u.active) >> List.length) |> Maybe.withDefault 0
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = A.usersTitle locale
            , subtitle = A.usersIntro locale
            , back = Nothing
            , actions = [ Button.view [ Button.primary, Button.id "user-new", Button.onClick NewUser, Button.settings settings ] (A.newUser locale) ]
            , badges = []
            }
        , Table.view TableMsg
            [ Table.ariaLabel (A.usersTitle locale)
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.remote model.users
            , Table.onRetry Reload
            , Table.rowActions (rowActions locale me adminCount)
            ]
            model.table
        ]


columns : Settings -> List (Table.Column UserRow Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "name") (A.colName locale) .name [ Table.minWidth 180 ]
    , Table.text (Table.columnId "email") (A.colEmail locale) .email [ Table.minWidth 220 ]
    , Table.text (Table.columnId "role") (A.colRole locale) (\u -> Copy.roleName locale u.role) [ Table.width 140 ]
    , Table.badge (Table.columnId "active")
        (A.colStatus locale)
        (\u ->
            if u.active then
                ( Theme.Success, A.active locale )

            else
                ( Theme.Neutral, A.inactive locale )
        )
        []
    , Table.text (Table.columnId "login") (A.colLastLogin locale) (lastLogin settings) [ Table.width 200 ]
    ]


lastLogin : Settings -> UserRow -> String
lastLogin settings u =
    case Date.posixFromIso u.lastLogin of
        Just at ->
            Ui.dateTime settings at

        Nothing ->
            A.neverSignedIn (Settings.locale settings)


rowActions : Locale.Locale -> Api.Session.User -> Int -> UserRow -> List (Menu.Item Msg)
rowActions locale me adminCount u =
    let
        toggle =
            if u.active then
                if u.id == me.id then
                    Menu.disabledItem (Menu.item (A.deactivate locale ++ " (" ++ A.selfReason locale ++ ")") (Ask u False))

                else if u.role == "admin" && adminCount <= 1 then
                    Menu.disabledItem (Menu.item (A.deactivate locale ++ " (" ++ A.lastAdminReason locale ++ ")") (Ask u False))

                else
                    Menu.danger (Menu.item (A.deactivate locale) (Ask u False))

            else
                Menu.item (A.activate locale) (Ask u True)
    in
    [ Menu.item (A.edit locale) (EditUser u), toggle ]


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        problem field =
            model.failure |> Maybe.andThen (Api.fieldMessage field)

        -- a refusal that belongs to no field: your own role, the last administrator, no answer
        refused =
            case model.failure of
                Just failure ->
                    if List.any (\field -> problem field /= Nothing) [ "name", "email", "password" ] then
                        Html.text ""

                    else
                        Alert.view [ Alert.tone Theme.Danger, Alert.id "user-failure", Alert.settings settings ] (Api.explain locale failure)

                Nothing ->
                    Html.text ""

        ( title, message, confirm ) =
            case model.target of
                Just ( u, True ) ->
                    ( A.activate locale ++ " " ++ u.name, A.activateText locale u.name, A.activate locale )

                Just ( u, False ) ->
                    ( A.deactivate locale ++ " " ++ u.name, A.deactivateText locale u.name, A.deactivate locale )

                Nothing ->
                    ( "", "", "" )
    in
    [ Modal.view ModalMsg
        [ Modal.medium
        , Modal.onRequestClose CloseModal
        , Modal.settings settings
        , Modal.footer
            [ Button.view [ Button.secondary, Button.onClick CloseModal, Button.settings settings ] (A.cancel locale)
            , Button.view [ Button.primary, Button.id "user-save", Button.loading model.saving, Button.onClick Save, Button.settings settings ] (A.save locale)
            ]
        ]
        model.modal
        (if model.editing == Nothing then
            A.newUser locale

         else
            A.edit locale
        )
        [ Layout.stack [ Layout.gap 3 ]
            [ refused
            , TextInput.view [ TextInput.id "user-name", TextInput.label (A.nameLabel locale), TextInput.required, TextInput.value model.name, TextInput.onInput NameChanged, TextInput.errorMaybe (problem "name"), TextInput.settings settings ]
            , TextInput.view [ TextInput.id "user-email", TextInput.label (A.emailLabel locale), TextInput.required, TextInput.value model.email, TextInput.onInput EmailChanged, TextInput.errorMaybe (problem "email"), TextInput.settings settings ]
            , SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (A.roleLabel locale)
                , SegmentedControl.id "user-role"
                , SegmentedControl.options (List.map (\r -> SegmentedControl.option r (Copy.roleName locale r)) roles)
                , SegmentedControl.selected model.role
                , SegmentedControl.onChange RoleChosen
                ]
            , PasswordInput.view PasswordMsg
                ([ PasswordInput.label (A.passwordLabel locale)
                 , PasswordInput.hint (A.passwordHint locale (model.editing == Nothing))
                 , PasswordInput.newPassword
                 , PasswordInput.settings settings
                 , PasswordInput.errorMaybe (problem "password")
                 ]
                    ++ (if model.editing == Nothing then
                            [ PasswordInput.required ]

                        else
                            []
                       )
                )
                model.password
            ]
        ]
    , ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message message
        , ConfirmDialog.confirmLabel confirm
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel CancelDialog
        , ConfirmDialog.settings settings
        ]
        model.dialog
        title
    ]
