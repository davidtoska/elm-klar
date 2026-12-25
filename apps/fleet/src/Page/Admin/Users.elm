module Page.Admin.Users exposing (Model, Msg, dirty, enter, failure, init, overlays, update, view)

{-| The accounts (plan screen 29): the whole list in one client-side table, a modal for a new
account and for an edit, a new password, and deactivate with its consequence. The rules (the last
administrator, one account per driver) are the server's; their messages land on the field or in
the dialog that asked.
-}

import Api exposing (Failure)
import Api.Admin as Admin exposing (Account)
import Api.Drivers as Drivers
import Context exposing (Context)
import Copy
import Copy.Admin as Words
import Copy.Failure as Failure
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Admin.Users.Declaration as Declaration exposing (fields, form, passwordFields, passwordForm)
import Ui
import Ui.Discard as Discard


type alias Model =
    { users : Remote (List Account)
    , depots : Remote (List Api.Depot)
    , drivers : Remote (List Drivers.Row)
    , table : Table.State Int
    , modal : Modal.State
    , editing : Maybe Account
    , form : Form.State ()
    , passwordModal : Modal.State
    , passwordForm : Form.State ()
    , dialog : ConfirmDialog.State
    , discard : ConfirmDialog.State
    , chosen : Maybe Account
    , flash : Maybe ( Theme.Tone, String )
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = GotUsers (Result Failure (List Account))
    | GotDepots (Result Failure (List Api.Depot))
    | GotDrivers (Result Failure (List Drivers.Row))
    | Reload
    | TableMsg Table.Msg
    | New
    | Edit Account
    | ModalMsg Modal.Msg
    | CloseModal
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Failure Account)
    | AskPassword Account
    | PasswordModalMsg Modal.Msg
    | ClosePassword
    | PasswordFormMsg Form.Msg
    | SavePassword
    | PasswordSaved Submission.Ticket (Result Failure Account)
    | AskDeactivate Account
    | DialogMsg ConfirmDialog.Msg
    | Deactivate
    | Deactivated (Result Failure Account)
    | Reactivate Account
    | Reactivated (Result Failure Account)


init : String -> Model
init seed =
    { users = Remote.NotAsked
    , depots = Remote.NotAsked
    , drivers = Remote.NotAsked
    , table = Table.init "users-table"
    , modal = Modal.init "user-modal"
    , editing = Nothing
    , form = Form.init form
    , passwordModal = Modal.init "password-modal"
    , passwordForm = Form.init passwordForm
    , dialog = ConfirmDialog.init "user-deactivate"
    , discard = Discard.init "user-discard"
    , chosen = Nothing
    , flash = Nothing
    , attempt = Nothing
    , seed = seed
    , counter = 0
    }


enter : String -> Model -> ( Model, Cmd Msg )
enter seed model =
    let
        fresh =
            init seed
    in
    load { fresh | users = Remote.refresh model.users, depots = model.depots, drivers = model.drivers }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | users = Remote.refresh model.users, depots = Remote.refresh model.depots, drivers = Remote.refresh model.drivers }
    , Cmd.batch
        [ Api.get "/api/users" Admin.accountsDecoder GotUsers
        , Api.get "/api/depots" Api.depotsDecoder GotDepots
        , Api.get "/api/drivers?status=active&sort=name&pageSize=200" (Api.itemsDecoder Drivers.rowDecoder) GotDrivers
        ]
    )


failure : Msg -> Maybe Failure
failure msg =
    let
        of_ result =
            case result of
                Err f ->
                    Just f

                Ok _ ->
                    Nothing
    in
    case msg of
        GotUsers result ->
            of_ result

        GotDepots result ->
            of_ result

        GotDrivers result ->
            of_ result

        Saved _ result ->
            of_ result

        PasswordSaved _ result ->
            of_ result

        Deactivated result ->
            of_ result

        Reactivated result ->
            of_ result

        _ ->
            Nothing



-- UPDATE


