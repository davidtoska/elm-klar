module Page.Users exposing (Model, Msg, init, overlays, update, view)

{-| The users (screen 26, S22): a table, a modal to create or edit one, and a confirmation to
deactivate or activate. A user that somebody else changed meanwhile (a 409) is settled in the modal
field by field, with the `ConflictResolver`. Your own account and the last administrator show the action as disabled
with the reason in its label; the server refuses them as well.
-}

import Api
import Api.Admin exposing (UserRow)
import Api.Session
import Copy
import Copy.Admin as A
import Copy.Customers as Words
import Html exposing (Html)
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.ConflictResolver as ConflictResolver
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
import Ledger.Merge as Merge
import Ui exposing (Effect(..))


{-| What the modal edits, beside a new password.
-}
type alias Draft =
    { name : String, email : String, role : String }


type alias Model =
    { users : Remote (List UserRow)
    , table : Table.State Int
    , modal : Modal.State
    , editing : Maybe UserRow
    , draft : Draft
    , latest : Maybe UserRow
    , conflict : ConflictResolver.State
    , password : PasswordInput.State
    , failure : Maybe Remote.Problem
    , saving : Bool
    , dialog : ConfirmDialog.State
    , target : Maybe ( UserRow, Bool )
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = NoOp
    | GotUsers (Result Remote.Problem (List UserRow))
    | Reload
    | TableMsg Table.Msg
    | NewUser
    | EditUser UserRow
    | NameChanged String
    | EmailChanged String
    | RoleChosen String
    | PasswordMsg PasswordInput.Msg
    | ConflictMsg ConflictResolver.Msg
    | Merged
    | Save
    | Saved (KlarApi.Reply UserRow)
    | CloseModal
    | ModalMsg Modal.Msg
    | Ask UserRow Bool
    | Confirm
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Toggled (KlarApi.Reply UserRow)


init : String -> ( Model, Cmd Msg )
init seed =
    ( { users = Remote.NotAsked |> Remote.refresh
      , table = Table.init "users-table"
      , modal = Modal.init "user-modal"
      , editing = Nothing
      , draft = newDraft
      , latest = Nothing
      , conflict = ConflictResolver.init "user-conflict"
      , password = PasswordInput.init "user-password"
      , failure = Nothing
      , saving = False
      , dialog = ConfirmDialog.init "user-dialog"
      , target = Nothing
      , keys = KlarApi.keys (seed ++ "-users")
      , openings = KlarApi.keys (seed ++ "-users")
      }
    , load
    )


newDraft : Draft
newDraft =
    { name = "", email = "", role = "accountant" }


draftOf : UserRow -> Draft
draftOf user =
    { name = user.name, email = user.email, role = user.role }


load : Cmd Msg
load =
    Ui.get "/api/users" Api.Admin.usersDecoder GotUsers


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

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
            openModal Nothing newDraft model

        EditUser user ->
            openModal (Just user) (draftOf user) model

        NameChanged v ->
            ( edited (\draft -> { draft | name = v }) model, Cmd.none, NoEffect )

        EmailChanged v ->
            ( edited (\draft -> { draft | email = v }) model, Cmd.none, NoEffect )

        RoleChosen v ->
            ( edited (\draft -> { draft | role = v }) model, Cmd.none, NoEffect )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password, failure = Nothing }, Cmd.map PasswordMsg cmd, NoEffect )

        ConflictMsg inner ->
            let
                ( conflict, cmd ) =
                    ConflictResolver.update inner model.conflict
            in
            ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, NoEffect )

        Merged ->
            case model.latest of
                Just theirs ->
                    ( { model
                        | draft = Merge.apply (Settings.locale settings) parts model.conflict (versions model theirs)
                        , editing = Just theirs
                        , latest = Nothing
                        , conflict = ConflictResolver.reset model.conflict
                      }
                      -- the panel goes away with the button that was pressed
                    , Klar.focus "user-name" NoOp
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Save ->
            if model.saving then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( method, url ) =
                        case model.editing of
                            Just user ->
                                ( "PUT", "/api/users/" ++ String.fromInt user.id )

                            Nothing ->
                                ( "POST", "/api/users" )

                    ( keys, send ) =
                        Ui.write (Settings.locale settings)
                            { method = method
                            , url = url
                            , body =
                                Just
                                    (Encode.object
                                        [ ( "name", Encode.string model.draft.name )
                                        , ( "email", Encode.string model.draft.email )
                                        , ( "role", Encode.string model.draft.role )
                                        , ( "version", Encode.string (model.editing |> Maybe.map .version |> Maybe.withDefault "") )
                                        , ( "password", Encode.string (PasswordInput.value model.password) )
                                        ]
                                    )
                            }
                            Api.Admin.userDecoder
                            Saved
                            model.keys
                in
                ( { model | saving = True, keys = keys, failure = Nothing, latest = Nothing, conflict = ConflictResolver.reset model.conflict }, send, NoEffect )

        Saved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | saving = False, modal = modal, keys = keys, users = Remote.refresh model.users }
                    , Cmd.batch [ Cmd.map ModalMsg cmd, load ]
                    , NoEffect
                    )

                ( keys, Err failure ) ->
                    let
                        next =
                            { model | saving = False, keys = keys }
                    in
                    ( case Remote.extension "current" Api.Admin.userDecoder failure of
                        Just theirs ->
                            { next | latest = Just theirs }

                        Nothing ->
                            { next | failure = Just failure }
                    , Cmd.none
                    , Ui.unauthorized failure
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
                        ( keys, send ) =
                            Ui.writeAnew (Settings.locale settings)
                                { method = "POST"
                                , url =
                                    "/api/users/"
                                        ++ String.fromInt user.id
                                        ++ (if activate then
                                                "/activate"

                                            else
                                                "/deactivate"
                                           )
                                , body = Just (Encode.object [])
                                }
                                Api.Admin.userDecoder
                                Toggled
                                model.keys
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }, send, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Toggled reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | dialog = dialog, target = Nothing, keys = keys, users = Remote.refresh model.users }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, load ]
                    , NoEffect
                    )

                ( keys, Err failure ) ->
                    ( { model | dialog = ConfirmDialog.setFailed failure model.dialog, keys = keys }, Cmd.none, Ui.unauthorized failure )


