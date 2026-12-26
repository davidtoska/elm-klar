module Page.People exposing (Model, Msg, Out(..), enter, init, isDirty, leave, overlays, update, view)

{-| Screen 34, People and roles (H25): the list of `P/memberships` with search, role and state, one
dialog for every change (`Page.PersonForm`), and the read-only matrix of what each role may do,
which the server builds from the table it checks requests against.
-}

import Api exposing (Failure)
import Api.Admin as Admin exposing (Matrix, Options, Person)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy
import Copy.Admin as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Transfer as Transfer
import Narrowed
import Page.PersonForm as PersonForm exposing (Mode(..), Values)
import Route
import Url.Builder


type Tab
    = PeopleTab
    | MatrixTab


type alias Model =
    { tabs : Tabs.State Tab
    , list : ServerList.State String Person
    , asked : Bool
    , role : Select.State String
    , options : Remote Options
    , matrix : Remote Matrix
    , access : PermissionMatrix.State
    , mode : Mode
    , who : Maybe Person
    , form : Form.State ()
    , warehouses : Transfer.State String
    , modal : Modal.State
    , confirm : ConfirmDialog.State
    , pending : Maybe { ticket : Submission.Ticket, values : Values }
    , sequence : Int
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | ListMsg (ServerList.Msg Person)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Person))
    | SetStatus String
    | RoleMsg (Select.Msg String)
    | ClearFilters
    | GotOptions (Result Failure Options)
    | GotMatrix (Result Failure Matrix)
    | RetryMatrix
    | MatrixMsg PermissionMatrix.Msg
    | Opened Mode String (Maybe Person)
    | FormMsg Form.Msg
    | WarehousesMsg (Transfer.Msg String)
    | ModalMsg Modal.Msg
    | ConfirmMsg ConfirmDialog.Msg
    | Cancelled
    | Save
    | Saved (Result Failure Outcome)


type Out
    = Stay
    | Replace String
    | SignedOut Failure


init : Model
init =
    { tabs = Tabs.init "people-tabs" PeopleTab
    , list =
        (ServerList.init "people" []).state
            |> ServerList.setParamNames (Narrowed.names "memberships")
            |> ServerList.setDefaultSort [ ( Table.columnId "title", Table.Ascending ) ]
            |> .state
    , asked = False
    , role = Select.init "people-role"
    , options = Remote.NotAsked
    , matrix = Remote.NotAsked
    , access = PermissionMatrix.init "role-matrix"
    , mode = Invite
    , who = Nothing
    , form = PersonForm.fill Invite Nothing
    , warehouses = Transfer.init "person-warehouses"
    , modal = Modal.init "person-dialog"
    , confirm = ConfirmDialog.init "person-confirm"
    , pending = Nothing
    , sequence = 0
    }


leave : Model -> Model
leave model =
    { model | modal = init.modal, confirm = init.confirm, pending = Nothing }


{-| The open dialog has something that is not saved.
-}
isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.modal
        && (Form.isDirty model.form || List.sort (Transfer.values model.warehouses) /= List.sort (model.who |> Maybe.map (.warehouses >> List.map .id) |> Maybe.withDefault []))


enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, out ) =
            follow scope
                model
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    ( { next | options = Remote.refresh model.options, matrix = Remote.refresh model.matrix }
    , Cmd.batch
        [ cmd
        , Api.get (scope "people/options") Admin.optionsDecoder GotOptions
        , Api.get (scope "permissions") Admin.matrixDecoder GotMatrix
        ]
    , out
    )


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        TabsMsg inner ->
            Tabs.update inner model.tabs |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, Stay ))

        ListMsg inner ->
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    ended failure (follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list))

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetStatus value ->
            follow scope model (set "status" value model.list)

        RoleMsg inner ->
            let
                ( role, cmd ) =
                    Select.update inner model.role

                next =
                    { model | role = role }
            in
            if Select.value role == Select.value model.role then
                ( next, Cmd.map RoleMsg cmd, Stay )

            else
                follow scope next (set "role" (Maybe.withDefault "" (Select.value role)) next.list)
                    |> (\( m, c, out ) -> ( m, Cmd.batch [ c, Cmd.map RoleMsg cmd ], out ))

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)

        GotOptions result ->
            settled (\remote -> { model | options = remote }) model.options result

        GotMatrix result ->
            settled (\remote -> { model | matrix = remote }) model.matrix result

        RetryMatrix ->
            ( { model | matrix = Remote.refresh model.matrix }, Api.get (scope "permissions") Admin.matrixDecoder GotMatrix, Stay )

        MatrixMsg inner ->
            PermissionMatrix.update inner model.access |> (\( access, cmd ) -> ( { model | access = access }, Cmd.map MatrixMsg cmd, Stay ))

        Opened mode from who ->
            let
                next =
                    { model
                        | mode = mode
                        , who = who
                        , form = PersonForm.fill mode who
                        , warehouses = Transfer.setValues Ids.string (who |> Maybe.map (.warehouses >> List.map .id) |> Maybe.withDefault []) (Transfer.clear model.warehouses)
                        , pending = Nothing
                    }
            in
            if confirms mode then
                ConfirmDialog.open from model.confirm |> (\( confirm, cmd ) -> ( { next | confirm = confirm }, Cmd.map ConfirmMsg cmd, Stay ))

            else
                Modal.open from model.modal |> (\( modal, cmd ) -> ( { next | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        FormMsg inner ->
            Form.update (PersonForm.form model.mode) inner model.form |> (\( form, cmd ) -> ( { model | form = form }, Cmd.map FormMsg cmd, Stay ))

        WarehousesMsg inner ->
            Transfer.update inner model.warehouses |> (\( warehouses, cmd ) -> ( { model | warehouses = warehouses }, Cmd.map WarehousesMsg cmd, Stay ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, Stay ))

        Cancelled ->
            if model.pending == Nothing then
                closed model

            else
                ( model, Cmd.none, Stay )

        Save ->
            save ctx scope model

        Saved result ->
            saved ctx scope result model


confirms : Mode -> Bool
confirms mode =
    mode == Deactivate || mode == Reactivate


save : Context -> (String -> String) -> Model -> ( Model, Cmd Msg, Out )
save ctx scope model =
    let
        attempt =
            Form.submit ctx.locale (PersonForm.form model.mode) model.form
    in
    case ( model.pending, attempt.request ) of
        ( Nothing, Just request ) ->
            ( { model | form = attempt.state, pending = Just request, confirm = busyWhen (confirms model.mode) model.confirm }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Admin.send scope
                    { key = ctx.keySeed ++ "-people-" ++ String.fromInt model.sequence
                    , id = model.who |> Maybe.map .id |> Maybe.withDefault ""
                    , revision = revision model
                    , action = PersonForm.command model.mode
                    , fields = PersonForm.serverFields model.mode (Transfer.values model.warehouses) request.values
                    }
                    Saved
                ]
            , Stay
            )

        ( Nothing, Nothing ) ->
            ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

        _ ->
            ( model, Cmd.none, Stay )


busyWhen : Bool -> ConfirmDialog.State -> ConfirmDialog.State
busyWhen wanted confirm =
    if wanted then
        ConfirmDialog.setBusy confirm

    else
        confirm


{-| The revision the list shows now: after a conflict the list is read again, so "Save" once more
changes the person as they are.
-}
revision : Model -> Int
revision model =
    case model.who of
        Nothing ->
            0

        Just person ->
            ServerList.rows model.list
                |> Remote.withDefault []
                |> List.filter (\row -> row.id == person.id)
                |> List.head
                |> Maybe.withDefault person
                |> .revision


saved : Context -> (String -> String) -> Result Failure Outcome -> Model -> ( Model, Cmd Msg, Out )
saved ctx scope result model =
    case ( model.pending, result ) of
        ( Nothing, _ ) ->
            ( model, Cmd.none, Stay )

        ( Just request, Ok _ ) ->
            let
                ( form, formCmd ) =
                    Form.finish request.ticket (Ok (T.saved ctx.locale)) (PersonForm.form model.mode) model.form

                ( done, closeCmd, _ ) =
                    closed { model | form = form, pending = Nothing, sequence = model.sequence + 1 }

                ( next, cmd, out ) =
                    follow scope done (ServerList.refresh done.list)
            in
            ( next, Cmd.batch [ Cmd.map FormMsg formCmd, closeCmd, cmd ], out )

        ( Just request, Err failure ) ->
            let
                ( form, formCmd ) =
                    Form.finish request.ticket (Err (PersonForm.toSubmission ctx.locale request.values failure)) (PersonForm.form model.mode) model.form

                next =
                    { model
                        | form = form
                        , pending = Nothing
                        , confirm =
                            if confirms model.mode then
                                ConfirmDialog.setFailed (Api.failureProblem failure) model.confirm

                            else
                                model.confirm

                        -- A lost answer keeps the key, so Save again sends the same command.
                        , sequence =
                            if failure.status == 0 then
                                model.sequence

                            else
                                model.sequence + 1
                    }

                ( shown, cmd, out ) =
                    if failure.status == 409 then
                        follow scope next (ServerList.refresh next.list)

                    else
                        ( next, Cmd.none, Stay )
            in
            ended failure ( shown, Cmd.batch [ Cmd.map FormMsg formCmd, cmd ], out )


closed : Model -> ( Model, Cmd Msg, Out )
closed model =
    let
        ( modal, modalCmd ) =
            Modal.close model.modal

        ( confirm, confirmCmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | modal = modal, confirm = confirm }, Cmd.batch [ Cmd.map ModalMsg modalCmd, Cmd.map ConfirmMsg confirmCmd ], Stay )


ended : Failure -> ( Model, Cmd Msg, Out ) -> ( Model, Cmd Msg, Out )
ended failure ( model, cmd, out ) =
    ( model
    , cmd
    , if failure.status == 401 then
        SignedOut failure

      else
        out
    )


settled : (Remote a -> Model) -> Remote a -> Result Failure a -> ( Model, Cmd Msg, Out )
settled put current result =
    case result of
        Ok value ->
            ( put (Remote.Loaded value), Cmd.none, Stay )

        Err failure ->
            ended failure ( put (Remote.settle current (Err (Api.failureProblem failure))), Cmd.none, Stay )


set : String -> String -> ServerList.State String Person -> ServerList.Step String Person
set name value list =
    ServerList.setParams (( name, value ) :: List.filter (\( n, _ ) -> n /= name) (ServerList.params list)) list


follow : (String -> String) -> Model -> ServerList.Step String Person -> ( Model, Cmd Msg, Out )
follow scope model step =
    ( { model
        | list = step.state
        , asked = model.asked || not (List.isEmpty step.requests)
        , role = Select.setValue (present (param "role" (ServerList.params step.state))) model.role
      }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) Admin.peopleDecoder (Answered request)) step.requests
        )
    , if List.isEmpty step.requests then
        Stay

      else
        Replace (ServerList.toQueryString step.state)
    )


