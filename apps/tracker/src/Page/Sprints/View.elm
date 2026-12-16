module Page.Sprints.View exposing (formOverlay, view)

{-| The sprint list, the plan of one sprint and the create and edit form.
-}

import Api exposing (Issue, Sprint)
import Context exposing (Context)
import Copy
import Copy.Project as Copy
import Copy.Sprint as Copy
import Copy.SprintReport as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Sprints.Types exposing (Model, Msg(..), fields, form)
import Route exposing (SprintsTarget(..))


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        isAdmin =
            ctx.can "sprint.manage"
    in
    case model.target of
        SprintsListing ->
            listView settings isAdmin model

        SprintsPlan _ ->
            detailView settings isAdmin model

        SprintsDetail _ ->
            Html.text ""

        SprintsPrint _ ->
            Html.text ""


stateBadge : Settings -> Sprint -> Html msg
stateBadge settings sprint =
    let
        l =
            Settings.locale settings
    in
    case sprint.state of
        "active" ->
            Badge.status Theme.Primary (Copy.sprintState l "active")

        "closed" ->
            Badge.status Theme.Neutral (Copy.sprintState l "closed")

        _ ->
            Badge.status Theme.Info (Copy.sprintState l "planned")


sprintProgress : Sprint -> Float
sprintProgress s =
    if s.state == "closed" then
        percent s.completedPoints s.committedPoints

    else
        percent s.donePoints s.points


percent : Int -> Int -> Float
percent part whole =
    if whole == 0 then
        0

    else
        toFloat part * 100 / toFloat whole


listView : Settings -> Bool -> Model -> Html Msg
listView settings isAdmin model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.sprints l)
            , PageHeader.subtitle (Copy.sprintsHint l)
            , PageHeader.actions
                (if isAdmin then
                    [ Button.view [ Button.id "sprint-new", Button.primary, Button.onClick (OpenForm Nothing), Button.settings settings ] (Copy.newSprint l) ]

                 else
                    []
                )
            ]
        , Select.view FilterMsg
            [ Select.label (Copy.project l)
            , Select.options (Remote.toMaybe model.projects |> Maybe.withDefault [] |> List.map (\p -> Select.option p.key (p.key ++ " · " ++ p.name)))
            , Select.clearable
            , Select.placeholder (Copy.projectAll l)
            , Select.settings settings
            ]
            model.projectFilter
        , ServerList.viewTable ListMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (Copy.sprints l)
            , Table.columns
                [ Table.text (Table.columnId "name") (Copy.name l) .name [ Table.unsortable, Table.minWidth 200, Table.cell (\s -> Link.view [ Link.settings settings ] (Link.internal ("/sprints/" ++ String.fromInt s.id)) s.name) ]
                , Table.text (Table.columnId "project") (Copy.project l) .projectKey [ Table.width 100, Table.unsortable ]
                , Table.custom (Table.columnId "state") (Copy.status l) (stateBadge settings) [ Table.width 120, Table.unsortable ]
                , Table.text (Table.columnId "start") (Copy.startDate l) .startDate [ Table.width 120, Table.unsortable ]
                , Table.text (Table.columnId "end") (Copy.endDate l) .endDate [ Table.width 120, Table.unsortable ]
                , Table.int (Table.columnId "points") (Copy.plannedPoints l) .points [ Table.width 110, Table.unsortable, Table.alignRight ]
                , Table.int (Table.columnId "committed") (T.committedTile l) .committedPoints [ Table.width 110, Table.unsortable, Table.alignRight ]
                , Table.trend (Table.columnId "burndown") (T.burndownTitle l) (\sp -> List.map toFloat sp.spark) [ Table.unsortable ]
                , Table.int (Table.columnId "capacity") (Copy.capacity l) .capacity [ Table.width 100, Table.unsortable, Table.alignRight ]
                , Table.progress (Table.columnId "done") (Copy.done l) (\s -> sprintProgress s) [ Table.width 160, Table.unsortable ]
                ]
            , Table.settings settings
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.rowActions
                (\s ->
                    Menu.link (Copy.openReport l) (Link.internal ("/sprints/" ++ String.fromInt s.id))
                        :: (if isAdmin && s.state /= "closed" then
                                [ Menu.item (Copy.edit l) (OpenForm (Just s)) ]

                            else
                                []
                           )
                )
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (Copy.noSprints l), EmptyState.settings settings ]
            ]
            model.list
        ]


detailView : Settings -> Bool -> Model -> Html Msg
detailView settings isAdmin model =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe model.sprint |> Maybe.map .name |> Maybe.withDefault (Copy.sprints l)

        actions =
            case ( isAdmin, Remote.toMaybe model.sprint ) of
                ( True, Just sprint ) ->
                    List.filterMap identity
                        [ if sprint.state == "closed" then
                            Nothing

                          else
                            Just (Button.view [ Button.id "sprint-edit", Button.onClick (OpenForm (Just sprint)), Button.settings settings ] (Copy.edit l))
                        , if sprint.state == "planned" then
                            Just (Button.view [ Button.id "sprint-start", Button.primary, Button.onClick AskStart, Button.settings settings ] (Copy.startSprint l))

                          else
                            Nothing
                        , if sprint.state == "active" then
                            Just (Button.view [ Button.id "sprint-close", Button.onClick AskClose, Button.settings settings ] (Copy.closeSprint l))

                          else
                            Nothing
                        ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = "/sprints", label = Copy.sprints l }
            , PageHeader.actions actions
            ]
            :: RemoteView.view [ RemoteView.id "sprint-detail", RemoteView.onRetry Reload, RemoteView.settings settings ] model.sprint (detailBody settings isAdmin model)
        )