settle : Remote a -> Result Failure a -> Remote a
settle old result =
    Remote.settle old (Result.mapError Api.failureProblem result)


{-| A write answered with the account as it is now: the row takes it, no second request.
-}
put : Account -> Model -> Model
put account model =
    let
        place rows =
            if List.any (\u -> u.id == account.id) rows then
                List.map
                    (\u ->
                        if u.id == account.id then
                            account

                        else
                            u
                    )
                    rows

            else
                account :: rows
    in
    { model | users = Remote.map place model.users }


write : String -> String -> String -> E.Value -> (Result Failure Account -> Msg) -> Model -> ( Model, Cmd Msg )
write purpose method path body toMsg model =
    let
        ( key, remembered ) =
            Ui.attemptKey (model.seed ++ "-" ++ purpose ++ "-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
    in
    ( { model | attempt = remembered, counter = model.counter + 1 }
    , Api.send method path (Just key) (Just body) Admin.accountDecoder toMsg
    )


userPath : Account -> String -> String
userPath account rest =
    "/api/users/" ++ String.fromInt account.id ++ rest


versionOf : Account -> E.Value
versionOf account =
    E.object [ ( "version", E.int account.version ) ]


busy : Form.State () -> Bool
busy state =
    Submission.status (Form.submission state) == FormLayout.Submitting


failed : Result Failure a -> Maybe Failure
failed result =
    case result of
        Err f ->
            Just f

        Ok _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        opener account =
            Table.rowActionsId Ids.int account.id model.table
    in
    case msg of
        GotUsers result ->
            ( { model | users = settle model.users result }, Cmd.none )

        GotDepots result ->
            ( { model | depots = settle model.depots result }, Cmd.none )

        GotDrivers result ->
            ( { model | drivers = settle model.drivers result }, Cmd.none )

        Reload ->
            load model

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)

        New ->
            openForm "users-new" Nothing (Form.init form |> Form.set fields.isNew True) model

        Edit account ->
            openForm (opener account) (Just account) (Form.init form |> Declaration.fill account) model

        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\modal -> { model | modal = modal }) (Cmd.map ModalMsg)

        CloseModal ->
            requestClose (Modal.closeButtonId model.modal) (busy model.form) model

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> Tuple.mapBoth (\discard -> { model | discard = discard }) (Cmd.map DiscardMsg)

        Discard ->
            closeForms { model | discard = Tuple.first (ConfirmDialog.close model.discard) }

        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        Save ->
            if busy model.form then
                ( model, Cmd.none )

            else
                save ctx model

        Saved ticket result ->
            let
                say account =
                    if model.editing == Nothing then
                        Words.created ctx.locale account.name

                    else
                        Words.saved ctx.locale account.name

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map say |> Result.mapError Api.submissionError) form model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (failed result) model.attempt }
            in
            case result of
                Ok account ->
                    let
                        ( modal, closing ) =
                            Modal.close model.modal
                    in
                    ( put account { answered | modal = modal, attempt = Nothing, flash = Just ( Theme.Success, say account ) }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closing ]
                    )

                Err f ->
                    -- somebody else saved first: the list behind the form is refreshed
                    if f.code == "conflict" then
                        load answered |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map FormMsg cmd, more ])

                    else
                        ( answered, Cmd.map FormMsg cmd )

        AskPassword account ->
            Modal.open (opener account) (Modal.setInitialFocus [ Form.domId passwordFields.password ] model.passwordModal)
                |> Tuple.mapBoth
                    (\modal -> { model | passwordModal = modal, chosen = Just account, passwordForm = Form.init passwordForm, attempt = Nothing, flash = Nothing })
                    (Cmd.map PasswordModalMsg)

        PasswordModalMsg inner ->
            Modal.update inner model.passwordModal |> Tuple.mapBoth (\modal -> { model | passwordModal = modal }) (Cmd.map PasswordModalMsg)

        ClosePassword ->
            requestClose (Modal.closeButtonId model.passwordModal) (busy model.passwordForm) model

        PasswordFormMsg inner ->
            Form.update passwordForm inner model.passwordForm |> Tuple.mapBoth (\state -> { model | passwordForm = state }) (Cmd.map PasswordFormMsg)

        SavePassword ->
            case ( busy model.passwordForm, model.chosen ) of
                ( False, Just account ) ->
                    let
                        step =
                            Form.submit ctx.locale passwordForm model.passwordForm

                        next =
                            { model | passwordForm = step.state }
                    in
                    case step.request of
                        Just request ->
                            write "password" "POST" (userPath account "/password") (E.object [ ( "version", E.int account.version ), ( "password", E.string request.values.password ) ]) (PasswordSaved request.ticket) next
                                |> Tuple.mapSecond (\cmd -> Cmd.batch [ Cmd.map PasswordFormMsg step.cmd, cmd ])

                        Nothing ->
                            ( next, Cmd.map PasswordFormMsg step.cmd )

                _ ->
                    ( model, Cmd.none )

        PasswordSaved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\account -> Words.passwordSet ctx.locale account.name) |> Result.mapError Api.submissionError) passwordForm model.passwordForm

                answered =
                    { model | passwordForm = state, attempt = Ui.attemptAnswered (failed result) model.attempt }
            in
            case result of
                Ok account ->
                    let
                        ( modal, closing ) =
                            Modal.close model.passwordModal
                    in
                    ( put account { answered | passwordModal = modal, attempt = Nothing, flash = Just ( Theme.Success, Words.passwordSet ctx.locale account.name ) }
                    , Cmd.batch [ Cmd.map PasswordFormMsg cmd, Cmd.map PasswordModalMsg closing ]
                    )

                Err _ ->
                    ( answered, Cmd.map PasswordFormMsg cmd )

        AskDeactivate account ->
            ConfirmDialog.open (opener account) model.dialog
                |> Tuple.mapBoth (\dialog -> { model | dialog = dialog, chosen = Just account, attempt = Nothing, flash = Nothing }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg)

        Deactivate ->
            case model.chosen of
                Just account ->
                    write "deactivate" "POST" (userPath account "/deactivate") (versionOf account) Deactivated { model | dialog = ConfirmDialog.setBusy model.dialog }

                Nothing ->
                    ( model, Cmd.none )

        Deactivated (Ok account) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( put account { model | dialog = dialog, attempt = Nothing, flash = Just ( Theme.Success, account.name ++ ": " ++ Words.word ctx.locale "inactive" ) }, Cmd.map DialogMsg cmd )

        Deactivated (Err f) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )

        Reactivate account ->
            write "reactivate" "POST" (userPath account "/reactivate") (versionOf account) Reactivated { model | attempt = Nothing, flash = Nothing }

        Reactivated (Ok account) ->
            ( put account { model | attempt = Nothing, flash = Just ( Theme.Success, account.name ++ ": " ++ Words.word ctx.locale "active" ) }, Cmd.none )

        Reactivated (Err f) ->
            ( { model | attempt = Ui.attemptAnswered (Just f) model.attempt, flash = Just ( Theme.Danger, Failure.text ctx.locale f ) }, Cmd.none )


