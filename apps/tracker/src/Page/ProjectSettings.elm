module Page.ProjectSettings exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The settings of one project (`/projects/WEB/settings`, `/members`, `/labels`): the general
form with archive, the members with their rules, and the labels. Leads reach their own
projects only; anyone else gets the No access page.
-}

import Api exposing (Failure, Label, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.Project as CopyProject
import Copy.ProjectPages as T
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Color as Color
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Tag as Tag
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ProjectSettings.General as General exposing (encode, fields, fill, form)
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Route exposing (ProjectTab(..), ProjectsTarget(..))


type alias Model =
    { key : String
    , tab : ProjectTab
    , detail : Remote ProjectDetail
    , form : Form.State ()
    , keys : Api.KeyBook
    , archiveDialog : ConfirmDialog.State
    , unassignDialog : ConfirmDialog.State
    , pendingMembers : List Int
    , addMember : Select.State Int
    , users : Remote (List Api.User)
    , newLabel : String
    , newColor : Select.State String
    , renaming : Maybe ( Int, String )
    , deleteDialog : ConfirmDialog.State
    , deleting : Maybe Label
    , problem : Maybe String
    , draft : Maybe E.Value
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotUsers (Result Failure (List Api.User))
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure ProjectDetail)
    | AskArchive
    | ArchiveDialogMsg ConfirmDialog.Msg
    | ConfirmArchive
    | Archived (Result Failure ProjectDetail)
    | Unarchive
    | AddMemberMsg (Select.Msg Int)
    | AddMember
    | RemoveMember Int
    | MembersReplied (Result Failure ProjectDetail)
    | UnassignDialogMsg ConfirmDialog.Msg
    | ConfirmUnassign
    | NewLabelInput String
    | ColorMsg (Select.Msg String)
    | AddLabel
    | RenameStart Label
    | RenameInput String
    | RenameCancel
    | RenameSave
    | AskDelete Label
    | DeleteDialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | LabelChanged (Result Failure ())
    | Reload


init : Context -> String -> ProjectTab -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx key tab draft =
    load
        { key = key
        , tab = tab
        , detail = Remote.NotAsked
        , form = Form.init form
        , keys = Api.newKeyBook ctx.keySeed
        , archiveDialog = ConfirmDialog.init "project-archive-dialog"
        , unassignDialog = ConfirmDialog.init "project-unassign-dialog"
        , pendingMembers = []
        , addMember = Select.init "member-add"
        , users = Remote.NotAsked
        , newLabel = ""
        , newColor = Select.init "label-color" |> Select.setValue (Just "#2f6fdd")
        , renaming = Nothing
        , deleteDialog = ConfirmDialog.init "label-delete-dialog"
        , deleting = Nothing
        , problem = Nothing
        , draft = draft
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail, users = Remote.refresh model.users }
    , Cmd.batch
        [ Api.get ("projects/" ++ model.key) Api.projectDetailDecoder GotDetail
        , Api.get "users" Api.usersDecoder GotUsers
        ]
    )


