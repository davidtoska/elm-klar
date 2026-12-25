module Page.Staff exposing (Model, Msg, enter, init, overlays, update, view)

{-| Staff administration (screen 43, part one): the people of Fjordbase who sign in to the
platform, with invite, role and deactivate, and the five fixed staff roles as a locked
`PermissionMatrix`. The last active admin is kept by the server (409 `lastAdmin`).
-}

import Api
import Api.Admin as Admin exposing (Staff, StaffData)
import Conflict
import Context exposing (Context, Out(..))
import Copy.Admin as Texts
import Copy.Members as MemberTexts
import Copy.Roles as RoleTexts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PasswordInput as PasswordInput
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui


type alias Model =
    { data : Remote StaffData
    , table : Table.State Int
    , matrix : PermissionMatrix.State
    , dialog : Modal.State
    , editing : Maybe Staff
    , name : String
    , email : String
    , password : PasswordInput.State
    , role : Select.State String
    , errors : Dict String String
    , busy : Bool
    , conflict : Conflict.State Staff
    , toggled : Maybe Int
    , keys : Api.Keys
    }


type Msg
    = Got (Result Api.Failure StaffData)
    | Retry
    | TableMsg Table.Msg
    | MatrixMsg PermissionMatrix.Msg
    | OpenAdd
    | OpenEdit Staff
    | ModalMsg Modal.Msg
    | CloseDialog
    | NameInput String
    | EmailInput String
    | PasswordMsg PasswordInput.Msg
    | RoleMsg (Select.Msg String)
    | ConflictMsg Conflict.Msg
    | Submit
    | Saved Bool (Result Api.Failure Staff)
    | Toggle Staff
    | Toggled Bool (Result Api.Failure Staff)


init : Model
init =
    { data = Remote.NotAsked
    , table = Table.init "staff"
    , matrix = PermissionMatrix.init "staff-matrix"
    , dialog = Modal.init "staff-dialog"
    , editing = Nothing
    , name = ""
    , email = ""
    , password = PasswordInput.init "staff-password"
    , role = Select.init "staff-role" |> Select.setValue (Just "viewer")
    , errors = Dict.empty
    , busy = False
    , conflict = Conflict.init "staff-conflict"
    , toggled = Nothing
    , keys = Api.initKeys
    }


fetch : Context -> Cmd Msg
fetch context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/staff"
        , key = ""
        , body = Nothing
        , decoder = Admin.staffDataDecoder
        , toMsg = Got
        }


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    ( { model | data = Remote.refresh model.data, keys = Api.initKeys }, fetch context, [] )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger failure.message ]


type alias Draft =
    { name : String, role : String }


draftOf : Model -> Draft
draftOf model =
    { name = model.name, role = Select.value model.role |> Maybe.withDefault "viewer" }


subject : Locale -> Conflict.Subject Staff Draft
subject locale =
    { draftOf = \person -> { name = person.name, role = person.role }
    , parts =
        [ Conflict.part "name" (Texts.colName locale) .name (\from into -> { into | name = from.name })
        , Conflict.part "role" (Texts.roleLabel locale) (.role >> Texts.roleName locale) (\from into -> { into | role = from.role })
        ]
    }


