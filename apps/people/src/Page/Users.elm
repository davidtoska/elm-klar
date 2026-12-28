module Page.Users exposing (Model, Msg, init, overlays, update, view)

{-| The user accounts (administrator): one account per employee with its role, whether it
is active and the last sign-in. A dialog creates an account for an employee who has none
(the server answers with a one-time password, shown once) and changes the role or the
active flag of an account. A deactivated account is signed out at its next request.
-}

import Api exposing (Page)
import Api.Admin as Admin exposing (Account)
import Api.Employee exposing (EmployeeOption)
import Context exposing (Context)
import Copy.Admin as A
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Ui
import Ui.Conflict as Conflict
import Ui.Discard as Discard
import Url.Builder


type alias Fields =
    { employee : Form.Field (Maybe String)
    , email : Form.Field String
    , role : Form.Field (Maybe String)
    , active : Form.Field Bool
    }


type alias Values =
    { employee : Maybe String
    , email : Maybe String
    , role : String
    , active : Bool
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "account" Fields Values
        |> Spec.with (Spec.choice Ids.string "Employee" |> Spec.label A.employee |> Spec.serverKey "employeeId")
        |> Spec.with (Spec.text "Email" |> Spec.label A.email |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label A.role |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.toggle "Active" |> Spec.label A.active |> Spec.initial True |> Spec.serverKey "active")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type Mode
    = Create
    | Change Account


{-| `formKeys` are the keys of the dialog for a new account and `resetKeys` those of the question before a new
password, both anew at each opening: a password that is asked for once more is another one than the one that
got no answer. `keys` is what they are taken from. `told` stands above the table: the one-time password that was
made, or that one was made and its answer lost.
-}
type alias Model =
    { table : Table.State Int
    , accounts : Remote (Page Account)
    , generation : Int
    , modal : Modal.State
    , discard : Discard.State
    , mode : Mode
    , form : Form.State ()
    , conflict : Maybe (List Conflict.Change)
    , options : Remote (List (Select.Option String))
    , keys : KlarApi.Keys
    , formKeys : KlarApi.Keys
    , resetKeys : KlarApi.Keys
    , told : Maybe ( Theme.Tone, String )
    , reset : ConfirmDialog.State
    , resetting : Maybe Account
    }


type Msg
    = TableMsg Table.Msg
    | GotAccounts Int (Result Remote.Problem (Page Account))
    | Refresh
    | OpenCreate
    | OpenChange Account
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | GotOptions String (Result Remote.Problem (List EmployeeOption))
    | Save
    | Replied Submission.Ticket (KlarApi.Reply (Maybe Admin.Created))
    | DiscardMsg Discard.Msg
    | DismissTold
    | AskReset Account
    | ResetMsg ConfirmDialog.Msg
    | CloseReset
    | Reset
    | GotReset (KlarApi.Reply Admin.Created)
    | NoOp


roles : List String
roles =
    [ "employee", "manager", "hr", "payroll", "auditor", "admin" ]


init : Context -> ( Model, Cmd Msg )
init ctx =
    fetch ctx
        { table = Table.init "users" |> Table.setPageSize 25
        , accounts = Remote.Loading
        , generation = 0
        , modal = Modal.init "account-dialog"
        , discard = Discard.init "account-discard"
        , mode = Create
        , form = Form.init form
        , conflict = Nothing
        , options = Remote.NotAsked
        , keys = Context.keys ctx "users"
        , formKeys = Context.keys ctx "account"
        , resetKeys = Context.keys ctx "users"
        , told = Nothing
        , reset = ConfirmDialog.init "reset-password-dialog"
        , resetting = Nothing
        }


fetch : Context -> Model -> ( Model, Cmd Msg )
fetch ctx model =
    let
        query =
            Table.query model.table

        filterValue name =
            query.filters
                |> List.filter (\( column, _ ) -> Table.columnName column == name)
                |> List.head
                |> Maybe.andThen
                    (\( _, filter ) ->
                        case filter of
                            Table.OneOf (first :: _) ->
                                Just first

                            _ ->
                                Nothing
                    )

        optional name value =
            value |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []

        ( sortKey, direction ) =
            case query.sort of
                ( column, dir ) :: _ ->
                    ( Table.columnName column
                    , if dir == Table.Ascending then
                        "asc"

                      else
                        "desc"
                    )

                [] ->
                    ( "name", "asc" )

        path =
            Url.Builder.absolute [ "api", "users" ]
                ([ Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ (if String.trim query.search == "" then
                            []

                        else
                            [ Url.Builder.string "q" (String.trim query.search) ]
                       )
                    ++ optional "role" (filterValue "role")
                    ++ optional "active" (filterValue "active")
                )

        generation =
            model.generation + 1
    in
    ( { model | accounts = Remote.refresh model.accounts, generation = generation }
    , Api.get (Ui.lang ctx) path Admin.accountPageDecoder (GotAccounts generation)
    )


searchOptions : Context -> String -> Cmd Msg
searchOptions ctx text =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "withoutAccount" "1", Url.Builder.string "q" text ])
        Api.Employee.employeeOptionsDecoder
        (GotOptions text)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetch ctx { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GotAccounts generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | accounts = Remote.settle model.accounts result }, Cmd.none, Ui.expired result )

        Refresh ->
            let
                ( next, cmd ) =
                    fetch ctx model
            in
            ( next, cmd, False )

        DismissTold ->
            ( { model | told = Nothing }, Cmd.none, False )

        AskReset account ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (resetId account) model.reset

                ( keys, resetKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | reset = dialog, keys = keys, resetKeys = resetKeys, resetting = Just account, told = Nothing }, Cmd.map ResetMsg cmd, False )

        ResetMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.reset
            in
            ( { model | reset = dialog }, Cmd.map ResetMsg cmd, False )

        CloseReset ->
            if ConfirmDialog.isBusy model.reset then
                ( model, Cmd.none, False )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.reset
                in
                ( { model | reset = dialog }, Cmd.map ResetMsg cmd, False )

        Reset ->
            case model.resetting of
                Just account ->
                    if ConfirmDialog.isBusy model.reset then
                        ( model, Cmd.none, False )

                    else
                        let
                            -- a second run would make another password than the one that was shown
                            ( resetKeys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = "POST", url = "/api/users/" ++ String.fromInt account.id ++ "/password", body = Just (E.object []) }
                                    Admin.createdDecoder
                                    GotReset
                                    model.resetKeys
                        in
                        ( { model | reset = ConfirmDialog.setBusy model.reset, resetKeys = resetKeys }, cmd, False )

                Nothing ->
                    ( model, Cmd.none, False )

        GotReset reply ->
            let
                ( resetKeys, result ) =
                    KlarApi.settle reply model.resetKeys
            in
            case result of
                Ok made ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.reset
                    in
                    ( { model | reset = dialog, resetKeys = resetKeys, told = Just ( Theme.Success, A.passwordReset made.user.name made.temporaryPassword (Ui.lang ctx) ) }, Cmd.map ResetMsg cmd, False )

                Err failure ->
                    let
                        told =
                            -- the server keeps no answer with a password; the next press makes another one
                            if isDone failure then
                                Remote.withDetail (A.resetLost (Ui.lang ctx)) failure

                            else
                                failure
                    in
                    ( { model | reset = ConfirmDialog.setFailed told model.reset, resetKeys = resetKeys }, Cmd.none, Ui.expired result )

        OpenCreate ->
            let
                ( modal, cmd ) =
                    Modal.open "create-user" model.modal

                -- an account made in a dialog opened again is another one
                ( keys, formKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | modal = modal, keys = keys, formKeys = formKeys, mode = Create, form = Form.init form, conflict = Nothing, options = Remote.Loading, told = Nothing }
            , Cmd.batch [ Cmd.map ModalMsg cmd, searchOptions ctx "" ]
            , False
            )

        OpenChange account ->
            let
                ( modal, cmd ) =
                    Modal.open ("edit-user-" ++ String.fromInt account.id) model.modal
            in
            ( { model | modal = modal, mode = Change account, form = fill account (Form.init form), conflict = Nothing, told = Nothing }, Cmd.map ModalMsg cmd, False )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, False )

        DiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = ModalMsg, toDiscard = DiscardMsg } (Discard.ofForm model.form) inner model.modal model.discard
            in
            ( { model | modal = next.modal, discard = next.discard }, next.cmd, False )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.employee state

                search =
                    if model.mode == Create && text /= Form.query fields.employee model.form then
                        searchOptions ctx text

                    else
                        Cmd.none
            in
            ( { model | form = state }, Cmd.batch [ Cmd.map FormMsg cmd, search ], False )

        GotOptions text result ->
            if text /= Form.query fields.employee model.form then
                ( model, Cmd.none, False )

            else
                ( { model | options = Remote.settle model.options (Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result) }
                , Cmd.none
                , Ui.expired result
                )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, False )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) form model.form
                in
                case attempt.request of
                    Just request ->
                        let
                            ( method, url, decoder ) =
                                case model.mode of
                                    Create ->
                                        ( "POST", "/api/users", D.map Just Admin.createdDecoder )

                                    Change account ->
                                        ( "PUT", "/api/users/" ++ String.fromInt account.id, D.succeed Nothing )

                            ( formKeys, cmd ) =
                                Api.write (Ui.lang ctx) { method = method, url = url, body = Just (body model.mode request.values) } decoder (Replied request.ticket) model.formKeys
                        in
                        ( { model | form = attempt.state, formKeys = formKeys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

        Replied ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                closed told =
                    let
                        ( modal, mcmd ) =
                            Modal.close model.modal

                        ( next, reload ) =
                            fetch ctx { model | form = Form.markClean state, formKeys = formKeys, modal = modal, told = told }
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg mcmd, reload ], False )

                outcome =
                    result |> Result.map (\_ -> words "Lagret." "Saved." (Ui.lang ctx)) |> Result.mapError KlarApi.submissionError

                ( state, cmd ) =
                    Form.finish ticket outcome form model.form
            in
            case result of
                Ok created ->
                    closed (created |> Maybe.map (\c -> ( Theme.Success, A.accountCreated c.user.name c.temporaryPassword (Ui.lang ctx) )))

                Err failure ->
                    case ( model.mode, Remote.extension "current" Admin.accountDecoder failure ) of
                        ( Create, _ ) ->
                            if isDone failure then
                                -- an earlier press made the account, and its answer with the password was lost
                                closed (Just ( Theme.Warning, A.accountLost (Ui.lang ctx) ))

                            else
                                ( { model | form = state, formKeys = formKeys }, Cmd.map FormMsg cmd, Ui.expired result )

                        ( Change old, Just account ) ->
                            -- somebody else saved it first: go on from the account as it is now, with what was chosen on top
                            let
                                found =
                                    Conflict.merge (conflictFields (Ui.lang ctx))
                                        { base = fill old (Form.init form), mine = state, theirs = fill account state }

                                ( next, reload ) =
                                    fetch ctx { model | mode = Change account, form = found.merged, conflict = Just found.changes, formKeys = formKeys }
                            in
                            ( next, Cmd.batch [ reload, Klar.focus "account-conflict" NoOp ], False )

                        _ ->
                            ( { model | form = state, formKeys = formKeys, conflict = Nothing }, Cmd.map FormMsg cmd, Ui.expired result )

        NoOp ->
            ( model, Cmd.none, False )