{-| The account form or the new password is open with something typed.
-}
dirty : Model -> Bool
dirty model =
    (Modal.isOpen model.modal && Form.isDirty model.form) || (Modal.isOpen model.passwordModal && Form.isDirty model.passwordForm)


requestClose : String -> Bool -> Model -> ( Model, Cmd Msg )
requestClose closeButton saving model =
    if saving then
        ( model, Cmd.none )

    else if dirty model then
        Discard.ask DiscardMsg closeButton model.discard |> Tuple.mapFirst (\discard -> { model | discard = discard })

    else
        closeForms model


{-| Closes the one of the two that is open.
-}
closeForms : Model -> ( Model, Cmd Msg )
closeForms model =
    if Modal.isOpen model.passwordModal then
        Modal.close model.passwordModal |> Tuple.mapBoth (\modal -> { model | passwordModal = modal }) (Cmd.map PasswordModalMsg)

    else
        Modal.close model.modal |> Tuple.mapBoth (\modal -> { model | modal = modal }) (Cmd.map ModalMsg)


openForm : String -> Maybe Account -> Form.State () -> Model -> ( Model, Cmd Msg )
openForm opener account state model =
    Modal.open opener (Modal.setInitialFocus [ Form.domId fields.name ] model.modal)
        |> Tuple.mapBoth
            (\modal -> { model | modal = modal, editing = account, form = Form.markClean state, attempt = Nothing, flash = Nothing })
            (Cmd.map ModalMsg)


