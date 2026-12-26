module Page.Users exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| Users (administrators): a server-paged table with the role and an active switch, a modal to
create and edit, and a confirmation before deactivating that names the open issues of the person.
-}

import Api exposing (Failure, Page)
import Api.Admin as Wire exposing (User)
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as Text
import Copy.Failure
import Dict exposing (Dict)
import Discard
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Form.Layout as FormLayout
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Url.Builder


type alias Model =
    { table : Table.State Int
    , filter : Select.State String
    , users : Remote (Page User)
    , generation : Int
    , modal : Modal.State
    , discard : Discard.State
    , editing : Maybe User
    , name : String
    , email : String
    , title : String
    , role : Select.State String
    , errors : Dict String String
    , busy : Bool
    , confirm : ConfirmDialog.State
    , target : Maybe User
    , unassign : Bool
    , keys : Api.KeyBook
    }


type Msg
    = TableMsg Table.Msg
    | FilterMsg (Select.Msg String)
    | RoleMsg (Select.Msg String)
    | Got Int (Result Failure (Page User))
    | Reload
    | OpenForm (Maybe User)
    | ModalMsg Modal.Msg
    | DiscardMsg Discard.Msg
    | DropForm
    | Cancel
    | Name String
    | Email String
    | Title String
    | Submit
    | Saved Bool (Result Failure User)
    | Toggle User Bool
    | ConfirmMsg ConfirmDialog.Msg
    | Unassign Bool
    | ConfirmDeactivate
    | Switched (Result Failure User)
    | FocusField String
    | NoOp


roleIds : List String
roleIds =
    [ "guest", "viewer", "member", "lead", "admin" ]


init : String -> ( Model, Cmd Msg )
init prefix =
    load
        { table = Table.init "users" |> Table.setSort [ ( Table.columnId "name", Table.Ascending ) ]
        , filter = Select.init "users-role-filter"
        , users = Remote.NotAsked
        , generation = 0
        , modal = Modal.init "user-modal"
        , discard = Discard.init "user-modal"
        , editing = Nothing
        , name = ""
        , email = ""
        , title = ""
        , role = Select.init "user-role" |> Select.setValue (Just "member")
        , errors = Dict.empty
        , busy = False
        , confirm = ConfirmDialog.init "user-deactivate"
        , target = Nothing
        , unassign = True
        , keys = Api.newKeyBook prefix
        }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        generation =
            model.generation + 1

        query =
            Table.query model.table

        ( sortColumn, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "name", Table.Ascending )
    in
    ( { model | generation = generation, users = Remote.refresh model.users }
    , Api.get
        (Url.Builder.relative [ "admin", "users" ]
            ([ Url.Builder.int "page" query.page
             , Url.Builder.int "pageSize" query.pageSize
             , Url.Builder.string "sort" (Table.columnName sortColumn)
             , Url.Builder.string "dir"
                (if direction == Table.Ascending then
                    "asc"

                 else
                    "desc"
                )
             ]
                ++ (Select.value model.filter |> Maybe.map (Url.Builder.string "role") |> Maybe.map List.singleton |> Maybe.withDefault [])
                ++ (if query.search == "" then
                        []

                    else
                        [ Url.Builder.string "q" query.search ]
                   )
            )
        )
        Wire.userPageDecoder
        (Got generation)
    )


expired : Result Failure a -> List Out
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


{-| Whether the form differs from the record it was opened on, or from an empty one.
-}
isChanged : Model -> Bool
isChanged model =
    let
        was get none =
            Maybe.map get model.editing |> Maybe.withDefault none
    in
    ( model.name, model.email, model.title ) /= ( was .name "", was .email "", was .title "" ) || Select.value model.role /= Just (was .role "member")


messages : Discard.Messages Msg
messages =
    { toModal = ModalMsg, toDiscard = DiscardMsg }


