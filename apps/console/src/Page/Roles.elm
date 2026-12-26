module Page.Roles exposing (Model, Msg, enter, init, isDirty, overlays, update, view)

{-| The roles of a tenant as a `PermissionMatrix`: system roles locked, custom roles editable.
A change is a draft until Save; Save first asks the server what it would do (the impact) and
the `ConfirmDialog` lists it. A refused save keeps the unsaved marks and shows the server's
message in an `Alert` above the matrix; what someone else has saved already leaves the draft. A change that would take Manage roles from the
signed-in person's own role is dropped here, with the same `Alert`.
-}

import Api
import Api.Roles as Roles exposing (Impact, Matrix, Role)
import Context exposing (Context, Out(..))
import Copy
import Copy.Roles as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Roles.Draft as Draft exposing (Draft)
import Route
import Ui


type alias Row =
    { roleId : Int
    , permission : String
    , access : String
    , version : Int
    }


type alias Model =
    { tenantId : Int
    , matrix : Remote Matrix
    , draft : Draft
    , access : PermissionMatrix.State
    , alert : Maybe ( Theme.Tone, String )
    , lockedOut : Bool
    , asking : Bool
    , pending : Maybe ( List Row, Impact )
    , dialog : ConfirmDialog.State
    , newDialog : Modal.State
    , newName : String
    , newDescription : String
    , newBase : Select.State Int
    , newErrors : Dict String String
    , newBusy : Bool
    , keys : Api.Keys
    }


type Msg
    = Got Int (Result Api.Failure Matrix)
    | Retry
    | MatrixMsg PermissionMatrix.Msg
    | CellsChanged (List (PermissionMatrix.Change Role String))
    | Save
    | Discard
    | Impacted (Result Api.Failure Impact)
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Cancel
    | Saved (Result Api.Failure Matrix)
    | OpenNew
    | NewMsg Modal.Msg
    | CloseNew
    | NameInput String
    | DescriptionInput String
    | BaseMsg (Select.Msg Int)
    | CreateRole
    | Created (Result Api.Failure Role)


init : Model
init =
    { tenantId = 0
    , matrix = Remote.NotAsked
    , draft = Dict.empty
    , access = PermissionMatrix.init "role-matrix"
    , alert = Nothing
    , lockedOut = False
    , asking = False
    , pending = Nothing
    , dialog = ConfirmDialog.init "roles-save-dialog"
    , newDialog = Modal.init "new-role-dialog"
    , newName = ""
    , newDescription = ""
    , newBase = Select.init "new-role-base"
    , newErrors = Dict.empty
    , newBusy = False
    , keys = Api.initKeys
    }


isDirty : Model -> Bool
isDirty model =
    not (Dict.isEmpty model.draft)


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId ++ "/roles"


fetch : Context -> Int -> Cmd Msg
fetch context tenantId =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path tenantId ++ "/matrix"
        , key = ""
        , body = Nothing
        , decoder = Roles.matrixDecoder
        , toMsg = Got tenantId
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId model =
    let
        base =
            if model.tenantId == tenantId then
                model

            else
                { init | tenantId = tenantId, keys = Api.initKeys }
    in
    ( { base
        | matrix = Remote.refresh base.matrix
        , alert =
            if isDirty base then
                base.alert

            else
                Nothing
      }
    , fetch context tenantId
    , []
    )


failed : Api.Failure -> List Out
failed failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


refused : Api.Failure -> Model -> Model
refused failure model =
    { model | alert = Just ( Theme.Danger, failure.message ) }


{-| The matrix as it is on the server now, with the changes that are still changes on top. When none is left, or a role is gone, the page says so.
-}
received : Locale -> Matrix -> Model -> Model
received locale matrix model =
    let
        ( draft, dropped ) =
            Draft.rebase matrix model.draft
    in
    { model
        | matrix = Remote.Loaded matrix
        , draft = draft
        , alert =
            case dropped of
                Draft.NothingDropped ->
                    model.alert

                Draft.AllSaved ->
                    Just ( Theme.Info, Texts.alreadySaved locale )

                Draft.RoleGone ->
                    Just ( Theme.Warning, Texts.roleGone locale )
    }