save : Context -> Model -> ( Model, Cmd Msg )
save ctx model =
    let
        step =
            Form.submit ctx.locale form model.form

        next =
            { model | form = step.state }
    in
    case step.request of
        Nothing ->
            ( next, Cmd.map FormMsg step.cmd )

        Just request ->
            let
                body =
                    Declaration.encode (Maybe.map .version model.editing) request.values
            in
            (case model.editing of
                Just account ->
                    write "user" "PUT" (userPath account "") body (Saved request.ticket) next

                Nothing ->
                    write "user" "POST" "/api/users" body (Saved request.ticket) next
            )
                |> Tuple.mapSecond (\cmd -> Cmd.batch [ Cmd.map FormMsg step.cmd, cmd ])



-- VIEW


view : Context -> Int -> Model -> Html Msg
view ctx me model =
    let
        word =
            Words.word ctx.locale

        settings =
            ctx.settings

        depotNames account =
            if account.role /= "dispatcher" then
                ""

            else if List.isEmpty account.depotIds then
                word "allDepots"

            else
                Remote.toMaybe model.depots
                    |> Maybe.withDefault []
                    |> List.filter (\d -> List.member d.id account.depotIds)
                    |> List.map .city
                    |> String.join ", "
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (word "usersTitle")
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "users-new", Button.icon Icon.plus, Button.onClick New, Button.settings settings ] (word "newUser") ]
            ]
        , case model.flash of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.id "users-flash", Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.remote model.users
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.columns
                [ Table.text (Table.columnId "name")
                    (word "name")
                    (\u ->
                        if u.id == me then
                            u.name ++ " (" ++ word "you" ++ ")"

                        else
                            u.name
                    )
                    [ Table.minWidth 180 ]
                , Table.text (Table.columnId "email") (word "email") .email [ Table.minWidth 200 ]
                , Table.text (Table.columnId "role") (word "role") (.role >> Copy.role ctx.locale) [ Table.width 130, Table.filterSelect ]
                , Table.status (Table.columnId "status")
                    (word "status")
                    (\u ->
                        if u.active then
                            ( Theme.Success, word "active" )

                        else
                            ( Theme.Neutral, word "inactive" )
                    )
                    [ Table.filterSelect ]
                , Table.text (Table.columnId "depots") (word "depots") depotNames []
                , Table.text (Table.columnId "driver") (word "driver") .driverName []
                ]
            , Table.rowActions
                (\u ->
                    Menu.item (word "edit") (Edit u)
                        :: (if u.id == me then
                                []

                            else
                                [ Menu.item (word "setPassword") (AskPassword u)
                                , if u.active then
                                    Menu.item (word "deactivate") (AskDeactivate u)

                                  else
                                    Menu.item (word "reactivate") (Reactivate u)
                                ]
                           )
                )
            , Table.searchable
            , Table.searchPlaceholder (word "searchUsers")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "usersTitle")
            , Table.emptyState [ EmptyState.title (word "noUsers") ]
            , Table.noMatchState [ EmptyState.title (word "noUsers"), EmptyState.description (word "tryAnother") ]
            , Table.settings settings
            ]
            model.table
        ]


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        settings =
            ctx.settings

        chosenName =
            Maybe.map .name model.chosen |> Maybe.withDefault ""

        footer id working cancel confirm label =
            Modal.footer
                [ Button.view [ Button.secondary, Button.id (id ++ "-cancel"), Button.disabled working, Button.onClick cancel, Button.settings settings ] (word "cancel")
                , Button.view [ Button.primary, Button.id (id ++ "-save"), Button.onClick confirm, Button.loading working, Button.settings settings ] label
                ]
    in
    [ Modal.view ModalMsg
        [ Modal.medium
        , Modal.busy (busy model.form)
        , Modal.onRequestClose CloseModal
        , Modal.footerStart [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form) ]
        , footer "user"
            (busy model.form)
            CloseModal
            Save
            (if model.editing == Nothing then
                word "create"

             else
                word "save"
            )
        , Modal.settings settings
        ]
        model.modal
        (word
            (if model.editing == Nothing then
                "newUser"

             else
                "editUser"
            )
        )
        [ formView ctx model ]
    , Modal.view PasswordModalMsg
        [ Modal.small
        , Modal.busy (busy model.passwordForm)
        , Modal.onRequestClose ClosePassword
        , Modal.footerStart [ Submission.view [ FormLayout.onRetry SavePassword, FormLayout.settings settings ] (Form.submission model.passwordForm) ]
        , footer "password" (busy model.passwordForm) ClosePassword SavePassword (word "setPassword")
        , Modal.settings settings
        ]
        model.passwordModal
        (Words.passwordTitle ctx.locale chosenName)
        [ passwordView ctx model ]
    , ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (word "deactivateBody")
        , ConfirmDialog.confirmLabel (word "deactivate")
        , ConfirmDialog.onConfirm Deactivate
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (Words.deactivateTitle ctx.locale chosenName)
    , Discard.view ctx DiscardMsg Discard model.discard
    ]


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        s =
            ctx.settings

        word =
            Words.word ctx.locale

        bound =
            Form.bind ctx.locale FormMsg form model.form

        roles =
            Remote.Loaded (List.map (\role -> Select.option role (Copy.role ctx.locale role)) [ "admin", "manager", "dispatcher", "mechanic", "driver", "viewer" ])
    in
    FormLayout.view [ FormLayout.id "user-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving (busy model.form) ]
        [ Form.summary bound
        , FormLayout.grid 1
            [ Form.textInput bound fields.name [ TextInput.settings s ]
            , Form.textInput bound fields.email [ TextInput.settings s ]
            , Form.select bound fields.role roles [ Select.settings s ]
            , Form.multiSelect bound fields.depots (Remote.map (List.map (\d -> Select.option d.id d.city)) model.depots) [ MultiSelect.hint (word "depotsHint"), MultiSelect.onRetry Reload, MultiSelect.settings s ]
            , Form.select bound fields.driver (Remote.map (List.map (\d -> Select.option d.id (d.name ++ " · " ++ d.employeeNo))) model.drivers) [ Select.hint (word "driverHint"), Select.searchPlaceholder (word "searchDriver"), Select.onRetry Reload, Select.settings s ]
            , Form.passwordInput bound fields.password [ PasswordInput.hint (word "passwordHint"), PasswordInput.newPassword, PasswordInput.settings s ]
            ]
        ]


passwordView : Context -> Model -> Html Msg
passwordView ctx model =
    let
        bound =
            Form.bind ctx.locale PasswordFormMsg passwordForm model.passwordForm
    in
    FormLayout.view [ FormLayout.id "password-form", FormLayout.settings ctx.settings, FormLayout.onSubmit SavePassword, FormLayout.saving (busy model.passwordForm) ]
        [ Text.paragraph (Words.word ctx.locale "passwordBody")
        , Form.passwordInput bound passwordFields.password [ PasswordInput.hint (Words.word ctx.locale "passwordHint"), PasswordInput.newPassword, PasswordInput.settings ctx.settings ]
        ]