{-| The form as the account stands on the server: nothing changed.
-}
fill : Account -> Form.State () -> Form.State ()
fill account state =
    state
        |> Form.set fields.role (Just account.role)
        |> Form.set fields.active account.active
        |> Form.markClean


conflictFields : Locale -> List (Conflict.Field (Form.State ()))
conflictFields locale =
    [ Conflict.field (A.role locale) { get = Form.get fields.role, set = Form.set fields.role, text = Maybe.map (Ui.roleLabel locale) >> Maybe.withDefault "" }
    , Conflict.field (A.status locale)
        { get = Form.get fields.active
        , set = Form.set fields.active
        , text =
            \on ->
                if on then
                    A.active locale

                else
                    A.inactive locale
        }
    ]


{-| The change was made by an earlier press whose answer never came, and the server does not keep that answer.
-}
isDone : Remote.Problem -> Bool
isDone failure =
    KlarApi.code failure == "alreadyDone"


resetId : Account -> String
resetId account =
    "reset-password-" ++ String.fromInt account.id


body : Mode -> Values -> E.Value
body mode v =
    case mode of
        Create ->
            E.object
                ([ ( "employeeId", v.employee |> Maybe.andThen String.toInt |> Maybe.withDefault 0 |> E.int ), ( "role", E.string v.role ) ]
                    ++ (v.email |> Maybe.map String.trim |> Maybe.andThen nonEmpty |> Maybe.map (\e -> [ ( "email", E.string e ) ]) |> Maybe.withDefault [])
                )

        Change account ->
            E.object [ ( "version", E.int account.version ), ( "role", E.string v.role ), ( "active", E.bool v.active ) ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if s == "" then
        Nothing

    else
        Just s


roleOptions : Locale -> List (Select.Option String)
roleOptions locale =
    List.map (\r -> Select.option r (Ui.roleLabel locale r)) roles


whenText : Context -> Account -> String
whenText ctx account =
    case account.lastSignIn of
        Just at ->
            Settings.dateTime ctx.settings at

        Nothing ->
            Ui.t ctx A.never


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        options label values =
            List.map (\v -> { value = v, label = label v }) values
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t A.usersTitle)
            , PageHeader.subtitle (Remote.toMaybe model.accounts |> Maybe.map (\p -> Ui.count ctx p.total ( "konto", "kontoer" ) ( "account", "accounts" )) |> Maybe.withDefault "")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (t A.reload)
                , Button.view [ Button.primary, Button.icon Icon.plus, Button.id "create-user", Button.onClick OpenCreate, Button.settings ctx.settings ] (t A.createAccount)
                ]
            ]
        , case model.told of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissTold, Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.remote (Remote.map .items model.accounts)
            , Table.server { total = Remote.toMaybe model.accounts |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "name") (t A.employee) (\a -> a.name ++ " · " ++ a.number) [ Table.minWidth 200 ]
                , Table.text (Table.columnId "email") (t A.email) .email [ Table.minWidth 220 ]
                , Table.text (Table.columnId "role")
                    (t A.role)
                    (.role >> Ui.roleLabel (Ui.lang ctx))
                    [ Table.width 150, Table.filterSelect, Table.filterOptions (options (Ui.roleLabel (Ui.lang ctx)) roles) ]
                , Table.text (Table.columnId "active")
                    (t A.status)
                    (\a ->
                        if a.active then
                            t A.active

                        else
                            t A.inactive
                    )
                    [ Table.width 130
                    , Table.filterSelect
                    , Table.filterOptions [ { value = "1", label = t A.active }, { value = "0", label = t A.inactive } ]
                    , Table.cell
                        (\a ->
                            if a.active then
                                Badge.view [ Badge.tone Theme.Success, Badge.settings ctx.settings ] (t A.active)

                            else
                                Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (t A.inactive)
                        )
                    ]
                , Table.text (Table.columnId "lastSignIn") (t A.lastSignIn) (whenText ctx) [ Table.width 150 ]
                , Table.text (Table.columnId "actions")
                    ""
                    (\_ -> "")
                    [ Table.width 120
                    , Table.unsortable
                    , Table.cell
                        (\a ->
                            Layout.row [ Layout.gap 1 ]
                                (Button.view
                                    [ Button.ghost
                                    , Button.small
                                    , Button.id ("edit-user-" ++ String.fromInt a.id)
                                    , Button.onClick (OpenChange a)
                                    , Button.ariaLabel (t A.edit ++ " " ++ a.name)
                                    , Button.settings ctx.settings
                                    ]
                                    (t A.edit)
                                    :: (if a.self then
                                            -- one's own password is changed in Settings
                                            []

                                        else
                                            [ Button.iconOnly [ Button.ghost, Button.small, Button.id (resetId a), Button.onClick (AskReset a), Button.settings ctx.settings ] Icon.key (t (A.resetPassword a.name)) ]
                                       )
                                )
                        )
                    ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (t A.searchAccounts)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (t A.usersLabel)
            , Table.emptyState [ EmptyState.title (Ui.pick ctx "Ingen kontoer" "No accounts") ]
            ]
            model.table
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.t ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        ( title, creating ) =
            case model.mode of
                Create ->
                    ( t A.createAccount, True )

                Change account ->
                    ( t A.editAccount ++ ": " ++ account.name, False )

        own =
            case model.mode of
                Change account ->
                    account.self

                Create ->
                    False
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.busy saving, Modal.onRequestClose (DiscardMsg Discard.request), Modal.settings ctx.settings ]
        model.modal
        title
        [ FormLayout.view [ FormLayout.id "account", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            ([ Conflict.view ctx "account-conflict" model.conflict, Form.summary v ]
                ++ (if creating then
                        [ Form.select v fields.employee model.options [ Select.serverSearch, Select.searchPlaceholder (t A.searchEmployee), Select.settings ctx.settings ]
                        , Form.textInput v fields.email [ TextInput.hint (t A.emailHint), TextInput.settings ctx.settings ]
                        ]

                    else
                        []
                   )
                ++ [ Form.select v fields.role (Remote.Loaded (roleOptions (Ui.lang ctx))) [ Select.settings ctx.settings ] ]
                ++ (if creating then
                        []

                    else
                        [ Form.switch v fields.active [ Switch.disabled own, Switch.settings ctx.settings ] ]
                   )
                ++ [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
                   , FormLayout.actions
                        [ Layout.spacer
                        , Button.view [ Button.secondary, Button.id "account-cancel", Button.onClick (DiscardMsg Discard.request), Button.settings ctx.settings ] (t A.cancel)
                        , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "account-save", Button.loading saving, Button.settings ctx.settings ] (t A.save)
                        ]
                   ]
            )
        ]
    , Discard.view ctx DiscardMsg model.discard
    , ConfirmDialog.view ResetMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (model.resetting |> Maybe.map (\a -> a.name ++ ", " ++ a.email) |> Maybe.withDefault "")
        , ConfirmDialog.consequences (model.resetting |> Maybe.map (\a -> A.resetConsequences a.name (Ui.lang ctx)) |> Maybe.withDefault [])
        , ConfirmDialog.confirmLabel (t A.resetConfirm)
        , ConfirmDialog.onConfirm Reset
        , ConfirmDialog.onCancel CloseReset
        , ConfirmDialog.settings ctx.settings
        ]
        model.reset
        (t A.resetTitle)
    ]
