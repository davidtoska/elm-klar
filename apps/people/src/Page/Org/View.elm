module Page.Org.View exposing (overlays, view)

{-| The organisation page's drawing: the header, the mode and as-of controls, the
planned-moves banner, the tree and detail panes in a splitter, and the dialogs.
-}

import Api.Org as Org
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Tree as Tree
import Klar.TreeSelect as TreeSelect
import Page.Org.Form exposing (FormMode(..), fields, form)
import Page.Org.Nodes exposing (NodeId(..), ancestors, departmentNodes, nodeIds, pickNodes, reportingNodes)
import Page.Org.State exposing (Mode(..), Model, Msg(..))
import Route
import Ui
import Ui.Conflict as Conflict
import Ui.Discard as Discard


view : Context -> Model -> Html Msg
view ctx model =
    let
        pick =
            Ui.pick ctx

        nodes =
            case model.mode of
                ByDepartment ->
                    Remote.map (.items >> departmentNodes) model.depts

                ByReporting ->
                    Remote.map (reportingNodes (badgeText ctx) model.reports) model.depts

        treeCard =
            Card.view [ Card.title (pick "Organisasjon" "Organization") ]
                [ Tree.viewRemote TreeMsg
                    [ Tree.ariaLabel
                        (case model.mode of
                            ByDepartment ->
                                pick "Avdelinger" "Departments"

                            ByReporting ->
                                pick "Rapporteringslinje" "Reporting line"
                        )
                    , Tree.filterBox
                    , Tree.filterPlaceholder (pick "Søk i treet" "Search the tree")
                    , Tree.onRetry Refresh
                    , Tree.onRetryChildren RetryChildren
                    , Tree.emptyState [ EmptyState.title (pick "Ingen avdelinger" "No departments") ]
                    , Tree.settings ctx.settings
                    ]
                    model.tree
                    nodes
                ]

        panes =
            [ Splitter.pane (pick "Treet" "Tree") treeCard |> Splitter.minPixels 280
            , Splitter.pane (pick "Detaljer" "Details") (detailPane ctx model) |> Splitter.minPixels 280
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (pick "Organisasjon" "Organization")
            , PageHeader.subtitle (Remote.toMaybe model.depts |> Maybe.map (.items >> List.length >> String.fromInt >> (\n -> n ++ " " ++ pick "avdelinger" "departments")) |> Maybe.withDefault "")
            , PageHeader.actions
                ([ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (pick "Last på nytt" "Reload") ]
                    ++ (if Ui.can ctx "org.manage" then
                            [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "org-new", Button.onClick OpenNew, Button.settings ctx.settings ] (pick "Ny avdeling" "New department") ]

                        else
                            []
                       )
                )
            ]
        , notice ctx model
        , Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.label (pick "Vis" "Show")
                , SegmentedControl.id "org-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option ByDepartment (pick "Etter avdeling" "By department")
                    , SegmentedControl.option ByReporting (pick "Etter rapporteringslinje" "By reporting line")
                    ]
                , SegmentedControl.selected model.mode
                , SegmentedControl.onChange ModeChanged
                , SegmentedControl.settings ctx.settings
                ]
            , DatePicker.view PickerMsg [ DatePicker.label (pick "Som på" "As of"), DatePicker.clearable, DatePicker.settings ctx.settings ] model.picker
            ]
        , banner ctx model
        , Splitter.view SplitMsg
            [ Splitter.height 640, Splitter.stackBelow 720, Splitter.stackedAsContent, Splitter.settings ctx.settings ]
            model.split
            panes
        ]


notice : Context -> Model -> Html Msg
notice ctx model =
    case model.notice of
        Just ( tone, text ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.id "org-notice", Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text

        Nothing ->
            Html.text ""


banner : Context -> Model -> Html Msg
banner ctx model =
    case model.asOf of
        Nothing ->
            Html.text ""

        Just date ->
            let
                pick =
                    Ui.pick ctx

                labels =
                    { title = pick "Stilling" "Title", department = pick "Avdeling" "Department", manager = pick "Leder" "Manager" }

                shown =
                    10
            in
            Alert.viewWith
                [ Alert.tone Theme.Info
                , Alert.id "org-banner"
                , Alert.title (pick "Planlagt organisasjon " "Planned organization " ++ Ui.day ctx (Date.toIso date))
                , Alert.settings ctx.settings
                ]
                [ case model.planned of
                    Remote.Loaded [] ->
                        Html.text (pick "Ingen planlagte endringer frem til denne datoen." "No changes are planned up to this date.")

                    Remote.Loaded moves ->
                        Layout.stack [ Layout.gap 3 ]
                            (List.map
                                (\p ->
                                    Layout.stack [ Layout.gap 1 ]
                                        [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee p.employeeId))) (p.number ++ " " ++ p.name ++ " · " ++ Ui.day ctx p.effectiveFrom)
                                        , Diff.viewStatic [ Diff.settings ctx.settings ] (Diff.fields (Org.plannedRows labels p))
                                        ]
                                )
                                (List.take shown moves)
                                ++ (if List.length moves > shown then
                                        [ Text.muted (pick ("og " ++ String.fromInt (List.length moves - shown) ++ " til") ("and " ++ String.fromInt (List.length moves - shown) ++ " more")) ]

                                    else
                                        []
                                   )
                            )

                    Remote.Failed _ ->
                        Html.text (pick "Kunne ikke hente planlagte endringer." "The planned changes could not be loaded.")

                    _ ->
                        Html.text (pick "Henter planlagte endringer …" "Loading planned changes …")
                ]