-- THE MATRIX


toMatrix : Context -> Model -> Matrix -> PermissionMatrix.Matrix Role String
toMatrix context model matrix =
    let
        locale =
            Settings.locale context.settings
    in
    PermissionMatrix.matrix
        { roles =
            List.map
                (\r ->
                    if r.system then
                        PermissionMatrix.role r (Copy.tenantRoleName locale r.name) |> PermissionMatrix.locked (Texts.systemLocked locale (Copy.tenantRoleName locale r.name))

                    else
                        PermissionMatrix.role r (Copy.tenantRoleName locale r.name)
                )
                matrix.roles
        , roleKey = .id >> String.fromInt
        , permissions =
            List.concatMap
                (\g ->
                    List.map
                        (\p -> PermissionMatrix.permission p (Texts.permissionLabel locale p) |> PermissionMatrix.inGroup (Texts.groupLabel locale g.key))
                        g.permissions
                )
                matrix.groups
        , permissionKey = identity
        , cell =
            \role permission ->
                if model.lockedOut && isOwnManage context role permission then
                    PermissionMatrix.refused (Texts.ownLockout locale) (Draft.cellOf locale model.draft role permission)

                else
                    Draft.cellOf locale model.draft role permission
        }


{-| The cell a person may not turn off: Manage roles in their own role.
-}
isOwnManage : Context -> Role -> String -> Bool
isOwnManage context role permission =
    context.user.roleId == Just role.id && permission == "role.manage"


unsaved : Context -> Model -> Matrix -> List Row
unsaved context model matrix =
    PermissionMatrix.unsavedChanges (Draft.cellOf (Settings.locale context.settings) Dict.empty) (toMatrix context model matrix)
        |> List.map
            (\c ->
                { roleId = (PermissionMatrix.changedRole c).id
                , permission = PermissionMatrix.changedPermission c
                , access =
                    case PermissionMatrix.newAccess c of
                        Just a ->
                            Draft.accessText (PermissionMatrix.isGranted a)

                        Nothing ->
                            "inherit"
                , version = (PermissionMatrix.changedRole c).version
                }
            )