{-| Every value of the modal, as a conflict settles it.
-}
parts : List (Merge.Part Draft)
parts =
    [ Merge.part "name" A.nameLabel (\_ -> identity) (.name >> Just) (\v draft -> { draft | name = Maybe.withDefault "" v })
    , Merge.part "email" A.emailLabel (\_ -> identity) (.email >> Just) (\v draft -> { draft | email = Maybe.withDefault "" v })
    , Merge.part "role" A.roleLabel Copy.roleName (.role >> Just) (\v draft -> { draft | role = Maybe.withDefault draft.role v })
    ]


versions : Model -> UserRow -> Merge.Versions Draft
versions model theirs =
    { base = Maybe.map draftOf model.editing, yours = model.draft, theirs = draftOf theirs }


edited : (Draft -> Draft) -> Model -> Model
edited change model =
    { model | draft = change model.draft, failure = Nothing }


openModal : Maybe UserRow -> Draft -> Model -> ( Model, Cmd Msg, Effect )
openModal editing draft model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings

        ( modal, cmd ) =
            Modal.open "" model.modal
    in
    ( { model
        | modal = modal
        , keys = keys
        , openings = openings
        , editing = editing
        , draft = draft
        , latest = Nothing
        , conflict = ConflictResolver.reset model.conflict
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

        conflict =
            case model.latest of
                Just theirs ->
                    Layout.stack [ Layout.gap 3 ]
                        [ Alert.view [ Alert.tone Theme.Warning, Alert.id "user-conflict-alert", Alert.title (A.userConflict locale), Alert.settings settings ] (Words.conflictText locale)
                        , ConflictResolver.view ConflictMsg
                            [ ConflictResolver.onApply (\_ -> Merged), ConflictResolver.settings settings ]
                            { label = A.userConflict locale
                            , ids = Ids.string
                            , fields = Remote.Loaded (Merge.fields locale parts (versions model theirs))
                            }
                            model.conflict
                        ]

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
            , conflict
            , TextInput.view [ TextInput.id "user-name", TextInput.label (A.nameLabel locale), TextInput.required, TextInput.value model.draft.name, TextInput.onInput NameChanged, TextInput.errorMaybe (problem "name"), TextInput.settings settings ]
            , TextInput.view [ TextInput.id "user-email", TextInput.label (A.emailLabel locale), TextInput.required, TextInput.value model.draft.email, TextInput.onInput EmailChanged, TextInput.errorMaybe (problem "email"), TextInput.settings settings ]
            , SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (A.roleLabel locale)
                , SegmentedControl.id "user-role"
                , SegmentedControl.options (List.map (\r -> SegmentedControl.option r (Copy.roleName locale r)) roles)
                , SegmentedControl.selected model.draft.role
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