detailPane : Context -> Model -> Html Msg
detailPane ctx model =
    let
        pick =
            Ui.pick ctx
    in
    case Tree.selectedId nodeIds model.tree of
        Just (Dept _) ->
            departmentCard ctx model

        Just (Person id) ->
            personCard ctx model id

        Nothing ->
            EmptyState.view
                [ EmptyState.icon Icon.building
                , EmptyState.title (pick "Velg en avdeling eller en person" "Select a department or a person")
                , EmptyState.description (pick "Bruk piltastene i treet, og Enter for å åpne." "Use the arrow keys in the tree, and Enter to open.")
                , EmptyState.settings ctx.settings
                ]


personCard : Context -> Model -> Int -> Html Msg
personCard ctx model id =
    let
        pick =
            Ui.pick ctx

        found =
            case model.depts of
                Remote.Loaded t ->
                    if t.rootId == id then
                        Just ( t.rootName, t.rootTitle, "" )

                    else
                        Dict.values model.reports
                            |> List.filterMap Remote.toMaybe
                            |> List.concat
                            |> List.filter (\r -> r.id == id)
                            |> List.head
                            |> Maybe.map (\r -> ( r.name, r.title, r.departmentName ))

                _ ->
                    Nothing

        reports =
            Dict.get id model.reports |> Maybe.andThen Remote.toMaybe |> Maybe.map List.length
    in
    case found of
        Just ( name, title, department ) ->
            Card.view [ Card.title name ]
                [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text (pick "Stilling" "Title") title
                    , DescriptionList.maybe (pick "Avdeling" "Department") (nonEmpty department)
                    , DescriptionList.maybe (pick "Direkte medarbeidere" "Direct reports") (Maybe.map String.fromInt reports)
                    ]
                , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee id))) (pick "Åpne ansattkortet" "Open the record")
                ]

        Nothing ->
            EmptyState.view [ EmptyState.title (pick "Velg en person" "Select a person"), EmptyState.settings ctx.settings ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.trim s == "" then
        Nothing

    else
        Just s


departmentCard : Context -> Model -> Html Msg
departmentCard ctx model =
    let
        pick =
            Ui.pick ctx

        dash s =
            if String.trim s == "" then
                "-"

            else
                s
    in
    case model.detail of
        Remote.Loaded detail ->
            let
                d =
                    detail.department
            in
            Layout.stack [ Layout.gap 4 ]
                [ Card.view [ Card.title d.name ]
                    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                        [ DescriptionList.text (pick "Leder" "Head") (dash d.headName)
                        , DescriptionList.text (pick "HR-partner" "HR partner") (dash d.hrPartnerName)
                        , DescriptionList.text (pick "Kostnadssted" "Cost center") (dash d.costCenter)
                        , DescriptionList.text (pick "Minste dekning" "Coverage rule") (String.fromInt d.minCoveragePercent ++ " %")
                        , DescriptionList.text (pick "Antall direkte medarbeidere" "Span of control") (String.fromInt detail.spanOfControl)
                        , DescriptionList.text (pick "Ansatte" "People") (peopleOf ctx model d.id)
                        , DescriptionList.text (pick "Underavdelinger" "Sub-departments") (String.fromInt (List.length detail.children))
                        ]
                    , if Ui.can ctx "org.manage" then
                        Layout.row [ Layout.gap 2 ]
                            [ Button.view [ Button.secondary, Button.icon Icon.edit, Button.id "org-edit", Button.onClick OpenEdit, Button.settings ctx.settings ] (pick "Rediger" "Edit")
                            , Button.view [ Button.secondary, Button.icon Icon.arrowRight, Button.id "org-move", Button.onClick OpenMove, Button.settings ctx.settings ] (pick "Flytt" "Move")
                            , Button.view [ Button.danger, Button.id "org-close", Button.onClick AskClose, Button.settings ctx.settings ] (pick "Lukk" "Close")
                            ]

                      else
                        Html.text ""
                    ]
                , Card.view [ Card.title (pick "Medlemmer" "Members") ] [ membersTable ctx model ]
                ]

        Remote.Failed _ ->
            EmptyState.view [ EmptyState.title (pick "Kunne ikke hente avdelingen" "The department could not be loaded"), EmptyState.settings ctx.settings ]

        _ ->
            Card.view [ Card.title (pick "Avdeling" "Department") ] [ Text.muted (pick "Laster …" "Loading …") ]