{-| One change of the matrix: a draft entry, unless it is what the server has, or it would take
Manage roles from the person's own role (then the cell says that it was refused).
-}
applyChange : Context -> PermissionMatrix.Change Role String -> ( Draft, Bool ) -> ( Draft, Bool )
applyChange context change ( draft, lockedOut ) =
    let
        role =
            PermissionMatrix.changedRole change

        permission =
            PermissionMatrix.changedPermission change

        value =
            case PermissionMatrix.newAccess change of
                Just a ->
                    Draft.accessText (PermissionMatrix.isGranted a)

                Nothing ->
                    "inherit"

        stays =
            case value of
                "granted" ->
                    True

                "denied" ->
                    False

                _ ->
                    List.member permission role.inherited
    in
    if isOwnManage context role permission && not stays then
        ( draft, True )

    else if value == Draft.savedText role permission then
        ( Dict.remove ( role.id, permission ) draft, lockedOut )

    else
        ( Dict.insert ( role.id, permission ) value draft, lockedOut )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got tenantId result ->
            if tenantId /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok matrix ->
                        ( received locale matrix model, Cmd.none, [] )

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | matrix = Remote.settle model.matrix (Err (Api.toProblem failure)) }, Cmd.none, [] )

        Retry ->
            ( { model | matrix = Remote.refresh model.matrix }, fetch context model.tenantId, [] )

        MatrixMsg inner ->
            let
                ( access, cmd ) =
                    PermissionMatrix.update inner model.access
            in
            ( { model | access = access }, Cmd.map MatrixMsg cmd, [] )

        CellsChanged changes ->
            let
                ( draft, lockedOut ) =
                    List.foldl (applyChange context) ( model.draft, False ) changes
            in
            ( { model | draft = draft, lockedOut = lockedOut, alert = Nothing }, Cmd.none, [] )

        Discard ->
            ( { model | draft = Dict.empty, lockedOut = False, alert = Nothing }, Cmd.none, [] )

        Save ->
            case Remote.toMaybe model.matrix of
                Just matrix ->
                    let
                        rows =
                            unsaved context model matrix
                    in
                    if List.isEmpty rows || model.asking then
                        ( model, Cmd.none, [] )

                    else
                        ( { model | asking = True, alert = Nothing }
                        , Api.request
                            { locale = locale
                            , method = "POST"
                            , path = path model.tenantId ++ "/matrix/impact"
                            , key = ""
                            , body = Just (Roles.encodeChanges rows)
                            , decoder = Roles.impactDecoder
                            , toMsg = Impacted
                            }
                        , []
                        )

                Nothing ->
                    ( model, Cmd.none, [] )

        Impacted result ->
            case ( result, Remote.toMaybe model.matrix ) of
                ( Ok impact, Just matrix ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open "roles-save" model.dialog
                    in
                    ( { model | asking = False, pending = Just ( unsaved context model matrix, impact ), dialog = dialog }
                    , Cmd.map DialogMsg cmd
                    , []
                    )

                ( Err failure, _ ) ->
                    ( refused failure { model | asking = False }
                    , if failure.status == 404 then
                        fetch context model.tenantId

                      else
                        Cmd.none
                    , failed failure
                    )

                _ ->
                    ( { model | asking = False }, Cmd.none, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        Cancel ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                closeDialog model

        Confirm ->
            case model.pending of
                Just ( rows, _ ) ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( key, keys ) =
                                Api.takeKey context.keySeed model.keys
                        in
                        ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                        , Api.request
                            { locale = locale
                            , method = "PUT"
                            , path = path model.tenantId ++ "/matrix"
                            , key = key
                            , body = Just (Roles.encodeChanges rows)
                            , decoder = Roles.matrixDecoder
                            , toMsg = Saved
                            }
                        , []
                        )

                Nothing ->
                    ( model, Cmd.none, [] )

        Saved result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
            in
            case result of
                Ok matrix ->
                    let
                        ( closed, cmd, _ ) =
                            closeDialog { settled | matrix = Remote.Loaded matrix, draft = Dict.empty, alert = Nothing }
                    in
                    ( closed, cmd, [ Notify Theme.Success (Texts.saved locale) ] )

                Err failure ->
                    let
                        latest =
                            Api.changedMeanwhile Roles.matrixDecoder failure

                        ( closed, cmd, _ ) =
                            closeDialog (Maybe.map (received locale) latest |> Maybe.withDefault identity |> (\show -> show (refused failure settled)))
                    in
                    ( closed
                    , Cmd.batch
                        [ cmd
                        , if latest == Nothing && (failure.status == 409 || failure.status == 404) then
                            fetch context model.tenantId

                          else
                            Cmd.none
                        ]
                    , failed failure
                    )

        OpenNew ->
            let
                ( dialog, cmd ) =
                    Modal.open "roles-new" model.newDialog
            in
            ( { model | newDialog = dialog, newName = "", newDescription = "", newErrors = Dict.empty, newBusy = False, newBase = defaultBase model }
            , Cmd.map NewMsg cmd
            , []
            )

        NewMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.newDialog
            in
            ( { model | newDialog = dialog }, Cmd.map NewMsg cmd, [] )

        CloseNew ->
            let
                ( dialog, cmd ) =
                    Modal.close model.newDialog
            in
            ( { model | newDialog = dialog }, Cmd.map NewMsg cmd, [] )

        NameInput text ->
            ( { model | newName = text }, Cmd.none, [] )

        DescriptionInput text ->
            ( { model | newDescription = text }, Cmd.none, [] )

        BaseMsg inner ->
            let
                ( base, cmd ) =
                    Select.update inner model.newBase
            in
            ( { model | newBase = base }, Cmd.map BaseMsg cmd, [] )

        CreateRole ->
            if model.newBusy then
                ( model, Cmd.none, [] )

            else
                let
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | newBusy = True, keys = keys, newErrors = Dict.empty }
                , Api.request
                    { locale = locale
                    , method = "POST"
                    , path = path model.tenantId
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "name", Encode.string model.newName )
                                , ( "description", Encode.string model.newDescription )
                                , ( "baseRoleId", Encode.int (Maybe.withDefault 0 (Select.value model.newBase)) )
                                ]
                            )
                    , decoder = Decode.field "role" Roles.roleDecoder
                    , toMsg = Created
                    }
                , []
                )

        Created result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, newBusy = False }
            in
            case result of
                Ok role ->
                    let
                        ( dialog, cmd ) =
                            Modal.close settled.newDialog
                    in
                    ( { settled | newDialog = dialog, matrix = Remote.refresh settled.matrix }
                    , Cmd.batch [ Cmd.map NewMsg cmd, fetch context model.tenantId ]
                    , [ Notify Theme.Success (Texts.created locale role.name) ]
                    )

                Err failure ->
                    ( { settled | newErrors = failure.fields }
                    , Cmd.none
                    , if failure.status == 422 then
                        Context.refused [ ( "name", "new-role-name" ), ( "description", "new-role-description" ), ( "baseRoleId", "new-role-base" ) ] failure

                      else
                        failed failure
                    )


