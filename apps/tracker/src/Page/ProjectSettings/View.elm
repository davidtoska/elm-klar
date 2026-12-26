module Page.ProjectSettings.View exposing (body, deleteLabelId, removeMemberId, renameLabelId)

{-| The three tabs of a project's settings (general, members, labels) and the ids of the buttons that
take the keyboard back.
-}

import Api exposing (Failure, Label, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.Admin as CopyAdmin
import Copy.IssueForm as CopyForm
import Copy.Project as CopyProject
import Copy.ProjectPages as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Color as Color
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Tag as Tag
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ProjectSettings.General as General exposing (encode, fields, fill, form)
import Page.ProjectSettings.Types exposing (Model, Msg(..))
import Route exposing (ProjectTab(..), ProjectsTarget(..))


body : Context -> Model -> Html Msg
body ctx model =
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
    Layout.stack [ Layout.gap 6 ]
        [ case ( model.conflict, model.base ) of
            ( Just theirs, Just base ) ->
                conflictView settings model base theirs

            _ ->
                generalForm settings model d
        , archiveSection settings d
        ]


generalForm : Settings -> Model -> ProjectDetail -> Html Msg
generalForm settings model d =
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
    FormLayout.view [ FormLayout.id "project-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings settings ]
        [ Form.summary v
        , FormLayout.section (CopyProject.projectSection l)
            (T.generalHint l)
            [ FormLayout.grid 2
                [ Form.textInput v fields.name []
                , Form.select v fields.visibility visibilities [ Select.settings settings ]
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.rows 4 ])
                , Form.select v fields.lead leads [ Select.clearable, Select.placeholder (CopyProject.noLead l), Select.settings settings ]
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.id "project-save", Button.primary, Button.submit, Button.loading saving, Button.disabled d.project.archived, Button.settings settings ] (Copy.save l)
            ]
        ]


{-| Somebody else has changed a field the person has changed too: both are shown, and nothing is written before
the choice.
-}
conflictView : Settings -> Model -> General.Base -> ProjectDetail -> Html Msg
conflictView settings model base theirs =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4, Layout.id "project-conflict-view" ]
        [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings, Alert.title (T.conflictTitle l) ] (CopyForm.conflictBody l)
        , ConflictResolver.view ResolverMsg
            [ ConflictResolver.onApply (always Merged), ConflictResolver.settings settings ]
            { label = T.resolverLabel l
            , ids = General.conflictIds
            , fields = Remote.Loaded (General.conflictFields l base model.form theirs)
            }
            model.resolver
        , Layout.row [ Layout.gap 2 ]
            [ Button.view [ Button.id "project-take-current", Button.onClick TakeCurrent, Button.settings settings ] (CopyForm.reloadForm l) ]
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
                        , ListItem.secondary (u.email ++ " · " ++ CopyAdmin.roleName l u.role)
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
                                        , Button.id (removeMemberId u.id)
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
            [ Button.view [ Button.small, Button.id (renameLabelId label.id), Button.disabled archived, Button.onClick (RenameStart label), Button.settings settings ] (T.rename l)
            , Button.view [ Button.small, Button.danger, Button.id (deleteLabelId label.id), Button.disabled archived, Button.onClick (AskDelete label), Button.settings settings ] (T.delete l)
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


removeMemberId : Int -> String
removeMemberId id =
    "member-remove-" ++ String.fromInt id


renameLabelId : Int -> String
renameLabelId id =
    "label-rename-" ++ String.fromInt id


deleteLabelId : Int -> String
deleteLabelId id =
    "label-delete-" ++ String.fromInt id
