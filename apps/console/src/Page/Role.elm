module Page.Role exposing (Model, Msg, enter, init, isDirty, optionsUrl, overlays, update, view)

{-| One role: rename it, change its description and base, see who holds it, give it to more
members through the "Add members" drawer (a `MultiSelect` with `serverSearch`, saved through
the members bulk route), and delete it. A system role is read-only. A role that is in use
cannot be deleted: the dialog shows the server's `roleInUse` message with the count.
-}

import Api
import Api.Members as MembersApi exposing (Member)
import Api.Roles as Roles exposing (Role)
import Conflict
import Context exposing (Context, Out(..))
import Copy
import Copy.Roles as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Transport
import Ui
import Url.Builder


type alias Model =
    { tenantId : Int
    , id : Int
    , role : Remote Role
    , members : Remote (List Member)
    , name : String
    , description : String
    , base : Select.State Int
    , errors : Dict String String
    , conflict : Conflict.State Role
    , busy : Bool
    , dialog : ConfirmDialog.State
    , drawer : Drawer.State
    , pick : MultiSelect.State Int
    , found : Remote (List (Select.Option Int))
    , adding : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int Int (Result Remote.Problem Role)
    | MembersGot Int (Result Remote.Problem (List Member))
    | Retry
    | NameInput String
    | DescriptionInput String
    | BaseMsg (Select.Msg Int)
    | SaveRole
    | RoleSaved (KlarApi.Reply Role)
    | ConflictMsg Conflict.Msg
    | AskDelete
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted (KlarApi.Reply ())
    | OpenAdd
    | DrawerMsg Drawer.Msg
    | CloseAdd
    | PickMsg (MultiSelect.Msg Int)
    | Found String (Result Remote.Problem (List Roles.Option))
    | AddSave
    | Added (KlarApi.Reply Int)


init : Model
init =
    { tenantId = 0
    , id = 0
    , role = Remote.NotAsked
    , members = Remote.NotAsked
    , name = ""
    , description = ""
    , base = Select.init "role-base"
    , errors = Dict.empty
    , conflict = Conflict.init "role-conflict"
    , busy = False
    , dialog = ConfirmDialog.init "role-delete-dialog"
    , drawer = Drawer.init "role-add-drawer"
    , pick = MultiSelect.init "role-add-members"
    , found = Remote.NotAsked
    , adding = False
    , keys = KlarApi.keys ""
    }


isDirty : Model -> Bool
isDirty model =
    case Remote.toMaybe model.role of
        Just role ->
            not role.system
                && (model.name /= role.name || model.description /= role.description || Select.value model.base /= role.baseId)

        Nothing ->
            False


path : Int -> String
path tenantId =
    "/api/tenants/" ++ String.fromInt tenantId


fetchRole : Context -> Int -> Int -> Cmd Msg
fetchRole context tenantId id =
    Transport.send (Settings.locale context.settings)
        (KlarApi.get (path tenantId ++ "/roles/" ++ String.fromInt id) (Decode.field "role" Roles.roleDecoder))
        (Got tenantId id)


fetchMembers : Context -> Int -> Int -> Cmd Msg
fetchMembers context tenantId id =
    Transport.send (Settings.locale context.settings)
        (KlarApi.get (path tenantId ++ "/members?pageSize=100&sort=name&role=" ++ String.fromInt id) (Decode.field "items" (Decode.list MembersApi.memberDecoder)))
        (MembersGot id)


{-| The members who do not have the role and whose name or address holds what was typed.
-}
optionsUrl : Int -> Int -> String -> String
optionsUrl tenantId roleId query =
    path tenantId ++ "/members/options" ++ Url.Builder.toQuery [ Url.Builder.int "notRole" roleId, Url.Builder.string "q" query ]


search : Context -> Model -> String -> Cmd Msg
search context model query =
    Transport.send (Settings.locale context.settings)
        (KlarApi.get (optionsUrl model.tenantId model.id query) Roles.optionsDecoder)
        (Found query)


enter : Context -> Int -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context tenantId id model =
    let
        base =
            if model.tenantId == tenantId && model.id == id then
                model

            else
                { init | tenantId = tenantId, id = id, keys = KlarApi.keys "" }

        -- the page starts from what is saved
        opened =
            Remote.toMaybe base.role |> Maybe.map (\role -> withRole role base) |> Maybe.withDefault base
    in
    ( { opened | role = Remote.refresh base.role, members = Remote.refresh base.members }
    , Cmd.batch [ fetchRole context tenantId id, fetchMembers context tenantId id ]
    , []
    )


withRole : Role -> Model -> Model
withRole role model =
    { model
        | role = Remote.Loaded role
        , name = role.name
        , description = role.description
        , base = model.base |> Select.setValue role.baseId
        , busy = False
        , errors = Dict.empty
        , conflict = Conflict.close model.conflict
    }


type alias Draft =
    { name : String, description : String, base : Maybe Int }


draftOf : Model -> Draft
draftOf model =
    { name = model.name, description = model.description, base = Select.value model.base }


subject : Locale -> Conflict.Subject Role Draft
subject locale =
    { draftOf = \role -> { name = role.name, description = role.description, base = role.baseId }
    , parts =
        [ Conflict.part "name" (Texts.nameLabel locale) .name (\from into -> { into | name = from.name })
        , Conflict.part "description" (Texts.descriptionLabel locale) .description (\from into -> { into | description = from.description })
        , Conflict.part "baseRoleId" (Texts.baseLabel locale) (.base >> baseName locale) (\from into -> { into | base = from.base })
        ]
    }


baseName : Locale -> Maybe Int -> String
baseName locale base =
    List.filter (\( id, _ ) -> Just id == base) systemRoles
        |> List.head
        |> Maybe.map (Tuple.second >> Copy.tenantRoleName locale)
        |> Maybe.withDefault "-"


failed : Locale -> Remote.Problem -> List Out
failed locale failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        [ Notify Theme.Danger (Api.message locale failure) ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings
    in
    case msg of
        Got tenantId id result ->
            if tenantId /= model.tenantId || id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok role ->
                        case ( isDirty model, Remote.toMaybe model.role ) of
                            ( True, Just before ) ->
                                -- what is written stays, with the version it was written against
                                ( { model | role = Remote.Loaded before }, Cmd.none, [] )

                            _ ->
                                ( withRole role model, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | role = Remote.settle model.role (Err failure) }, Cmd.none, [] )

        MembersGot id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok members ->
                        ( { model | members = Remote.Loaded members }, Cmd.none, [] )

                    Err failure ->
                        ( { model | members = Remote.settle model.members (Err failure) }, Cmd.none, failed locale failure |> List.filter (\o -> o == SessionEnded) )

        Retry ->
            ( { model | role = Remote.refresh model.role, members = Remote.refresh model.members }
            , Cmd.batch [ fetchRole context model.tenantId model.id, fetchMembers context model.tenantId model.id ]
            , []
            )

        NameInput text ->
            ( { model | name = text }, Cmd.none, [] )

        DescriptionInput text ->
            ( { model | description = text }, Cmd.none, [] )

        BaseMsg inner ->
            let
                ( base, cmd ) =
                    Select.update inner model.base
            in
            ( { model | base = base }, Cmd.map BaseMsg cmd, [] )

        SaveRole ->
            case Remote.toMaybe model.role of
                Just role ->
                    if model.busy then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( keys, request ) =
                                Context.write context
                                    { method = "PUT"
                                    , url = path model.tenantId ++ "/roles/" ++ String.fromInt model.id
                                    , body =
                                        Just
                                            (Roles.encodeRole
                                                { version = role.version
                                                , name = model.name
                                                , description = model.description
                                                , baseRoleId = Maybe.withDefault 0 (Select.value model.base)
                                                }
                                            )
                                    }
                                    (Decode.field "role" Roles.roleDecoder)
                                    model.keys
                        in
                        ( { model | busy = True, keys = keys, errors = Dict.empty }
                        , Transport.send locale request RoleSaved
                        , []
                        )

                Nothing ->
                    ( model, Cmd.none, [] )

        RoleSaved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case result of
                Ok role ->
                    ( withRole role settled, Cmd.none, [ Notify Theme.Success (Texts.saved locale) ] )

                Err failure ->
                    case ( Remote.toMaybe model.role, Api.changedMeanwhile (Decode.field "role" Roles.roleDecoder) failure ) of
                        ( Just before, Just latest ) ->
                            if Conflict.nothingNew (subject locale) before latest then
                                update context SaveRole { settled | role = Remote.Loaded latest }

                            else
                                ( { settled | conflict = Conflict.open before latest (Api.message locale failure) settled.conflict }, Cmd.none, [ FocusOn "role-conflict" ] )

                        _ ->
                            ( { settled | errors = KlarApi.fields failure }
                            , Cmd.none
                            , if Remote.kind failure == Remote.validation then
                                Context.refused locale [ ( "name", "role-name" ), ( "description", "role-description" ), ( "baseRoleId", "role-base" ) ] failure

                              else
                                failed locale failure
                            )

        ConflictMsg inner ->
            case Conflict.update (subject locale) (draftOf model) inner model.conflict of
                ( conflict, cmd, Just ( latest, draft ) ) ->
                    ( { model | conflict = conflict, role = Remote.Loaded latest, name = draft.name, description = draft.description, base = Select.setValue draft.base model.base }
                    , Cmd.map ConflictMsg cmd
                    , [ FocusOn
                            (if draft == (subject locale).draftOf latest then
                                "role-name"

                             else
                                "role-save"
                            )
                      ]
                    )

                ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

        AskDelete ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "role-delete" model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        CancelDelete ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] )

        ConfirmDelete ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.write context
                            { method = "DELETE", url = path model.tenantId ++ "/roles/" ++ String.fromInt model.id, body = Just (Encode.object []) }
                            (Decode.succeed ())
                            model.keys
                in
                ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }
                , Transport.send locale request Deleted
                , []
                )

        Deleted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close settled.dialog
                    in
                    ( { settled | dialog = dialog, role = Remote.NotAsked }
                    , Cmd.map DialogMsg cmd
                    , [ Notify Theme.Success (Texts.deleted locale), Go (Route.href (Route.TenantRoles model.tenantId)) ]
                    )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed failure settled.dialog }
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                      else
                        []
                    )

        OpenAdd ->
            let
                ( drawer, cmd ) =
                    Drawer.open "role-add-members-open" model.drawer
            in
            ( { model | drawer = drawer, pick = MultiSelect.clear model.pick, found = Remote.NotAsked }
            , Cmd.batch [ Cmd.map DrawerMsg cmd, search context model "" ]
            , []
            )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        CloseAdd ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        PickMsg inner ->
            let
                ( pick, cmd ) =
                    MultiSelect.update inner model.pick
            in
            if MultiSelect.query pick /= MultiSelect.query model.pick then
                ( { model | pick = pick, found = Remote.refresh model.found }
                , Cmd.batch [ Cmd.map PickMsg cmd, search context model (MultiSelect.query pick) ]
                , []
                )

            else
                ( { model | pick = pick }, Cmd.map PickMsg cmd, [] )

        Found query result ->
            if query /= MultiSelect.query model.pick then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok options ->
                        let
                            shown =
                                List.map (\o -> Select.option o.id (o.name ++ " (" ++ o.email ++ ")")) options
                        in
                        ( { model | found = Remote.Loaded shown }, Cmd.none, [] )

                    Err failure ->
                        ( { model | found = Remote.settle model.found (Err failure) }, Cmd.none, failed locale failure )

        AddSave ->
            let
                ids =
                    MultiSelect.values model.pick
            in
            if List.isEmpty ids || model.adding then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.writeAnew context
                            { method = "POST"
                            , url = path model.tenantId ++ "/members/bulk"
                            , body = Just (Encode.object [ ( "action", Encode.string "setRole" ), ( "roleId", Encode.int model.id ), ( "ids", Encode.list Encode.int ids ) ])
                            }
                            (Decode.field "changed" Decode.int)
                            model.keys
                in
                ( { model | adding = True, keys = keys }
                , Transport.send locale request Added
                , []
                )

        Added reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, adding = False }
            in
            case result of
                Ok changed ->
                    let
                        ( drawer, cmd ) =
                            Drawer.close settled.drawer
                    in
                    ( { settled | drawer = drawer, members = Remote.refresh settled.members, role = Remote.refresh settled.role }
                    , Cmd.batch [ Cmd.map DrawerMsg cmd, fetchMembers context model.tenantId model.id, fetchRole context model.tenantId model.id ]
                    , [ Notify Theme.Success (Texts.membersAdded locale changed) ]
                    )

                Err failure ->
                    ( settled, Cmd.none, failed locale failure )


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Texts.deleteAsk locale model.name)
        , ConfirmDialog.confirmLabel (Texts.deleteLabel locale)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel CancelDelete
        , ConfirmDialog.settings context.settings
        ]
        model.dialog
        (Texts.deleteAsk locale model.name)
    , Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseAdd
        , Drawer.footer
            [ Button.view [ Button.secondary, Button.id "role-add-cancel", Button.onClick CloseAdd, Button.settings context.settings ] (Texts.discard locale)
            , Button.view
                [ Button.primary
                , Button.id "role-add-save"
                , Button.loading model.adding
                , Button.disabled (List.isEmpty (MultiSelect.values model.pick))
                , Button.onClick AddSave
                , Button.settings context.settings
                ]
                (Texts.addMembersSave locale)
            ]
        , Drawer.settings context.settings
        ]
        model.drawer
        (Texts.addMembersTitle locale)
        [ MultiSelect.view PickMsg
            [ MultiSelect.serverSearch
            , MultiSelect.remote model.found
            , MultiSelect.label (Texts.addMembers locale)
            , MultiSelect.searchPlaceholder (Texts.addMembersPlaceholder locale)
            , MultiSelect.settings context.settings
            ]
            model.pick
        ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        canManage =
            Context.canInTenant context "role.manage"

        heading =
            Remote.toMaybe model.role |> Maybe.map (.name >> Copy.tenantRoleName locale) |> Maybe.withDefault (Copy.roleTitle locale)
    in
    { header =
        Ui.pageHeader
            { title = heading
            , subtitle = ""
            , actions =
                Button.view
                    [ Button.secondary
                    , Button.id "role-back"
                    , Button.href (Link.internal (Route.href (Route.TenantRoles model.tenantId)))
                    , Button.settings context.settings
                    ]
                    (Copy.roles locale)
                    :: (case Remote.toMaybe model.role of
                            Just role ->
                                if canManage && not role.system then
                                    [ Button.view
                                        [ Button.danger
                                        , Button.id "role-delete"
                                        , Button.icon Icon.trash
                                        , Button.onClick AskDelete
                                        , Button.settings context.settings
                                        ]
                                        (Texts.deleteLabel locale)
                                    ]

                                else
                                    []

                            Nothing ->
                                []
                       )
            }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.role (body context model))
    }


