module Page.ProjectSettings exposing
    ( Model
    , Msg
    , init
    , overlays
    , typed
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
import Copy.Failure
import Copy.ProjectPages as T
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.ConfirmDialog as ConfirmDialog
import Klar.ConflictResolver as ConflictResolver
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Page.ProjectSettings.General as General exposing (encode, fields, fill, form)
import Page.ProjectSettings.Types as Types exposing (Msg(..))
import Page.ProjectSettings.View as View
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Route exposing (ProjectTab(..), ProjectsTarget(..))
import Ui


type alias Model =
    Types.Model


type alias Msg =
    Types.Msg


init : Context -> String -> ProjectTab -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx key tab draft =
    load
        { key = key
        , tab = tab
        , detail = Remote.NotAsked
        , form = Form.init form
        , base = Nothing
        , conflict = Nothing
        , resolver = ConflictResolver.init "project-conflict"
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
            let
                ( base, state ) =
                    case ( model.draft, model.base ) of
                        ( Just saved, _ ) ->
                            General.applyDraft saved detail model.form

                        ( Nothing, Just before ) ->
                            if Form.isDirty model.form then
                                General.rebase before detail model.form

                            else
                                ( General.baseOf detail, fill detail model.form )

                        ( Nothing, Nothing ) ->
                            ( General.baseOf detail, fill detail model.form )
            in
            ( { model | detail = Remote.settle model.detail (Ok detail), base = Just base, form = state, draft = Nothing }, Cmd.none, Nothing )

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
            case ( attempt.request, model.base ) of
                ( Just request, Just base ) ->
                    let
                        body =
                            encode base model.form request.values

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

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Replied ticket (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Copy.saved l)) form model.form
            in
            ( { model | form = fill detail state, base = Just (General.baseOf detail), detail = Remote.settle model.detail (Ok detail), keys = Api.keyDone model.keys }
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

                current =
                    if failure.code == "conflict" then
                        Remote.extension "current" Api.projectDetailDecoder (Api.toProblem failure)

                    else
                        Nothing
            in
            case ( current, model.base ) of
                ( Just theirs, Just before ) ->
                    let
                        ( base, rebased ) =
                            General.rebase before theirs state
                    in
                    ( { model | form = rebased, base = Just base, detail = Remote.settle model.detail (Ok theirs), conflict = Just theirs, resolver = ConflictResolver.reset model.resolver }
                    , Cmd.none
                    , Nothing
                    )
                        -- The form went away with its Save button.
                        |> focusing "project-conflict"

                _ ->
                    ( { model | form = state }, Cmd.map FormMsg cmd, expired failure )

        ResolverMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ResolverMsg cmd, Nothing )

        Merged ->
            case ( model.conflict, model.base ) of
                ( Just theirs, Just base ) ->
                    -- What was chosen is saved on top of what the other person wrote.
                    update ctx
                        Save
                        { model | form = General.resolve l base theirs model.resolver model.form, base = Just (General.baseOf theirs), conflict = Nothing }
                        |> focusing "project-save"

                _ ->
                    ( model, Cmd.none, Nothing )

        TakeCurrent ->
            case model.conflict of
                Just theirs ->
                    ( { model | form = fill theirs model.form, base = Just (General.baseOf theirs), conflict = Nothing }, Cmd.none, Nothing )
                        |> focusing "project-save"

                Nothing ->
                    ( model, Cmd.none, Nothing )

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
                |> focusing
                    (if detail.project.archived then
                        "project-unarchive"

                     else
                        "project-archive"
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
                        -- The button has nobody to add now: the next person is chosen in the field.
                        |> focusing "member-add"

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
                |> (case removedMember model (List.map .id detail.members) of
                        Just id ->
                            focusing (besideMember id model)

                        Nothing ->
                            identity
                   )

        MembersReplied (Err failure) ->
            if failure.code == "memberHasIssues" then
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.open (removedMember model model.pendingMembers |> Maybe.map View.removeMemberId |> Maybe.withDefault "member-add") model.unassignDialog
                in
                ( { model | unassignDialog = dialog }, Cmd.map UnassignDialogMsg cmd, Nothing )

            else
                ( { model | problem = Just (Copy.Failure.message l failure), unassignDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.unassignDialog }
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
            , Api.send { method = "POST", path = "projects/" ++ model.key ++ "/labels", body = Just body, key = Just key } (D.succeed ()) (LabelChanged "label-name")
            , Nothing
            )

        RenameStart label ->
            ( { model | renaming = Just ( label.id, label.name ) }, Cmd.none, Nothing )
                |> focusing "label-rename"

        RenameInput text ->
            ( { model | renaming = Maybe.map (\( id, _ ) -> ( id, text )) model.renaming }, Cmd.none, Nothing )

        RenameCancel ->
            ( { model | renaming = Nothing }, Cmd.none, Nothing )
                |> focusing (model.renaming |> Maybe.map (Tuple.first >> View.renameLabelId) |> Maybe.withDefault "label-name")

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
                    , Api.send { method = "PATCH", path = "labels/" ++ String.fromInt id, body = Just body, key = Just key } (D.succeed ()) (LabelChanged (View.renameLabelId id))
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        AskDelete label ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (View.deleteLabelId label.id) model.deleteDialog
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
                    , Api.send { method = "DELETE", path = path, body = Nothing, key = Just key } (D.succeed ()) (LabelChanged (besideLabel label.id model))
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        LabelChanged focus (Ok ()) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.deleteDialog

                ( reloaded, loadCmd ) =
                    load { model | deleteDialog = dialog, renaming = Nothing, newLabel = "", keys = Api.keyDone model.keys }
            in
            ( reloaded, Cmd.batch [ Cmd.map DeleteDialogMsg cmd, loadCmd ], Just (Event.Told (T.labelsSaved l)) )
                |> focusing focus

        NoOp ->
            ( model, Cmd.none, Nothing )

        LabelChanged _ (Err failure) ->
            ( { model | problem = Just (Copy.Failure.message l failure), deleteDialog = ConfirmDialog.setFailed (Api.failureProblem failure) model.deleteDialog }
            , Cmd.none
            , expired failure
            )


{-| What is typed in the general form and not saved, kept across a lost session.
-}
typed : Model -> Maybe E.Value
typed model =
    if Form.isDirty model.form then
        Maybe.map (\base -> General.draftOf base model.form) model.base

    else
        model.draft


{-| The keyboard goes to this element: the button that had it is gone or disabled.
-}
focusing : String -> ( Model, Cmd Msg, Maybe Event ) -> ( Model, Cmd Msg, Maybe Event )
focusing id ( model, cmd, event ) =
    ( model, Cmd.batch [ cmd, Klar.focus id NoOp ], event )


{-| The member of the shown list who is not among these.
-}
removedMember : Model -> List Int -> Maybe Int
removedMember model kept =
    membersOf model |> List.map .id |> List.filter (\id -> not (List.member id kept)) |> List.head


membersOf : Model -> List Api.User
membersOf model =
    Remote.toMaybe model.detail |> Maybe.map .members |> Maybe.withDefault []


{-| The Remove button beside this member's. The lead has none that works.
-}
besideMember : Int -> Model -> String
besideMember id model =
    let
        lead =
            Remote.toMaybe model.detail |> Maybe.andThen .leadId
    in
    membersOf model
        |> List.filter (\u -> Just u.id /= lead)
        |> Ui.beside .id id
        |> Maybe.map (.id >> View.removeMemberId)
        |> Maybe.withDefault "member-add"


besideLabel : Int -> Model -> String
besideLabel id model =
    Remote.toMaybe model.detail
        |> Maybe.map .labels
        |> Maybe.withDefault []
        |> Ui.beside .id id
        |> Maybe.map (.id >> View.deleteLabelId)
        |> Maybe.withDefault "label-name"


setArchived : Model -> Bool -> ( Model, Cmd Msg, Maybe Event )
setArchived model archived =
    put model ("projects/" ++ model.key) (E.object [ ( "archived", E.bool archived ) ]) Archived


{-| The members the project shall have: sent as who comes and who goes, so somebody another person added since
the page was read stays.
-}
putMembers : Model -> Bool -> List Int -> ( Model, Cmd Msg, Maybe Event )
putMembers model unassign ids =
    let
        shown =
            List.map .id (membersOf model)

        without others =
            List.filter (\id -> not (List.member id others))
    in
    put model
        ("projects/" ++ model.key ++ "/members")
        (E.object [ ( "add", E.list E.int (without shown ids) ), ( "remove", E.list E.int (without ids shown) ), ( "unassign", E.bool unassign ) ])
        MembersReplied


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
        Nav.view ctx.settings (Nav.rights ctx (Remote.toMaybe model.detail)) model.key (Remote.toMaybe model.detail) (ProjectsSettings model.key model.tab) (View.body ctx model)