{-| How many work in a department, below it and in it. The tree has the counts (of the chosen day
too); the answer about one department does not.
-}
peopleOf : Context -> Model -> Int -> String
peopleOf ctx model id =
    case Remote.toMaybe model.depts |> Maybe.andThen (.items >> List.filter (\d -> d.id == id) >> List.head) of
        Just d ->
            String.fromInt d.people ++ " (" ++ String.fromInt d.direct ++ " " ++ Ui.pick ctx "direkte" "direct" ++ ")"

        Nothing ->
            "-"


membersTable : Context -> Model -> Html Msg
membersTable ctx model =
    let
        pick =
            Ui.pick ctx
    in
    Table.view MemberTable
        [ Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.remote model.members
        , Table.columns
            [ Table.text (Table.columnId "name") (pick "Navn" "Name") .name [ Table.cell (\m -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee m.id))) m.name), Table.minWidth 180 ]
            , Table.text (Table.columnId "number") (pick "Nummer" "Number") .number []
            , Table.text (Table.columnId "title") (pick "Stilling" "Title") .title [ Table.minWidth 160 ]
            ]
        , Table.onRowClick OpenMember
        , Table.pageSizes [ 10, 25, 50 ]
        , Table.settings ctx.settings
        , Table.ariaLabel (pick "Medlemmer" "Members")
        , Table.emptyState [ EmptyState.title (pick "Ingen medlemmer" "No members") ]
        ]
        model.memberTable


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        pick =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        title =
            case model.formMode of
                Create ->
                    pick "Ny avdeling" "New department"

                Edit d ->
                    pick "Rediger " "Edit " ++ d.name

        selectedName =
            case model.detail of
                Remote.Loaded detail ->
                    detail.department.name

                _ ->
                    ""

        moveNodes =
            case ( model.depts, model.shown ) of
                ( Remote.Loaded t, Just id ) ->
                    pickNodes (List.filter (\d -> d.id /= id && not (List.member id (ancestors t.items d.id))) t.items)

                _ ->
                    []
    in
    [ Modal.view FormModalMsg
        [ Modal.medium, Modal.busy saving, Modal.onRequestClose (FormDiscardMsg Discard.request), Modal.settings ctx.settings ]
        model.formModal
        title
        [ FormLayout.view [ FormLayout.id "department", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Conflict.view ctx "department-conflict" model.formConflict
            , Form.summary v
            , Form.textInput v fields.name [ TextInput.settings ctx.settings ]
            , Form.textInput v fields.costCenter [ TextInput.settings ctx.settings ]
            , Form.numberInput v fields.coverage [ NumberInput.settings ctx.settings ]
            , Form.select v fields.partner model.partnerOptions [ Select.serverSearch, Select.searchPlaceholder (pick "Søk etter ansatt" "Search employees"), Select.settings ctx.settings ]
            , Form.select v fields.head model.headOptions [ Select.serverSearch, Select.searchPlaceholder (pick "Søk etter ansatt" "Search employees"), Select.clearable, Select.settings ctx.settings ]
            , Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "department-cancel", Button.onClick (FormDiscardMsg Discard.request), Button.settings ctx.settings ] (pick "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "department-save", Button.loading saving, Button.settings ctx.settings ] (pick "Lagre" "Save")
                ]
            ]
        ]
    , Discard.view ctx FormDiscardMsg model.formDiscard
    , Modal.view MoveModalMsg
        [ Modal.medium, Modal.busy model.moving, Modal.settings ctx.settings ]
        model.moveModal
        (pick "Flytt " "Move " ++ selectedName)
        [ Layout.stack [ Layout.gap 4 ]
            [ TreeSelect.view MoveSelectMsg
                [ TreeSelect.label (pick "Ny overordnet avdeling" "New parent department")
                , TreeSelect.hint (pick "La stå tom for øverste nivå." "Leave empty for the top level.")
                , TreeSelect.nodes moveNodes
                , TreeSelect.clearable
                , TreeSelect.settings ctx.settings
                ]
                model.moveSelect
            , Layout.row [ Layout.gap 2, Layout.justifyEnd ]
                [ Button.view [ Button.secondary, Button.id "move-cancel", Button.onClick CancelMove, Button.settings ctx.settings ] (pick "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.icon Icon.check, Button.id "move-save", Button.loading model.moving, Button.onClick DoMove, Button.settings ctx.settings ] (pick "Flytt" "Move")
                ]
            ]
        ]
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (pick "Avdelingen forsvinner fra treet. Den kan ikke lukkes så lenge den har ansatte eller underavdelinger." "The department leaves the tree. It cannot be closed while it has people or sub-departments.")
        , ConfirmDialog.confirmLabel (pick "Lukk avdelingen" "Close department")
        , ConfirmDialog.onConfirm DoClose
        , ConfirmDialog.onCancel CancelClose
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (pick "Lukke " "Close " ++ selectedName ++ "?")
    ]


badgeText : Context -> String -> String
badgeText ctx key =
    case key of
        "starting" ->
            Ui.pick ctx "Starter" "Starting"

        "leaving" ->
            Ui.pick ctx "Slutter" "Leaving"

        _ ->
            Ui.pick ctx "Ingen etterfølger" "No successor"