defaultBase : Model -> Select.State Int
defaultBase model =
    model.newBase
        |> Select.setValue
            (Remote.toMaybe model.matrix
                |> Maybe.andThen (\m -> List.filter .system m.roles |> List.reverse |> List.head)
                |> Maybe.map .id
            )


closeDialog : Model -> ( Model, Cmd Msg, List Out )
closeDialog model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd, [] )



-- VIEW


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        impactDialog =
            case model.pending of
                Just ( rows, impact ) ->
                    [ ConfirmDialog.view DialogMsg
                        [ ConfirmDialog.message (Texts.matrixIntro locale)
                        , ConfirmDialog.consequences
                            (List.map (\i -> Texts.affected locale (Copy.tenantRoleName locale i.roleName) i.permission i.access i.membersAffected) impact.items
                                ++ impact.warnings
                            )
                        , ConfirmDialog.confirmLabel (Texts.confirmSave locale)
                        , ConfirmDialog.tone Theme.Warning
                        , ConfirmDialog.onConfirm Confirm
                        , ConfirmDialog.onCancel Cancel
                        , ConfirmDialog.settings context.settings
                        ]
                        model.dialog
                        (Texts.impactTitle locale (List.length rows))
                    ]

                Nothing ->
                    []

        baseOptions =
            Remote.toMaybe model.matrix
                |> Maybe.map (\m -> List.filter .system m.roles |> List.map (\r -> Select.option r.id (Copy.tenantRoleName locale r.name)))
                |> Maybe.withDefault []

        newDialog =
            [ Modal.view NewMsg
                [ Modal.small
                , Modal.onRequestClose CloseNew
                , Modal.busy model.newBusy
                , Modal.footer
                    [ Button.view [ Button.secondary, Button.id "new-role-cancel", Button.onClick CloseNew, Button.settings context.settings ] (Texts.discard locale)
                    , Button.view [ Button.primary, Button.id "new-role-create", Button.loading model.newBusy, Button.onClick CreateRole, Button.settings context.settings ] (Texts.newRoleCreate locale)
                    ]
                , Modal.settings context.settings
                ]
                model.newDialog
                (Texts.newRoleTitle locale)
                [ Layout.stack [ Layout.gap 3 ]
                    [ TextInput.view
                        [ TextInput.id "new-role-name"
                        , TextInput.label (Texts.nameLabel locale)
                        , TextInput.value model.newName
                        , TextInput.onInput NameInput
                        , TextInput.errorMaybe (Dict.get "name" model.newErrors)
                        , TextInput.settings context.settings
                        ]
                    , TextInput.view
                        [ TextInput.id "new-role-description"
                        , TextInput.label (Texts.descriptionLabel locale)
                        , TextInput.value model.newDescription
                        , TextInput.onInput DescriptionInput
                        , TextInput.errorMaybe (Dict.get "description" model.newErrors)
                        , TextInput.settings context.settings
                        ]
                    , Select.view BaseMsg
                        [ Select.options baseOptions
                        , Select.label (Texts.baseLabel locale)
                        , Select.errorMaybe (Dict.get "baseRoleId" model.newErrors)
                        , Select.settings context.settings
                        ]
                        model.newBase
                    ]
                ]
            ]
    in
    impactDialog ++ newDialog


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        canManage =
            Context.canInTenant context "role.manage"

        dirty =
            isDirty model

        actions =
            if canManage then
                [ Button.view
                    [ Button.primary
                    , Button.id "roles-new"
                    , Button.icon Icon.plus
                    , Button.onClick OpenNew
                    , Button.disabled (Remote.toMaybe model.matrix == Nothing)
                    , Button.settings context.settings
                    ]
                    (Texts.newRole locale)
                ]

            else
                []

        toolbar =
            [ Button.view
                [ Button.primary
                , Button.small
                , Button.id "roles-save"

                -- not `disabled`: the button turns off when it has done its work, and would drop the focus
                , Button.ariaDisabled (not dirty)
                , Button.loading model.asking
                , Button.onClick Save
                , Button.settings context.settings
                ]
                (Texts.save locale)
            , Button.view
                [ Button.secondary
                , Button.small
                , Button.id "roles-discard"
                , Button.ariaDisabled (not dirty)
                , Button.onClick Discard
                , Button.settings context.settings
                ]
                (Texts.discard locale)
            ]

        matrixAttributes =
            [ PermissionMatrix.ariaLabel (Texts.matrixLabel locale)
            , PermissionMatrix.saved (Draft.cellOf locale Dict.empty)
            , PermissionMatrix.onRetry Retry
            , PermissionMatrix.settings context.settings
            ]
                ++ (if canManage then
                        [ PermissionMatrix.onChange CellsChanged, PermissionMatrix.toolbarActions toolbar ]

                    else
                        []
                   )
    in
    { header = Ui.pageHeader { title = Copy.roles locale, subtitle = Texts.matrixIntro locale, actions = actions }
    , body =
        Layout.stack [ Layout.gap 3 ]
            ((case model.alert of
                Just ( tone, message ) ->
                    [ Alert.view [ Alert.tone tone, Alert.id "roles-alert", Alert.settings context.settings ] message ]

                Nothing ->
                    []
             )
                ++ (if canManage then
                        []

                    else
                        [ Alert.view [ Alert.tone Theme.Info, Alert.settings context.settings ] (Texts.noPermission locale) ]
                   )
                ++ [ PermissionMatrix.viewRemote MatrixMsg
                        matrixAttributes
                        model.access
                        (Remote.map (toMatrix context model) model.matrix)
                   , roleLinks context model
                   ]
            )
    }


roleLinks : Context -> Model -> Html Msg
roleLinks context model =
    case Remote.toMaybe model.matrix of
        Just matrix ->
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (List.map
                    (\r ->
                        Button.view
                            [ Button.ghost
                            , Button.small
                            , Button.id ("role-link-" ++ String.fromInt r.id)
                            , Button.href (Link.internal (Route.href (Route.TenantRole model.tenantId r.id)))
                            , Button.settings context.settings
                            ]
                            (Copy.tenantRoleName (Settings.locale context.settings) r.name ++ " (" ++ Format.int (Settings.locale context.settings) r.members ++ ")")
                    )
                    matrix.roles
                )

        Nothing ->
            Text.paragraph ""