present : String -> Maybe String
present value =
    if value == "" then
        Nothing

    else
        Just value


param : String -> List ( String, String ) -> String
param name params =
    params |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""


requestPath : ServerList.Request -> String
requestPath request =
    Api.listUrl "memberships" request.query
        ++ (case Narrowed.parameters request.params of
                [] ->
                    ""

                own ->
                    "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)
           )


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.kind locale "memberships")
            , PageHeader.subtitle (T.peopleIntro locale)
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "person-add", Button.icon Icon.plus, Button.onClick (Opened Invite "person-add" Nothing), Button.settings ctx.settings ] (T.add locale) ]
            ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (Copy.kind locale "memberships")
            , Tabs.settings ctx.settings
            , Tabs.tabs
                [ Tabs.tab PeopleTab (T.people locale) |> Tabs.withPanel (\_ -> peopleView ctx model)
                , Tabs.tab MatrixTab (T.matrix locale) |> Tabs.withPanel (\_ -> matrixView ctx model)
                ]
            ]
            model.tabs
        ]


peopleView : Context -> Model -> Html Msg
peopleView ctx model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        params =
            ServerList.params model.list

        roles =
            Remote.map (.roles >> List.map (\role -> Select.option role (T.roleName locale role))) model.options
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 4, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.id "people-status"
                , SegmentedControl.label (T.state locale)
                , SegmentedControl.options [ SegmentedControl.option "" (T.everyone locale), SegmentedControl.option "active" (T.active locale), SegmentedControl.option "revoked" (T.inactive locale) ]
                , SegmentedControl.selected (param "status" params)
                , SegmentedControl.onChange SetStatus
                , SegmentedControl.settings settings
                ]
            , Select.view RoleMsg
                [ Select.label (T.role locale), Select.placeholder (T.allRoles locale), Select.remote roles, Select.clearable, Select.settings settings ]
                model.role
            ]
        , Narrowed.note ctx "memberships" (Route.listHref ctx.user.actor.org "memberships" "") (List.filter (\( name, _ ) -> name == "quick") params)
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (T.people locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "title") (T.name locale) .name [ Table.width 110 ]
                , Table.text (Table.columnId "email") (T.email locale) .email [ Table.unsortable, Table.width 210 ]
                , Table.text (Table.columnId "role") (T.role locale) (roleText locale) [ Table.unsortable, Table.minWidth 230 ]
                , Table.text (Table.columnId "limit") (T.limit locale) (limitText locale) [ Table.unsortable, Table.alignRight, Table.width 130 ]
                , Table.text (Table.columnId "lastSeen") (T.lastSeen locale) (seenText ctx) [ Table.unsortable, Table.width 145 ]
                , Table.status (Table.columnId "status") (T.state locale) (stateOf locale) [ Table.width 115 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .name
            , Table.rowActions (actions ctx)
            , Table.searchable
            , Table.searchPlaceholder (T.searchPeople locale)
            , Table.sortableColumns (List.map Table.columnId [ "title", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noPeople locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "people-clear", Button.onClick ClearFilters, Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


{-| The role and what narrows it: who an external contact works for, or a worker's warehouses.
-}
roleText : Locale -> Person -> String
roleText locale person =
    let
        narrowed =
            if person.role /= "warehouse" then
                person.scopeTitle

            else if List.isEmpty person.warehouses then
                T.allWarehouses locale

            else
                String.join ", " (List.map .name person.warehouses)
    in
    T.roleName locale person.role
        ++ (if narrowed == "" then
                ""

            else
                " (" ++ narrowed ++ ")"
           )


limitText : Locale -> Person -> String
limitText locale person =
    case ( person.approves, person.limit ) of
        ( False, _ ) ->
            "-"

        ( True, Nothing ) ->
            T.noLimit locale

        ( True, Just 0 ) ->
            T.noApprovals locale

        ( True, Just minor ) ->
            Money.fromMinor Money.nok minor |> Maybe.map (Money.toString locale) |> Maybe.withDefault "-"


seenText : Context -> Person -> String
seenText ctx person =
    Date.posixFromIso person.lastSeen |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault (T.never ctx.locale)


stateOf : Locale -> Person -> ( Theme.Tone, String )
stateOf locale person =
    if person.status == "active" then
        ( Theme.Success, T.active locale )

    else
        ( Theme.Neutral, T.inactive locale )


actions : Context -> Person -> List (Menu.Item Msg)
actions ctx person =
    let
        locale =
            ctx.locale

        open mode label =
            Menu.item label (Opened mode (Table.rowActionsId Ids.string person.id (ServerList.table init.list)) (Just person))

        when condition item =
            if condition then
                [ item ]

            else
                []

        history =
            Menu.link (T.history locale) (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "memberships" person.id)))
    in
    if person.actor == ctx.user.actor.id then
        [ Menu.item (T.changeRole locale) Cancelled |> Menu.withHint (T.ownRow locale) |> Menu.disabledItem, history ]

    else if person.status == "active" then
        open ChangeRole (T.changeRole locale)
            :: when person.approves (open SetLimit (T.changeLimit locale))
            ++ when (person.role == "warehouse") (open SetWarehouses (T.changeWarehouses locale))
            ++ [ history, Menu.separator, open Deactivate (T.deactivate locale) |> Menu.danger ]

    else
        [ open Reactivate (T.reactivate locale), history ]


matrixView : Context -> Model -> Html Msg
matrixView ctx model =
    let
        locale =
            ctx.locale

        toMatrix data =
            PermissionMatrix.matrix
                { roles = List.map (\role -> PermissionMatrix.role role (T.roleName locale role) |> PermissionMatrix.locked (T.matrixLocked locale)) data.roles
                , roleKey = identity
                , permissions =
                    List.map
                        (\p ->
                            PermissionMatrix.permission p p.label
                                |> PermissionMatrix.inGroup
                                    (if p.kind == "" then
                                        T.areas locale

                                     else
                                        Copy.kind locale p.kind
                                    )
                        )
                        data.permissions
                , permissionKey = .name
                , cell = \role p -> PermissionMatrix.direct (PermissionMatrix.fromBool (List.member role p.roles))
                }
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.paragraph (T.matrixIntro locale)
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.ariaLabel (T.matrix locale), PermissionMatrix.maxHeight 640, PermissionMatrix.onRetry RetryMatrix, PermissionMatrix.settings ctx.settings ]
            model.access
            (Remote.map toMatrix model.matrix)
        ]


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        locale =
            ctx.locale

        name =
            model.who |> Maybe.map .name |> Maybe.withDefault ""

        ( title, note ) =
            case model.mode of
                Invite ->
                    ( T.add locale, "" )

                ChangeRole ->
                    ( T.changeRole locale ++ ": " ++ name, T.roleNote locale )

                SetLimit ->
                    ( T.changeLimit locale ++ ": " ++ name, "" )

                SetWarehouses ->
                    ( T.changeWarehouses locale ++ ": " ++ name, T.warehousesNote locale )

                Deactivate ->
                    ( T.deactivatePerson locale name, T.deactivateNote locale )

                Reactivate ->
                    ( T.reactivatePerson locale name, T.reactivateNote locale )

        body extra =
            PersonForm.view ctx FormMsg model.options model.mode extra model.form

        intro =
            if note == "" then
                []

            else
                [ Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] note ]

        button attributes label =
            Button.view (Button.settings ctx.settings :: attributes) label
    in
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy (model.pending /= Nothing)
        , Modal.size
            (if model.mode == SetWarehouses then
                Theme.Large

             else
                Theme.Medium
            )
        , Modal.footer
            [ PersonForm.status ctx Save model.form
            , button [ Button.secondary, Button.onClick Cancelled ] (T.cancel locale)
            , button [ Button.primary, Button.id "person-save", Button.loading (model.pending /= Nothing), Button.onClick Save ]
                (if model.mode == Invite then
                    T.add locale

                 else
                    T.save locale
                )
            ]
        ]
        model.modal
        title
        [ FormLayout.view [ FormLayout.onSubmit Save, FormLayout.settings ctx.settings ]
            (intro
                ++ body
                    (if model.mode == SetWarehouses then
                        Transfer.view WarehousesMsg
                            [ Transfer.label (T.warehouses locale), Transfer.visibleRows 6, Transfer.remote Ids.string (Remote.map (.warehouses >> List.map (\w -> Select.option w.id w.name)) model.options), Transfer.settings ctx.settings ]
                            model.warehouses

                     else
                        Html.text ""
                    )
            )
        ]
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.settings ctx.settings
        , ConfirmDialog.tone
            (if model.mode == Deactivate then
                Theme.Danger

             else
                Theme.Info
            )
        , ConfirmDialog.message note
        , ConfirmDialog.body (body (Html.text ""))
        , ConfirmDialog.confirmLabel
            (if model.mode == Deactivate then
                T.deactivate locale

             else
                T.reactivate locale
            )
        , ConfirmDialog.onConfirm Save
        , ConfirmDialog.onCancel Cancelled
        ]
        model.confirm
        title
    ]