allowed : Context -> ProjectDetail -> Bool
allowed ctx d =
    ctx.can "project.manage" && (ctx.can "project.create" || List.member d.project.id ctx.leadOf)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotDetail (Ok detail) ->
            ( { model
                | detail = Remote.settle model.detail (Ok detail)
                , form =
                    case model.draft of
                        Just saved ->
                            General.applyDraft saved (fill detail model.form)

                        Nothing ->
                            if Form.isDirty model.form then
                                model.form

                            else
                                fill detail model.form
                , draft = Nothing
              }
            , Cmd.none
            , Nothing
            )

        GotDetail (Err failure) ->
            ( { model | detail = Remote.settle model.detail (Err (Api.failureProblem failure)) }, Cmd.none, expired failure )

        GotUsers result ->
            ( { model | users = Remote.settle model.users (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit l form model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

                Just request ->
                    let
                        body =
                            encode request.values

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = "PUT", path = "projects/" ++ model.key, body = Just body, key = Just key } Api.projectDetailDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

        Replied ticket (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            ( { model | form = fill detail state, detail = Remote.settle model.detail (Ok detail), keys = Api.keyDone model.keys }
            , Cmd.map FormMsg cmd
            , Just (Event.Told (T.saved l))
            )

        Replied ticket (Err failure) ->
            let
                error =
                    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

                    else
                        Submission.Failed (Api.failureProblem failure)

                ( state, cmd ) =
                    Form.finish ticket (Err error) form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, expiredWith (General.draftOf model.form) failure )

        AskArchive ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "project-archive" model.archiveDialog
            in
            ( { model | archiveDialog = dialog }, Cmd.map ArchiveDialogMsg cmd, Nothing )

        ArchiveDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.archiveDialog
            in
            ( { model | archiveDialog = dialog }, Cmd.map ArchiveDialogMsg cmd, Nothing )

        ConfirmArchive ->
            setArchived { model | archiveDialog = ConfirmDialog.setBusy model.archiveDialog } True

        Unarchive ->
            setArchived model False

        Archived (Ok detail) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.archiveDialog
            in
            ( { model | archiveDialog = dialog, detail = Remote.settle model.detail (Ok detail) }
            , Cmd.map ArchiveDialogMsg cmd
            , Just
                (Event.Told
                    (if detail.project.archived then
                        T.archivedDone l

                     else
                        T.unarchivedDone l
                    )
                )
            )

        Archived (Err failure) ->
            ( { model | archiveDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.archiveDialog }
            , Cmd.none
            , expired failure
            )

        AddMemberMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.addMember
            in
            ( { model | addMember = select }, Cmd.map AddMemberMsg cmd, Nothing )

        AddMember ->
            case ( Select.value model.addMember, Remote.toMaybe model.detail ) of
                ( Just id, Just d ) ->
                    putMembers { model | addMember = Select.clear model.addMember, problem = Nothing } False (List.map .id d.members ++ [ id ])

                _ ->
                    ( model, Cmd.none, Nothing )

        RemoveMember id ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        rest =
                            List.filter (\m -> m /= id) (List.map .id d.members)
                    in
                    putMembers { model | pendingMembers = rest, problem = Nothing } False rest

                Nothing ->
                    ( model, Cmd.none, Nothing )

        MembersReplied (Ok detail) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.unassignDialog
            in
            ( { model | detail = Remote.settle model.detail (Ok detail), unassignDialog = dialog, pendingMembers = [] }
            , Cmd.map UnassignDialogMsg cmd
            , Just (Event.Told (T.membersSaved l))
            )

        MembersReplied (Err failure) ->
            if failure.code == "memberHasIssues" then
                let
                    ( dialog, cmd ) =
                        -- klar-lint: verified the opener is the Remove button of the member, whose id is built from the person
                        ConfirmDialog.open "project-unassign" model.unassignDialog
                in
                ( { model | unassignDialog = dialog }, Cmd.map UnassignDialogMsg cmd, Nothing )

            else
                ( { model | problem = Just failure.message, unassignDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.unassignDialog }
                , Cmd.none
                , expired failure
                )

        UnassignDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.unassignDialog
            in
            ( { model | unassignDialog = dialog }, Cmd.map UnassignDialogMsg cmd, Nothing )

        ConfirmUnassign ->
            putMembers { model | unassignDialog = ConfirmDialog.setBusy model.unassignDialog } True model.pendingMembers

        NewLabelInput text ->
            ( { model | newLabel = text }, Cmd.none, Nothing )

        ColorMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.newColor
            in
            ( { model | newColor = select }, Cmd.map ColorMsg cmd, Nothing )

        AddLabel ->
            let
                body =
                    E.object [ ( "name", E.string (String.trim model.newLabel) ), ( "color", E.string (Maybe.withDefault "#2f6fdd" (Select.value model.newColor)) ) ]

                ( key, keys ) =
                    Api.keyFor body model.keys
            in
            ( { model | keys = keys, problem = Nothing }
            , Api.send { method = "POST", path = "projects/" ++ model.key ++ "/labels", body = Just body, key = Just key } (D.succeed ()) LabelChanged
            , Nothing
            )

        RenameStart label ->
            ( { model | renaming = Just ( label.id, label.name ) }, Cmd.none, Nothing )

        RenameInput text ->
            ( { model | renaming = Maybe.map (\( id, _ ) -> ( id, text )) model.renaming }, Cmd.none, Nothing )

        RenameCancel ->
            ( { model | renaming = Nothing }, Cmd.none, Nothing )

        RenameSave ->
            case model.renaming of
                Just ( id, name ) ->
                    let
                        body =
                            E.object [ ( "name", E.string (String.trim name) ) ]

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | keys = keys, problem = Nothing }
                    , Api.send { method = "PATCH", path = "labels/" ++ String.fromInt id, body = Just body, key = Just key } (D.succeed ()) LabelChanged
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        AskDelete label ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("label-delete-" ++ String.fromInt label.id) model.deleteDialog
            in
            ( { model | deleteDialog = dialog, deleting = Just label }, Cmd.map DeleteDialogMsg cmd, Nothing )

        DeleteDialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.deleteDialog
            in
            ( { model | deleteDialog = dialog }, Cmd.map DeleteDialogMsg cmd, Nothing )

        ConfirmDelete ->
            case model.deleting of
                Just label ->
                    let
                        path =
                            "labels/" ++ String.fromInt label.id ++ "?force=1"

                        ( key, keys ) =
                            Api.keyFor (E.string path) model.keys
                    in
                    ( { model | deleteDialog = ConfirmDialog.setBusy model.deleteDialog, keys = keys }
                    , Api.send { method = "DELETE", path = path, body = Nothing, key = Just key } (D.succeed ()) LabelChanged
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        LabelChanged (Ok ()) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.deleteDialog

                ( reloaded, loadCmd ) =
                    load { model | deleteDialog = dialog, renaming = Nothing, newLabel = "", keys = Api.keyDone model.keys }
            in
            ( reloaded, Cmd.batch [ Cmd.map DeleteDialogMsg cmd, loadCmd ], Just (Event.Told (T.labelsSaved l)) )

        LabelChanged (Err failure) ->
            ( { model | problem = Just failure.message, deleteDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.deleteDialog }
            , Cmd.none
            , expired failure
            )


setArchived : Model -> Bool -> ( Model, Cmd Msg, Maybe Event )
setArchived model archived =
    put model ("projects/" ++ model.key) (E.object [ ( "archived", E.bool archived ) ]) Archived


putMembers : Model -> Bool -> List Int -> ( Model, Cmd Msg, Maybe Event )
putMembers model unassign ids =
    put model ("projects/" ++ model.key ++ "/members") (E.object [ ( "userIds", E.list E.int ids ), ( "unassign", E.bool unassign ) ]) MembersReplied


{-| A PUT with its Idempotency-Key from the model's key book.
-}
put : Model -> String -> E.Value -> (Result Failure ProjectDetail -> Msg) -> ( Model, Cmd Msg, Maybe Event )
put model path body toMsg =
    let
        ( key, keys ) =
            Api.keyFor body model.keys
    in
    ( { model | keys = keys }
    , Api.send { method = "PUT", path = path, body = Just body, key = Just key } Api.projectDetailDecoder toMsg
    , Nothing
    )


expiredWith : E.Value -> Failure -> Maybe Event
expiredWith draft failure =
    if failure.status == 401 then
        Just (Event.ExpiredWith draft)

    else
        Nothing


expired : Failure -> Maybe Event
expired failure =
    if failure.status == 401 then
        Just Event.Expired

    else
        Nothing



-- VIEW


overlays : Context -> Model -> List (Overlay Msg)
overlays { settings } model =
    let
        l =
            Settings.locale settings
    in
    [ ConfirmDialog.view ArchiveDialogMsg
        [ ConfirmDialog.message (T.archiveMessage l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.typeToConfirm model.key
        , ConfirmDialog.confirmLabel (T.archive l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmArchive
        , ConfirmDialog.settings settings
        ]
        model.archiveDialog
        (T.archive l ++ " " ++ model.key)
    , ConfirmDialog.view UnassignDialogMsg
        [ ConfirmDialog.message (T.unassignMessage l)
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.confirmLabel (T.unassignAndRemove l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmUnassign
        , ConfirmDialog.settings settings
        ]
        model.unassignDialog
        (T.removeMember l)
    , ConfirmDialog.view DeleteDialogMsg
        [ ConfirmDialog.message
            (case model.deleting of
                Just label ->
                    T.deleteLabelMessage l label.issueCount

                Nothing ->
                    ""
            )
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.confirmLabel (T.delete l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.settings settings
        ]
        model.deleteDialog
        (T.deleteLabel l)
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        denied =
            case Remote.toMaybe model.detail of
                Just d ->
                    not (allowed ctx d)

                Nothing ->
                    False
    in
    if denied then
        Layout.stack [ Layout.gap 4 ]
            [ Html.h1 [] [ Html.text (T.noAccess l) ]
            , EmptyState.view [ EmptyState.title (T.noAccess l), EmptyState.description (T.noAccessHint l), EmptyState.settings ctx.settings ]
            ]

    else
        Nav.view ctx.settings (Nav.rights ctx (Remote.toMaybe model.detail)) model.key (Remote.toMaybe model.detail) (ProjectsSettings model.key model.tab) (pageBody ctx model)


pageBody : Context -> Model -> Html Msg
pageBody ctx model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "project-settings", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
            model.detail
            (\d ->
                case model.tab of
                    TabGeneral ->
                        [ generalTab ctx.settings model d ]

                    TabMembers ->
                        [ membersTab ctx.settings model d ]

                    TabLabels ->
                        [ labelsTab ctx.settings model d ]
            )
        )


generalTab : Settings -> Model -> ProjectDetail -> Html Msg
generalTab settings model d =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        leads =
            Remote.Loaded (List.map (\u -> Select.option u.id u.name) d.members)

        visibilities =
            Remote.Loaded [ Select.option "workspace" (T.visibilityWorkspace l), Select.option "private" (T.visibilityPrivate l) ]
    in
    Layout.stack [ Layout.gap 6 ]
        [ FormLayout.view [ FormLayout.id "project-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
            [ Form.summary v
            , FormLayout.section (CopyProject.projectSection l)
                (T.generalHint l)
                [ FormLayout.grid 2
                    [ Form.textInput v fields.name [ TextInput.label (Copy.name l) ]
                    , Form.select v fields.visibility visibilities [ Select.label (T.visibility l), Select.settings settings ]
                    , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.label (Copy.description l), TextArea.rows 4 ])
                    , Form.select v fields.lead leads [ Select.label (CopyProject.lead l), Select.clearable, Select.placeholder (CopyProject.noLead l), Select.settings settings ]
                    ]
                ]
            , FormLayout.unsavedFlag [] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.id "project-save", Button.primary, Button.submit, Button.loading saving, Button.disabled d.project.archived, Button.settings settings ] (Copy.save l)
                ]
            ]
        , archiveSection settings d
        ]


archiveSection : Settings -> ProjectDetail -> Html Msg
archiveSection settings d =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ Html.h2 [] [ Html.text (T.archiveTitle l) ]
        , Alert.view [ Alert.tone Theme.Neutral, Alert.settings settings ] (T.archiveHint l)
        , if d.project.archived then
            Button.view [ Button.id "project-unarchive", Button.onClick Unarchive, Button.settings settings ] (T.unarchive l)

          else
            Button.view [ Button.id "project-archive", Button.danger, Button.onClick AskArchive, Button.settings settings ] (T.archive l)
        ]


membersTab : Settings -> Model -> ProjectDetail -> Html Msg
membersTab settings model d =
    let
        l =
            Settings.locale settings

        memberIds =
            List.map .id d.members

        candidates =
            model.users
                |> Remote.map (List.filter (\u -> not (List.member u.id memberIds)) >> List.map (\u -> Select.option u.id u.name))
    in
    Layout.stack [ Layout.gap 4 ]
        [ problemAlert settings model
        , Layout.row [ Layout.gap 3, Layout.alignEnd ]
            [ Select.view AddMemberMsg [ Select.label (T.addMember l), Select.remote candidates, Select.placeholder (T.choosePerson l), Select.settings settings ] model.addMember
            , Button.view [ Button.id "member-add-button", Button.primary, Button.disabled (Select.value model.addMember == Nothing || d.project.archived), Button.onClick AddMember, Button.settings settings ] (T.add l)
            ]
        , ListItem.list [ ListItem.ariaLabel (T.members l), ListItem.listId "project-members" ]
            (List.map
                (\u ->
                    let
                        isLead =
                            d.leadId == Just u.id
                    in
                    ListItem.view
                        [ ListItem.avatar u.name
                        , ListItem.secondary (u.email ++ " · " ++ u.role)
                        , ListItem.id ("member-" ++ String.fromInt u.id)
                        , ListItem.trailing
                            ((if isLead then
                                [ Badge.status Theme.Info (CopyProject.lead l) ]

                              else
                                []
                             )
                                ++ (if u.active then
                                        []

                                    else
                                        [ Badge.status Theme.Neutral (T.deactivated l) ]
                                   )
                                ++ [ Button.view
                                        [ Button.small
                                        , Button.id ("member-remove-" ++ String.fromInt u.id)
                                        , Button.disabled (isLead || d.project.archived)
                                        , Button.title
                                            (if isLead then
                                                T.leadStays l

                                             else
                                                T.removeMember l
                                            )
                                        , Button.onClick (RemoveMember u.id)
                                        , Button.settings settings
                                        ]
                                        (T.remove l)
                                   ]
                            )
                        ]
                        u.name
                )
                d.members
            )
        ]


labelsTab : Settings -> Model -> ProjectDetail -> Html Msg
labelsTab settings model d =
    let
        l =
            Settings.locale settings

        colorOptions =
            [ ( "#2f6fdd", T.blue l ), ( "#1f9d6b", T.green l ), ( "#c93c3c", T.red l ), ( "#e08a1e", T.orange l ), ( "#6a4fc9", T.purple l ), ( "#6b7280", T.gray l ) ]
                |> List.map
                    (\( hex, name ) ->
                        Select.option hex name
                            |> (case Color.hex hex of
                                    Just c ->
                                        Select.withColor c

                                    Nothing ->
                                        identity
                               )
                    )
    in
    Layout.stack [ Layout.gap 4 ]
        [ problemAlert settings model
        , Layout.row [ Layout.gap 3, Layout.alignEnd ]
            [ TextInput.view [ TextInput.id "label-name", TextInput.settings settings, TextInput.label (Copy.name l), TextInput.value model.newLabel, TextInput.onInput NewLabelInput, TextInput.onEnter AddLabel, TextInput.maxLength 30 ]
            , Select.view ColorMsg [ Select.label (T.color l), Select.options colorOptions, Select.settings settings ] model.newColor
            , Button.view [ Button.id "label-add", Button.primary, Button.disabled (String.trim model.newLabel == "" || d.project.archived), Button.onClick AddLabel, Button.settings settings ] (T.add l)
            ]
        , if List.isEmpty d.labels then
            Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (CopyProject.noLabels l)

          else
            ListItem.list [ ListItem.ariaLabel (Copy.labelsLabel l), ListItem.listId "project-labels" ] (List.map (labelRow settings model d.project.archived) d.labels)
        ]


labelRow : Settings -> Model -> Bool -> Label -> Html Msg
labelRow settings model archived label =
    let
        l =
            Settings.locale settings

        tag =
            Tag.view (Color.hex label.color |> Maybe.map (\c -> [ Tag.color c ]) |> Maybe.withDefault [] |> (::) (Tag.settings settings)) label.name
    in
    case model.renaming of
        Just ( id, text ) ->
            if id == label.id then
                Layout.row [ Layout.gap 3, Layout.alignEnd ]
                    [ TextInput.view [ TextInput.id "label-rename", TextInput.settings settings, TextInput.label (T.renameLabel l), TextInput.value text, TextInput.onInput RenameInput, TextInput.onEnter RenameSave, TextInput.maxLength 30 ]
                    , Button.view [ Button.id "label-rename-save", Button.primary, Button.onClick RenameSave, Button.settings settings ] (Copy.save l)
                    , Button.view [ Button.onClick RenameCancel, Button.settings settings ] (Copy.cancel l)
                    ]

            else
                plainLabelRow settings archived label tag

        Nothing ->
            plainLabelRow settings archived label tag


plainLabelRow : Settings -> Bool -> Label -> Html Msg -> Html Msg
plainLabelRow settings archived label tag =
    let
        l =
            Settings.locale settings
    in
    ListItem.view
        [ ListItem.leading tag
        , ListItem.secondary (T.onIssues l label.issueCount)
        , ListItem.id ("label-" ++ String.fromInt label.id)
        , ListItem.trailing
            [ Button.view [ Button.small, Button.id ("label-rename-" ++ String.fromInt label.id), Button.disabled archived, Button.onClick (RenameStart label), Button.settings settings ] (T.rename l)
            , Button.view [ Button.small, Button.danger, Button.id ("label-delete-" ++ String.fromInt label.id), Button.disabled archived, Button.onClick (AskDelete label), Button.settings settings ] (T.delete l)
            ]
        ]
        label.name


problemAlert : Settings -> Model -> Html Msg
problemAlert settings model =
    case model.problem of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "project-problem", Alert.settings settings ] text

        Nothing ->
            Html.text ""