roles : List String
roles =
    [ "admin", "support", "billing", "engineer", "viewer" ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got result ->
            case result of
                Ok data ->
                    -- the active come first, so the row of a person who was switched off or on moves, and its menu button loses the focus
                    ( { model | data = Remote.settle model.data (Ok data), toggled = Nothing }
                    , Cmd.none
                    , Maybe.map (\id -> [ FocusOn (Table.rowActionsId Ids.int id model.table) ]) model.toggled |> Maybe.withDefault []
                    )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        ( { model | data = Remote.settle model.data (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | data = Remote.refresh model.data }, fetch context, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    PermissionMatrix.update inner model.matrix
            in
            ( { model | matrix = matrix }, Cmd.map MatrixMsg cmd, [] )

        OpenAdd ->
            let
                ( dialog, cmd ) =
                    Modal.open "staff-add" model.dialog
            in
            ( { model
                | dialog = dialog
                , editing = Nothing
                , name = ""
                , email = ""
                , password = PasswordInput.clear model.password
                , role = Select.setValue (Just "viewer") model.role
                , errors = Dict.empty
                , conflict = Conflict.close model.conflict
                , busy = False
              }
            , Cmd.map ModalMsg cmd
            , []
            )

        OpenEdit person ->
            let
                ( dialog, cmd ) =
                    Modal.open (Table.rowActionsId Ids.int person.id model.table) model.dialog
            in
            ( { model
                | dialog = dialog
                , editing = Just person
                , name = person.name
                , email = person.email
                , password = PasswordInput.clear model.password
                , role = Select.setValue (Just person.role) model.role
                , errors = Dict.empty
                , conflict = Conflict.close model.conflict
                , busy = False
              }
            , Cmd.map ModalMsg cmd
            , []
            )

        ModalMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map ModalMsg cmd, [] )

        CloseDialog ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map ModalMsg cmd, [] )

        NameInput text ->
            ( { model | name = text }, Cmd.none, [] )

        EmailInput text ->
            ( { model | email = text }, Cmd.none, [] )

        PasswordMsg inner ->
            let
                ( password, cmd ) =
                    PasswordInput.update inner model.password
            in
            ( { model | password = password }, Cmd.map PasswordMsg cmd, [] )

        RoleMsg inner ->
            let
                ( role, cmd ) =
                    Select.update inner model.role
            in
            ( { model | role = role }, Cmd.map RoleMsg cmd, [] )

        ConflictMsg inner ->
            case Conflict.update (subject locale) (draftOf model) inner model.conflict of
                ( conflict, cmd, Just ( latest, draft ) ) ->
                    ( { model | conflict = conflict, editing = Just latest, name = draft.name, role = Select.setValue (Just draft.role) model.role }
                    , Cmd.map ConflictMsg cmd
                    , [ FocusOn "staff-save" ]
                    )

                ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        Submit ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys

                    role =
                        Maybe.withDefault "viewer" (Select.value model.role)

                    ( method, path, payload ) =
                        case model.editing of
                            Just person ->
                                ( "PUT"
                                , "/api/staff/" ++ String.fromInt person.id
                                , Encode.object [ ( "name", Encode.string model.name ), ( "role", Encode.string role ), ( "version", Encode.int person.version ) ]
                                )

                            Nothing ->
                                ( "POST"
                                , "/api/staff"
                                , Encode.object
                                    [ ( "name", Encode.string model.name )
                                    , ( "email", Encode.string model.email )
                                    , ( "role", Encode.string role )
                                    , ( "password", Encode.string (PasswordInput.value model.password) )
                                    ]
                                )
                in
                ( { model | busy = True, keys = keys, errors = Dict.empty }
                , Api.request
                    { locale = locale
                    , method = method
                    , path = path
                    , key = key
                    , body = Just payload
                    , decoder = Admin.staffDecoder
                    , toMsg = Saved (model.editing == Nothing)
                    }
                , []
                )

        Saved created result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Ok _ ->
                    let
                        ( dialog, cmd ) =
                            Modal.close settled.dialog
                    in
                    ( { settled | dialog = dialog, data = Remote.refresh settled.data }
                    , Cmd.batch [ Cmd.map ModalMsg cmd, fetch context ]
                    , [ Notify Theme.Success
                            (if created then
                                Texts.staffAdded locale

                             else
                                Texts.staffSaved locale
                            )
                      , CheckSession
                      ]
                    )

                Err failure ->
                    if failure.status == 422 then
                        ( { settled | errors = failure.fields }, Cmd.none, Context.refused (List.map (\field -> ( field, "staff-" ++ field )) [ "name", "email", "role", "password" ]) failure )

                    else if failure.code == "conflict" then
                        case ( model.editing, Api.changedMeanwhile Admin.staffDecoder failure ) of
                            ( Just base, Just latest ) ->
                                if Conflict.nothingNew (subject locale) base latest then
                                    update context Submit { settled | editing = Just latest }

                                else
                                    ( { settled | conflict = Conflict.open base latest failure.message settled.conflict, data = Remote.refresh settled.data }
                                    , fetch context
                                    , [ FocusOn "staff-conflict" ]
                                    )

                            _ ->
                                ( settled, Cmd.none, failed failure )

                    else if failure.status == 409 then
                        ( { settled | errors = Dict.singleton "role" failure.message, data = Remote.refresh settled.data }, fetch context, [ FocusOn "staff-role" ] )

                    else
                        ( settled, Cmd.none, failed failure )

        Toggle person ->
            let
                ( key, keys ) =
                    Api.takeKey context.keySeed model.keys
            in
            ( { model | keys = keys }
            , Api.request
                { locale = locale
                , method = "POST"
                , path =
                    "/api/staff/"
                        ++ String.fromInt person.id
                        ++ (if person.active then
                                "/deactivate"

                            else
                                "/reactivate"
                           )
                , key = key
                , body = Just (Encode.object [])
                , decoder = Admin.staffDecoder
                , toMsg = Toggled person.active
                }
            , []
            )

        Toggled wasActive result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok person ->
                    ( { settled | data = Remote.refresh settled.data, toggled = Just person.id }
                    , fetch context
                    , [ Notify Theme.Success
                            (if wasActive then
                                Texts.deactivated locale person.name

                             else
                                Texts.reactivated locale person.name
                            )
                      ]
                    )

                Err failure ->
                    ( settled, Cmd.none, failed failure )


canManage : Context -> Bool
canManage context =
    Context.can context "staff.manage"


rowMenu : Context -> Staff -> List (Menu.Item Msg)
rowMenu context person =
    let
        locale =
            Settings.locale context.settings
    in
    if canManage context then
        [ Menu.item (Texts.staffEdit locale) (OpenEdit person) |> Menu.withIcon Icon.edit
        , if person.active then
            Menu.item (Texts.deactivate locale) (Toggle person) |> Menu.danger |> Menu.withIcon Icon.userX

          else
            Menu.item (Texts.reactivate locale) (Toggle person) |> Menu.withIcon Icon.userCheck
        ]

    else
        []


columns : Context -> List (Table.Column Staff Msg)
columns context =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.text (Table.columnId "name") (Texts.colName locale) .name [ Table.minWidth 180 ]
    , Table.text (Table.columnId "email") (Texts.colEmail locale) .email [ Table.minWidth 240 ]
    , Table.text (Table.columnId "role") (Texts.colRole locale) (\p -> Texts.roleName locale p.role) [ Table.width 160 ]
    , Table.badge (Table.columnId "status")
        (Texts.colStatus locale)
        (\p ->
            ( if p.active then
                Theme.Success

              else
                Theme.Neutral
            , Texts.statusName locale p.active
            )
        )
        [ Table.width 140 ]
    , Table.text (Table.columnId "mfa") (Texts.colMfa locale) (\p -> Texts.mfaName locale p.mfa) [ Table.width 130 ]
    , Table.text (Table.columnId "seen")
        (Texts.colLastSeen locale)
        (\p -> Maybe.map (Settings.dateTime context.settings) p.lastSeenAt |> Maybe.withDefault "-")
        [ Table.width 170 ]
    ]