detailBody : Settings -> Bool -> Model -> Sprint -> List (Html Msg)
detailBody settings isAdmin model sprint =
    let
        l =
            Settings.locale settings

        editable =
            isAdmin && sprint.state /= "closed"

        planned =
            Remote.toMaybe model.inSprint |> Maybe.map .total |> Maybe.withDefault sprint.issueCount
    in
    [ Card.view [ Card.title (Copy.sprintSummary l) ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ] [ stateBadge settings sprint, Text.text (sprint.startDate ++ " – " ++ sprint.endDate) ]
            , if sprint.goal == "" then
                Html.text ""

              else
                Text.paragraph sprint.goal
            , DescriptionList.view [ DescriptionList.columns 4, DescriptionList.settings settings ]
                [ DescriptionList.text (Copy.project l) sprint.projectKey
                , DescriptionList.text (Copy.issues l) (String.fromInt planned)
                , DescriptionList.text (Copy.plannedPoints l) (String.fromInt sprint.points)
                , DescriptionList.text (Copy.capacity l) (String.fromInt sprint.capacity)
                ]
            , Progress.view [ Progress.outOf sprint.donePoints sprint.points, Progress.label (Copy.donePoints l), Progress.showValue, Progress.settings settings ]
            , if sprint.capacity > 0 && sprint.points > sprint.capacity then
                Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.overcommitted l)

              else
                Html.text ""
            , case model.actionProblem of
                Just message ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            ]
        ]
    , Card.view [ Card.title (Copy.inSprint l) ]
        (RemoteView.view [ RemoteView.id "sprint-issues-remote", RemoteView.onRetry Reload, RemoteView.settings settings ]
            model.inSprint
            (\_ ->
                [ sprintIssues settings editable model ]
            )
        )
    , if editable then
        Card.view [ Card.title (Copy.backlogCandidates l) ]
            (RemoteView.view [ RemoteView.id "sprint-candidates-remote", RemoteView.onRetry Reload, RemoteView.settings settings ]
                model.candidates
                (\_ -> [ candidateIssues settings model ])
            )

      else
        Html.text ""
    ]


categoryTone : String -> Theme.Tone
categoryTone category =
    case category of
        "done" ->
            Theme.Success

        "doing" ->
            Theme.Primary

        _ ->
            Theme.Neutral


nonEmptyOr : String -> String -> String
nonEmptyOr fallback value =
    if value == "" then
        fallback

    else
        value


sprintIssues : Settings -> Bool -> Model -> Html Msg
sprintIssues settings editable model =
    planTable settings SprintTableMsg (Remote.map .items model.inSprint) (Copy.inSprint (Settings.locale settings)) editable (Button.view [ Button.small, Button.onClick RemoveSelected, Button.settings settings ] (Copy.removeFromSprint (Settings.locale settings))) model.sprintTable


candidateIssues : Settings -> Model -> Html Msg
candidateIssues settings model =
    planTable settings CandidateTableMsg (Remote.map .items model.candidates) (Copy.backlogCandidates (Settings.locale settings)) True (Button.view [ Button.small, Button.primary, Button.onClick AddSelected, Button.settings settings ] (Copy.addToSprint (Settings.locale settings))) model.candidateTable


planTable : Settings -> (Table.Msg -> Msg) -> Remote (List Issue) -> String -> Bool -> Html Msg -> Table.State Int -> Html Msg
planTable settings toMsg rows label selectable action state =
    let
        l =
            Settings.locale settings
    in
    Table.view toMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel label
         , Table.remote rows
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\i -> Link.view [ Link.settings settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 220, Table.wrap ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( categoryTone i.statusCategory, i.statusName )) [ Table.width 130 ]
            , Table.int (Table.columnId "estimate") (Copy.estimate l) .estimate [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> nonEmptyOr (Copy.unassigned l) i.assigneeName) [ Table.width 150 ]
            ]
         , Table.settings settings
         , Table.emptyState [ EmptyState.title (Copy.noIssues l), EmptyState.settings settings ]
         ]
            ++ (if selectable then
                    [ Table.selectable, Table.bulkActions [ action ] ]

                else
                    []
               )
        )
        state


formView : Settings -> Model -> Html Msg
formView settings model =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        editing =
            model.editing /= Nothing

        projectOptions =
            Remote.map (List.filter (not << .archived) >> List.map (\p -> Select.option p.id (p.key ++ " · " ++ p.name))) model.projects
    in
    FormLayout.view [ FormLayout.id "sprint-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.sprintSection l)
            (Copy.sprintSectionHint l)
            [ FormLayout.grid 2
                [ Form.select v fields.project projectOptions [ Select.label (Copy.project l), Select.disabled editing, Select.settings settings ]
                , Form.textInput v fields.name [ TextInput.label (Copy.name l), TextInput.autofocus ]
                , FormLayout.fullRow (Form.textArea v fields.goal [ TextArea.label (Copy.goal l), TextArea.rows 3 ])
                , Form.datePicker v fields.startDate [ DatePicker.label (Copy.startDate l), DatePicker.settings settings ]
                , Form.datePicker v fields.endDate [ DatePicker.label (Copy.endDate l), DatePicker.settings settings ]
                , Form.numberInput v fields.capacity [ NumberInput.label (Copy.capacity l), NumberInput.settings settings ]
                ]
            ]
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.id "sprint-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]


{-| The sprint form in a modal, for a new sprint (from the list) and an edit (from the list and the plan page).
-}
formOverlay : Settings -> Model -> Overlay Msg
formOverlay settings model =
    let
        l =
            Settings.locale settings
    in
    Modal.view FormModalMsg
        [ Modal.settings settings ]
        model.formModal
        (if model.editing == Nothing then
            Copy.newSprint l

         else
            Copy.editSprint l
        )
        [ formView settings model ]