withoutOut : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
withoutOut ( model, cmd ) =
    ( model, cmd, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( loaded, request ) =
                        load { model | table = table }
                in
                ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, request ], [] )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        FilterMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.filter
            in
            if Select.value select /= Select.value model.filter then
                let
                    ( loaded, request ) =
                        load { model | filter = select, table = Table.setPage 1 model.table }
                in
                ( loaded, Cmd.batch [ Cmd.map FilterMsg cmd, request ], [] )

            else
                ( { model | filter = select }, Cmd.map FilterMsg cmd, [] )

        RoleMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.role
            in
            ( { model | role = select, errors = Dict.remove "role" model.errors }, Cmd.map RoleMsg cmd, [] )

        Got generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, [] )

            else
                ( { model | users = Remote.settle model.users (Result.mapError Api.failureProblem result) }, Cmd.none, expired result )

        Reload ->
            let
                ( loaded, cmd ) =
                    load model
            in
            ( loaded, cmd, [] )

        OpenForm record ->
            let
                ( modal, cmd ) =
                    Modal.open
                        (if record == Nothing then
                            "user-new"

                         else
                            "user-edit"
                        )
                        model.modal
            in
            ( { model
                | modal = modal
                , editing = record
                , name = Maybe.map .name record |> Maybe.withDefault ""
                , email = Maybe.map .email record |> Maybe.withDefault ""
                , title = Maybe.map .title record |> Maybe.withDefault ""
                , role = Select.setValue (Just (Maybe.map .role record |> Maybe.withDefault "member")) model.role
                , errors = Dict.empty
              }
            , Cmd.map ModalMsg cmd
            , []
            )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        Cancel ->
            Discard.request messages (isChanged model) model |> withoutOut

        DiscardMsg inner ->
            Discard.update messages inner model |> withoutOut

        DropForm ->
            Discard.drop messages model |> withoutOut

        Name text ->
            ( { model | name = text, errors = Dict.remove "name" model.errors }, Cmd.none, [] )

        Email text ->
            ( { model | email = text, errors = Dict.remove "email" model.errors }, Cmd.none, [] )

        Title text ->
            ( { model | title = text, errors = Dict.remove "title" model.errors }, Cmd.none, [] )

        Submit ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    role =
                        Select.value model.role |> Maybe.withDefault "member"

                    ( method, path, body ) =
                        case model.editing of
                            Nothing ->
                                ( "POST"
                                , "users"
                                , E.object [ ( "name", E.string model.name ), ( "email", E.string model.email ), ( "title", E.string model.title ), ( "role", E.string role ) ]
                                )

                            Just user ->
                                ( "PUT"
                                , "users/" ++ String.fromInt user.id
                                , E.object [ ( "name", E.string model.name ), ( "title", E.string model.title ), ( "role", E.string role ), ( "version", E.int user.version ) ]
                                )

                    ( key, keys ) =
                        Api.keyFor body model.keys
                in
                ( { model | busy = True, errors = Dict.empty, keys = keys }
                , Api.send { method = method, path = path, body = Just body, key = Just key } Wire.userDecoder (Saved (model.editing == Nothing))
                , []
                )

        Saved created (Ok user) ->
            let
                ( modal, modalCmd ) =
                    Modal.close model.modal

                ( loaded, cmd ) =
                    load { model | modal = modal, busy = False, keys = Api.keyDone model.keys }
            in
            ( loaded
            , Cmd.batch [ Cmd.map ModalMsg modalCmd, cmd ]
            , [ Notify
                    (if created then
                        Text.userCreated l user.name

                     else
                        Text.userSaved l user.name
                    )
              ]
            )

        Saved _ (Err failure) ->
            ( { model | busy = False, errors = problemFields l failure }, FormLayout.focusSummary formId NoOp, expired (Err failure) )

        FocusField id ->
            ( model, Klar.focus id NoOp, [] )

        NoOp ->
            ( model, Cmd.none, [] )

        Toggle user on ->
            if on then
                let
                    body =
                        E.object [ ( "active", E.bool True ), ( "version", E.int user.version ) ]

                    ( key, keys ) =
                        Api.keyFor body model.keys
                in
                ( { model | keys = keys }
                , Api.send { method = "PUT", path = "users/" ++ String.fromInt user.id, body = Just body, key = Just key } Wire.userDecoder Switched
                , []
                )

            else
                let
                    ( confirm, cmd ) =
                        ConfirmDialog.open ("user-active-" ++ String.fromInt user.id) (ConfirmDialog.clearFailure model.confirm)
                in
                ( { model | confirm = confirm, target = Just user, unassign = user.openIssues > 0 }, Cmd.map ConfirmMsg cmd, [] )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] )

        Unassign on ->
            ( { model | unassign = on }, Cmd.none, [] )

        ConfirmDeactivate ->
            case model.target of
                Just user ->
                    let
                        body =
                            E.object [ ( "active", E.bool False ), ( "unassign", E.bool model.unassign ), ( "version", E.int user.version ) ]

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }
                    , Api.send { method = "PUT", path = "users/" ++ String.fromInt user.id, body = Just body, key = Just key } Wire.userDecoder Switched
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Switched (Ok user) ->
            let
                ( confirm, confirmCmd ) =
                    ConfirmDialog.close model.confirm

                ( loaded, cmd ) =
                    load { model | confirm = confirm, target = Nothing, keys = Api.keyDone model.keys }
            in
            ( loaded, Cmd.batch [ Cmd.map ConfirmMsg confirmCmd, cmd ], [ Notify (Text.userSaved l user.name) ] )

        Switched (Err failure) ->
            if ConfirmDialog.isOpen model.confirm || failure.status == 401 then
                ( { model | confirm = ConfirmDialog.setFailed (Api.failureProblem failure) model.confirm, keys = Api.keyDone model.keys }
                , Cmd.none
                , expired (Err failure)
                )

            else
                -- Switched on again, which asks nothing: there is no dialog to say it in.
                ( { model | keys = Api.keyDone model.keys }, Cmd.none, [ Refused (Copy.Failure.message l failure) ] )