matrixOf : Context -> StaffData -> PermissionMatrix.Matrix String String
matrixOf context data =
    let
        locale =
            Settings.locale context.settings

        group permission =
            String.split "." permission |> List.head |> Maybe.withDefault permission
    in
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r.role (Texts.roleName locale r.role) |> PermissionMatrix.locked (Texts.lockedRole locale)) data.roles
        , roleKey = identity
        , permissions = List.map (\p -> PermissionMatrix.permission p (RoleTexts.permissionLabel locale p) |> PermissionMatrix.inGroup (Texts.groupLabel locale (group p))) data.permissions
        , permissionKey = identity
        , cell =
            \role permission ->
                data.roles
                    |> List.filter (\r -> r.role == role)
                    |> List.head
                    |> Maybe.map (\r -> List.member permission r.permissions)
                    |> Maybe.withDefault False
                    |> PermissionMatrix.fromBool
                    |> PermissionMatrix.direct
        }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        editing =
            model.editing /= Nothing
    in
    [ Modal.view ModalMsg
        [ Modal.small
        , Modal.onRequestClose CloseDialog
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "staff-cancel", Button.onClick CloseDialog, Button.settings context.settings ] (Texts.cancel locale)
            , Button.view [ Button.primary, Button.id "staff-save", Button.loading model.busy, Button.onClick Submit, Button.settings context.settings ] (Texts.save locale)
            ]
        , Modal.settings context.settings
        ]
        model.dialog
        (if editing then
            Texts.staffEdit locale

         else
            Texts.addStaff locale
        )
        [ Layout.stack [ Layout.gap 3 ]
            (Conflict.view context.settings ConflictMsg (subject locale) (draftOf model) model.conflict
                ++ [ TextInput.view
                        [ TextInput.id "staff-name"
                        , TextInput.label (Texts.colName locale)
                        , TextInput.value model.name
                        , TextInput.onInput NameInput
                        , TextInput.errorMaybe (Dict.get "name" model.errors)
                        , TextInput.settings context.settings
                        ]
                   , TextInput.view
                        [ TextInput.id "staff-email"
                        , TextInput.label (Texts.colEmail locale)
                        , TextInput.email
                        , TextInput.value model.email
                        , TextInput.onInput EmailInput
                        , TextInput.readOnly editing
                        , TextInput.errorMaybe (Dict.get "email" model.errors)
                        , TextInput.settings context.settings
                        ]
                   , Select.view RoleMsg
                        ([ Select.options (List.map (\r -> Select.option r (Texts.roleName locale r)) roles)
                         , Select.label (Texts.roleLabel locale)
                         , Select.errorMaybe (Dict.get "role" model.errors)
                         , Select.settings context.settings
                         ]
                            ++ (if Maybe.map .id model.editing == Just context.user.id then
                                    [ Select.disabled True, Select.hint (MemberTexts.ownRole locale) ]

                                else
                                    []
                               )
                        )
                        model.role
                   ]
                ++ (if editing then
                        []

                    else
                        [ PasswordInput.view PasswordMsg
                            [ PasswordInput.label (Texts.passwordLabel locale)
                            , PasswordInput.hint (Texts.passwordHint locale)
                            , PasswordInput.errorMaybe (Dict.get "password" model.errors)
                            , PasswordInput.settings context.settings
                            ]
                            model.password
                        ]
                   )
            )
        ]
    ]


content : Context -> Model -> StaffData -> List (Html Msg)
content context model data =
    let
        locale =
            Settings.locale context.settings
    in
    [ Table.view TableMsg
        [ Table.ariaLabel (Texts.tableLabel locale)
        , Table.settings context.settings
        , Table.columns (columns context)
        , Table.remote (Remote.Loaded data.items)
        , Table.rowId Ids.int .id
        , Table.rowActions (rowMenu context)
        , Table.emptyState [ EmptyState.title (Texts.staffTitle locale) ]
        ]
        model.table
    , Card.view [ Card.title (Texts.matrixTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.caption (Texts.matrixIntro locale)
            , PermissionMatrix.view MatrixMsg
                [ PermissionMatrix.ariaLabel (Texts.matrixLabel locale)
                , PermissionMatrix.maxHeight 420
                , PermissionMatrix.settings context.settings
                ]
                model.matrix
                (matrixOf context data)
            ]
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        actions =
            if canManage context then
                [ Button.view [ Button.primary, Button.id "staff-add", Button.icon Icon.plus, Button.onClick OpenAdd, Button.settings context.settings ] (Texts.addStaff locale) ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.staffTitle locale, subtitle = Texts.staffIntro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.data (content context model))
    }
