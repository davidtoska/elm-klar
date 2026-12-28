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

import Api exposing (Label, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.Failure
import Copy.ProjectPages as T
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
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
        , keys = KlarApi.keys (ctx.keySeed ++ "project")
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

        GotDetail (Err problem) ->
            ( { model | detail = Remote.settle model.detail (Err problem) }, Cmd.none, expired problem )

        GotUsers result ->
            ( { model | users = Remote.settle model.users result }, Cmd.none, Nothing )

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
                        -- The body names the values that were there before, and the change ends them: a write of its own.
                        ( sent, write ) =
                            Api.write { method = "PUT", path = "projects/" ++ model.key, body = Just (encode base model.form request.values) }
                                Api.projectDetailDecoder
                                (Replied request.ticket)
                                { model | form = attempt.state }
                    in
                    ( sent, Cmd.batch [ Cmd.map FormMsg attempt.cmd, write ], Nothing )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Replied ticket reply ->
            case Api.settle reply model of
                ( settled, Ok detail ) ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (Ok (Copy.saved l)) form settled.form
                    in
                    ( { settled | form = fill detail state, base = Just (General.baseOf detail), detail = Remote.settle settled.detail (Ok detail) }
                    , Cmd.map FormMsg cmd
                    , Just (Event.Told (T.saved l))
                    )

                ( settled, Err problem ) ->
                    notSaved ticket problem settled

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

        Archived reply ->
            case Api.settle reply model of
                ( settled, Ok detail ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close settled.archiveDialog
                    in
                    ( { settled | archiveDialog = dialog, detail = Remote.settle settled.detail (Ok detail) }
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

                ( settled, Err problem ) ->
                    ( { settled | archiveDialog = ConfirmDialog.setFailed problem settled.archiveDialog }
                    , Cmd.none
                    , expired problem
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

        MembersReplied reply ->
            case Api.settle reply model of
                ( settled, Ok detail ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close settled.unassignDialog
                    in
                    ( { settled | detail = Remote.settle settled.detail (Ok detail), unassignDialog = dialog, pendingMembers = [] }
                    , Cmd.map UnassignDialogMsg cmd
                    , Just (Event.Told (T.membersSaved l))
                    )
                        |> (case removedMember model (List.map .id detail.members) of
                                Just id ->
                                    focusing (besideMember id model)

                                Nothing ->
                                    identity
                           )

                ( settled, Err problem ) ->
                    if KlarApi.code problem == "memberHasIssues" then
                        let
                            ( dialog, cmd ) =
                                ConfirmDialog.open (removedMember settled settled.pendingMembers |> Maybe.map View.removeMemberId |> Maybe.withDefault "member-add") settled.unassignDialog
                        in
                        ( { settled | unassignDialog = dialog }, Cmd.map UnassignDialogMsg cmd, Nothing )

                    else
                        ( { settled | problem = Just (Copy.Failure.message l problem), unassignDialog = ConfirmDialog.setFailed problem settled.unassignDialog }
                        , Cmd.none
                        , expired problem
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
            in
            { model | problem = Nothing }
                |> Api.write { method = "POST", path = "projects/" ++ model.key ++ "/labels", body = Just body } (D.succeed ()) (LabelChanged "label-name")
                |> withoutEvent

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
                    { model | problem = Nothing }
                        |> Api.writeAnew
                            { method = "PATCH", path = "labels/" ++ String.fromInt id, body = Just (E.object [ ( "name", E.string (String.trim name) ) ]) }
                            (D.succeed ())
                            (LabelChanged (View.renameLabelId id))
                        |> withoutEvent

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
                    { model | deleteDialog = ConfirmDialog.setBusy model.deleteDialog }
                        |> Api.write { method = "DELETE", path = "labels/" ++ String.fromInt label.id ++ "?force=1", body = Nothing } (D.succeed ()) (LabelChanged (besideLabel label.id model))
                        |> withoutEvent

                Nothing ->
                    ( model, Cmd.none, Nothing )

        LabelChanged focus reply ->
            case Api.settle reply model of
                ( settled, Ok () ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close settled.deleteDialog

                        ( reloaded, loadCmd ) =
                            load { settled | deleteDialog = dialog, renaming = Nothing, newLabel = "" }
                    in
                    ( reloaded, Cmd.batch [ Cmd.map DeleteDialogMsg cmd, loadCmd ], Just (Event.Told (T.labelsSaved l)) )
                        |> focusing focus

                ( settled, Err problem ) ->
                    ( { settled | problem = Just (Copy.Failure.message l problem), deleteDialog = ConfirmDialog.setFailed problem settled.deleteDialog }
                    , Cmd.none
                    , expired problem
                    )

        NoOp ->
            ( model, Cmd.none, Nothing )


withoutEvent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Event )
withoutEvent ( model, cmd ) =
    ( model, cmd, Nothing )


{-| A save the server refused. When both changed the same field, the other person's project comes in the answer
and the form is laid over it.
-}
notSaved : Submission.Ticket -> Remote.Problem -> Model -> ( Model, Cmd Msg, Maybe Event )
notSaved ticket problem model =
    let
        ( state, cmd ) =
            Form.finish ticket (Err (KlarApi.submissionError problem)) form model.form

        current =
            if KlarApi.code problem == "conflict" then
                Remote.extension "current" Api.projectDetailDecoder problem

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
            ( { model | form = state }, Cmd.map FormMsg cmd, expired problem )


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


{-| A PUT that says how the project shall be (archived or not, who is in it): every press is a write of its own.
-}
put : Model -> String -> E.Value -> (KlarApi.Reply ProjectDetail -> Msg) -> ( Model, Cmd Msg, Maybe Event )
put model path body toMsg =
    Api.writeAnew { method = "PUT", path = path, body = Just body } Api.projectDetailDecoder toMsg model |> withoutEvent


expired : Remote.Problem -> Maybe Event
expired problem =
    if KlarApi.sessionEnded problem then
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