formId : String
formId =
    "user-form"


{-| The faults of the form in the order of its fields, each with the field that has it.
-}
problems : Model -> List { field : String, message : String }
problems model =
    [ "name", "email", "title", "role" ]
        |> List.filterMap (\name -> Dict.get name model.errors |> Maybe.map (\message -> { field = "user-" ++ name, message = message }))


problemFields : Locale -> Failure -> Dict String String
problemFields l failure =
    if Dict.isEmpty failure.fields then
        Dict.singleton "name" (Copy.Failure.message l failure)

    else
        failure.fields


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Text.usersTitle l)
            , PageHeader.subtitle (Text.usersHint l)
            , PageHeader.actions [ Button.view [ Button.primary, Button.id "new-user", Button.onClick (OpenForm Nothing), Button.settings ctx.settings ] (Text.newUser l) ]
            ]
        , Select.view FilterMsg
            [ Select.label (Text.roleLabel l)
            , Select.options (List.map (\r -> Select.option r (Text.roleName l r)) roleIds)
            , Select.clearable
            , Select.placeholder (Text.allLabel l)
            , Select.settings ctx.settings
            ]
            model.filter
        , rowsTable ctx model
        ]


rowsTable : Context -> Model -> Html Msg
rowsTable ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.ariaLabel (Text.usersTitle l)
        , Table.remote (Remote.map .items model.users)
        , Table.server { total = Remote.toMaybe model.users |> Maybe.map .total }
        , Table.columns
            [ Table.text (Table.columnId "name") (Copy.name l) .name [ Table.minWidth 180 ]
            , Table.text (Table.columnId "email") (Copy.email l) .email [ Table.minWidth 220 ]
            , Table.text (Table.columnId "title") (Text.titleLabel l) .title [ Table.minWidth 140 ]
            , Table.custom (Table.columnId "role") (Text.roleLabel l) (\u -> Badge.view [ Badge.settings ctx.settings ] (Text.roleName l u.role)) [ Table.width 130 ]
            , Table.int (Table.columnId "open") (Text.openIssues l) .openIssues [ Table.width 110, Table.unsortable, Table.alignRight ]
            , Table.custom (Table.columnId "active")
                (Text.activeLabel l)
                (\u ->
                    Switch.view
                        [ Switch.checked u.active
                        , Switch.ariaLabel (Text.activeLabel l ++ ": " ++ u.name)
                        , Switch.id ("user-active-" ++ String.fromInt u.id)
                        , Switch.disabled (u.id == ctx.me)
                        , Switch.onCheck (Toggle u)
                        , Switch.settings ctx.settings
                        ]
                )
                [ Table.width 140, Table.unsortable ]
            ]
        , Table.rowActions (\u -> [ Menu.item (Copy.edit l) (OpenForm (Just u)) ])
        , Table.searchable
        , Table.searchPlaceholder (Text.searchUsers l)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings ctx.settings
        , Table.onRetry Reload
        , Table.onRefresh Reload
        , Table.emptyState [ EmptyState.title (Text.noUsers l), EmptyState.settings ctx.settings ]
        ]
        model.table


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        name =
            Maybe.map .name model.target |> Maybe.withDefault ""

        open =
            Maybe.map .openIssues model.target |> Maybe.withDefault 0
    in
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy model.busy
        , Modal.onRequestClose Cancel
        , Modal.footer
            [ Button.view [ Button.secondary, Button.onClick Cancel, Button.settings ctx.settings ] (Copy.cancel l)
            , Button.view [ Button.primary, Button.id "user-save", Button.loading model.busy, Button.onClick Submit, Button.settings ctx.settings ]
                (if model.editing == Nothing then
                    Text.createUser l

                 else
                    Copy.save l
                )
            ]
        ]
        model.modal
        (if model.editing == Nothing then
            Text.newUser l

         else
            Text.editUser l
        )
        [ Layout.stack [ Layout.gap 3 ]
            ([ FormLayout.errorSummary
                [ FormLayout.id formId
                , FormLayout.labels [ ( "user-name", Copy.name l ), ( "user-email", Copy.email l ), ( "user-title", Text.titleLabel l ), ( "user-role", Text.roleLabel l ) ]
                , FormLayout.onFocusField FocusField
                , FormLayout.settings ctx.settings
                ]
                (problems model)
             , TextInput.view [ TextInput.label (Copy.name l), TextInput.id "user-name", TextInput.value model.name, TextInput.onInput Name, TextInput.settings ctx.settings, TextInput.required, TextInput.errorMaybe (Dict.get "name" model.errors) ]
             ]
                ++ (if model.editing == Nothing then
                        [ TextInput.view [ TextInput.label (Copy.email l), TextInput.id "user-email", TextInput.email, TextInput.value model.email, TextInput.onInput Email, TextInput.settings ctx.settings, TextInput.required, TextInput.errorMaybe (Dict.get "email" model.errors), TextInput.hint (Text.noPasswordHint l) ] ]

                    else
                        []
                   )
                ++ [ TextInput.view [ TextInput.label (Text.titleLabel l), TextInput.id "user-title", TextInput.value model.title, TextInput.onInput Title, TextInput.settings ctx.settings, TextInput.errorMaybe (Dict.get "title" model.errors) ]
                   , Select.view RoleMsg
                        [ Select.label (Text.roleLabel l)
                        , Select.options (List.map (\r -> Select.option r (Text.roleName l r |> (\n -> n ++ ": " ++ Text.roleHint l r))) roleIds)
                        , Select.required
                        , Select.errorMaybe (Dict.get "role" model.errors)
                        , Select.settings ctx.settings
                        ]
                        model.role
                   ]
            )
        ]
    , Discard.view ctx.settings { toDiscard = DiscardMsg, onDiscard = DropForm } model.discard
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (Text.deactivateBody l open)
        , ConfirmDialog.body
            (if open > 0 then
                [ Switch.view [ Switch.label (Text.unassign l), Switch.id "user-unassign", Switch.checked model.unassign, Switch.onCheck Unassign, Switch.settings ctx.settings ] ]

             else
                []
            )
        , ConfirmDialog.confirmLabel (Text.deactivate l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmDeactivate
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Text.deactivateTitle l name)
    ]