body : Context -> Model -> Role -> List (Html Msg)
body context model role =
    let
        locale =
            Settings.locale context.settings

        editable =
            Context.canInTenant context "role.manage" && not role.system
    in
    [ Card.view [ Card.title (Copy.roleTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            ((if role.system then
                [ Alert.view [ Alert.tone Theme.Info, Alert.settings context.settings ] (Texts.systemRoleNote locale) ]

              else
                []
             )
                ++ Conflict.view context.settings ConflictMsg (subject locale) (draftOf model) model.conflict
                ++ [ TextInput.view
                        [ TextInput.id "role-name"
                        , TextInput.label (Texts.nameLabel locale)
                        , TextInput.value model.name
                        , TextInput.onInput NameInput
                        , TextInput.disabled (not editable)
                        , TextInput.errorMaybe (Dict.get "name" model.errors)
                        , TextInput.settings context.settings
                        ]
                   , TextInput.view
                        [ TextInput.id "role-description"
                        , TextInput.label (Texts.descriptionLabel locale)
                        , TextInput.value model.description
                        , TextInput.onInput DescriptionInput
                        , TextInput.disabled (not editable)
                        , TextInput.errorMaybe (Dict.get "description" model.errors)
                        , TextInput.settings context.settings
                        ]
                   ]
                ++ (if role.system then
                        []

                    else
                        [ Select.view BaseMsg
                            [ Select.options (baseOptions locale role)
                            , Select.label (Texts.baseLabel locale)
                            , Select.disabled (not editable)
                            , Select.errorMaybe (Dict.get "baseRoleId" model.errors)
                            , Select.settings context.settings
                            ]
                            model.base
                        ]
                   )
                ++ (if editable then
                        [ Layout.row []
                            [ Button.view
                                [ Button.primary
                                , Button.id "role-save"
                                , Button.loading model.busy
                                , Button.ariaDisabled (not (isDirty model))
                                , Button.onClick SaveRole
                                , Button.settings context.settings
                                ]
                                (Texts.saveRole locale)
                            ]
                        ]

                    else
                        []
                   )
            )
        ]
    , Card.view [ Card.title (Texts.effectiveTitle locale) ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.caption (Texts.effectiveHint locale)
            , Text.paragraph (String.join ", " (List.map (Texts.permissionLabel locale) role.effective))
            ]
        ]
    , Card.view [ Card.title (Texts.membersTitle locale) ]
        [ Layout.stack [ Layout.gap 2 ]
            ((if Context.canInTenant context "member.update" && Context.canInTenant context "role.manage" then
                [ Layout.row []
                    [ Button.view
                        [ Button.secondary
                        , Button.id "role-add-members-open"
                        , Button.icon Icon.userPlus
                        , Button.onClick OpenAdd
                        , Button.settings context.settings
                        ]
                        (Texts.addMembers locale)
                    ]
                ]

              else
                []
             )
                ++ RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ]
                    model.members
                    (\members ->
                        if List.isEmpty members then
                            [ Text.paragraph (Texts.noMembers locale) ]

                        else
                            List.map
                                (\m ->
                                    Layout.row []
                                        [ Button.view
                                            [ Button.link
                                            , Button.id ("role-member-" ++ String.fromInt m.id)
                                            , Button.href (Link.internal (Route.href (Route.TenantMember model.tenantId m.id)))
                                            , Button.settings context.settings
                                            ]
                                            (m.name ++ " - " ++ m.email)
                                        ]
                                )
                                members
                    )
            )
        ]
    ]


{-| The five system roles have the ids 1 to 5 on every tenant.
-}
systemRoles : List ( Int, String )
systemRoles =
    [ ( 1, "Owner" ), ( 2, "Admin" ), ( 3, "Developer" ), ( 4, "Billing" ), ( 5, "Member" ) ]


baseOptions : Locale -> Role -> List (Select.Option Int)
baseOptions locale role =
    List.filterMap
        (\( id, name ) -> Just (Select.option id (Copy.tenantRoleName locale name)))
        systemRoles
        |> (\options ->
                if role.system then
                    []

                else
                    options
           )
