module Page.Issue.Relations exposing
    ( banner
    , childrenCard
    , overlays
    , relationsCard
    , resolutionBadge
    , update
    )

{-| Relations (blocks, duplicates, relates) with a picker that asks the server, the triage banner of
an untriaged issue and the children of an epic with their progress. The answers of the relation
and triage requests are whole issues, so the page takes them as its new detail.
-}

import Api exposing (IssueDetail, Link)
import Api.Bulk
import Api.Issues
import Context exposing (Context, Out(..))
import Copy
import Copy.Bulk as Bulk
import Copy.Discussion as D
import Copy.Failure
import Dict
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as KLink
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Issue.Send exposing (addCmd, answered, loadActivity)
import Page.Issue.Sync exposing (endedBy, syncControls)
import Page.Issue.Types exposing (Model, Msg(..), canEdit, statusNameOf)
import Ui



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        LinkKindMsg inner ->
            let
                ( kind, cmd ) =
                    Select.update inner model.linkKind
            in
            ( { model | linkKind = kind, linkProblem = Nothing }, Cmd.map LinkKindMsg cmd, [] )

        LinkTargetMsg inner ->
            let
                ( target, cmd ) =
                    Select.update inner model.linkTarget

                text =
                    String.trim (Select.query target)
            in
            if Select.query target /= Select.query model.linkTarget then
                if String.length text >= 2 then
                    ( { model | linkTarget = target, linkHits = Remote.refresh (keepHits model.linkHits), linkProblem = Nothing }
                    , Cmd.batch [ Cmd.map LinkTargetMsg cmd, Api.Issues.searchIssues text (LinkHitsReply text) ]
                    , []
                    )

                else
                    ( { model | linkTarget = target, linkHits = Remote.NotAsked }, Cmd.map LinkTargetMsg cmd, [] )

            else
                ( { model | linkTarget = target }, Cmd.map LinkTargetMsg cmd, [] )

        LinkHitsReply text result ->
            if text /= String.trim (Select.query model.linkTarget) then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok page ->
                        ( { model | linkHits = Remote.settle model.linkHits (Ok page.items) }, Cmd.none, [] )

                    Err problem ->
                        ( { model | linkHits = Remote.settle model.linkHits (Err problem) }, Cmd.none, endedBy problem )

        AddLink ->
            case ( Remote.toMaybe model.detail, Select.value model.linkKind, Select.value model.linkTarget ) of
                ( Just d, Just kind, Just target ) ->
                    { model | linkBusy = True, linkProblem = Nothing }
                        |> Api.Issues.addLink d.issue.id kind target (LinkAdded model.generation)
                        |> (\( sent, cmd ) -> ( sent, cmd, [] ))

                ( Just _, _, Nothing ) ->
                    ( { model | linkProblem = Just (D.noTarget (Settings.locale ctx.settings)) }, Klar.focus "issue-link-target" NoFocus, [] )

                _ ->
                    ( model, Cmd.none, [] )

        LinkAdded generation reply ->
            answered reply
                model
                (\detail settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        loadActivity
                            (syncControls detail
                                { settled
                                    | detail = Remote.settle settled.detail (Ok detail)
                                    , linkBusy = False
                                    , linkProblem = Nothing
                                    , linkTarget = Select.init "issue-link-target"
                                    , linkHits = Remote.NotAsked
                                }
                            )
                            |> (\( m, cmd ) -> ( m, cmd, [] ))
                )
                (\problem settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        ( { settled | linkBusy = False, linkProblem = Just (Dict.get "target" (KlarApi.fields problem) |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) problem)) }
                        , Cmd.none
                        , endedBy problem
                        )
                )

        RemoveLink id ->
            case Remote.toMaybe model.detail of
                Just d ->
                    { model | linkBusy = True, linkProblem = Nothing }
                        |> Api.Issues.deleteLink d.issue.id id (LinkRemoved model.generation id)
                        |> (\( sent, cmd ) -> ( sent, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        LinkRemoved generation id reply ->
            answered reply
                model
                (\detail settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        ( syncControls detail { settled | detail = Remote.settle settled.detail (Ok detail), linkBusy = False }
                        , Klar.focus (afterRemoval id (Remote.toMaybe settled.detail |> Maybe.map .links |> Maybe.withDefault [])) NoFocus
                        , []
                        )
                )
                (\problem settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        ( { settled | linkBusy = False, linkProblem = Just (Copy.Failure.message (Settings.locale ctx.settings) problem) }, Klar.focus (removeId id) NoFocus, endedBy problem )
                )

        TriageAccept ->
            runTriage "accept" "" { model | triaging = Just { action = "accept", text = "", busy = True, problem = Nothing } }

        TriageAsk action ->
            let
                ( modal, cmd ) =
                    Modal.open ("triage-" ++ action) model.triageModal
            in
            ( { model | triaging = Just { action = action, text = "", busy = False, problem = Nothing }, triageModal = modal }
            , Cmd.map TriageModalMsg cmd
            , []
            )

        TriageInput text ->
            ( { model | triaging = Maybe.map (\t -> { t | text = text, problem = Nothing }) model.triaging }, Cmd.none, [] )

        TriageModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.triageModal
            in
            ( { model | triageModal = modal, triaging = closedWith modal model.triaging }, Cmd.map TriageModalMsg cmd, [] )

        TriageSubmit ->
            case model.triaging of
                Just t ->
                    runTriage t.action t.text { model | triaging = Just { t | busy = True, problem = Nothing } }

                Nothing ->
                    ( model, Cmd.none, [] )

        RestoreIssue ->
            case Remote.toMaybe model.detail of
                Just d ->
                    Api.Bulk.restoreIssue d.issue.id (Restored model.generation) model |> (\( sent, cmd ) -> ( sent, cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        Restored generation reply ->
            answered reply
                model
                (\detail settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        -- The banner went away with its button.
                        loadActivity (syncControls detail { settled | detail = Remote.settle settled.detail (Ok detail) })
                            |> addCmd (Klar.focus "watch-issue" NoFocus)
                            |> (\( m, c ) -> ( m, c, [ RefusalOver ] ))
                )
                (\problem settled ->
                    ( settled, Cmd.none, endedBy problem ++ [ Context.Refused (Copy.Failure.message (Settings.locale ctx.settings) problem) ] )
                )

        TriageDone generation reply ->
            answered reply
                model
                (\detail settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        let
                            ( modal, cmd ) =
                                Modal.close settled.triageModal
                        in
                        loadActivity (syncControls detail { settled | detail = Remote.settle settled.detail (Ok detail), triaging = Nothing, triageModal = modal })
                            |> addCmd (Cmd.map TriageModalMsg cmd)
                            |> addCmd (Klar.focus "watch-issue" NoFocus)
                            |> (\( m, c ) -> ( m, c, [ RefreshCounts ] ))
                )
                (\problem settled ->
                    if generation /= settled.generation then
                        ( settled, Cmd.none, [] )

                    else
                        let
                            message =
                                [ "of", "comment", "action" ]
                                    |> List.filterMap (\field -> Dict.get field (KlarApi.fields problem))
                                    |> List.head
                                    |> Maybe.withDefault (Copy.Failure.message (Settings.locale ctx.settings) problem)
                        in
                        ( { settled | triaging = Maybe.map (\t -> { t | busy = False, problem = Just message }) settled.triaging }, Klar.focus "triage-text" NoFocus, endedBy problem )
                )

        ChildTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.childTable
            in
            ( { model | childTable = table }, Cmd.map ChildTableMsg cmd, [] )

        _ ->
            ( model, Cmd.none, [] )


{-| A closed modal forgets a half-written triage; the plain accept has no modal and stays.
-}
closedWith : Modal.State -> Maybe { action : String, text : String, busy : Bool, problem : Maybe String } -> Maybe { action : String, text : String, busy : Bool, problem : Maybe String }
closedWith modal triaging =
    if Modal.isOpen modal then
        triaging

    else
        case triaging of
            Just t ->
                if t.action == "accept" then
                    triaging

                else
                    Nothing

            Nothing ->
                Nothing


{-| Where the keyboard goes when a relation is gone with its button: the button of the relation
beside it, or the picker of a new one.
-}
afterRemoval : Int -> List Link -> String
afterRemoval id links =
    Ui.beside .id id (List.filter removable links)
        |> Maybe.map (.id >> removeId)
        |> Maybe.withDefault "issue-link-target"


{-| A relation whose source the person may not see is not theirs to remove: the server refuses it.
-}
removable : Link -> Bool
removable link =
    link.outgoing || not link.hidden


removeId : Int -> String
removeId id =
    "remove-link-" ++ String.fromInt id


keepHits : Remote.Remote (List a) -> Remote.Remote (List a)
keepHits hits =
    hits


runTriage : String -> String -> Model -> ( Model, Cmd Msg, List Out )
runTriage action text model =
    case Remote.toMaybe model.detail of
        Just d ->
            Api.Issues.triage d.issue.id action text (TriageDone model.generation) model |> (\( sent, cmd ) -> ( sent, cmd, [] ))

        Nothing ->
            ( model, Cmd.none, [] )



-- VIEWS


{-| The banner of an untriaged issue with the three triage actions, for those who may edit.
-}
banner : Context -> Model -> IssueDetail -> Html Msg
banner ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        busy =
            case model.triaging of
                Just t ->
                    t.busy && t.action == "accept"

                Nothing ->
                    False

        problem =
            case model.triaging of
                Just t ->
                    if t.action == "accept" then
                        t.problem

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    if detail.deleted then
        Layout.stack [ Layout.gap 2 ]
            [ Alert.view [ Alert.tone Theme.Danger, Alert.id "deleted-banner", Alert.settings ctx.settings ] (Bulk.restoreBanner l)
            , if detail.archived then
                Html.text ""

              else
                Button.view [ Button.id "restore-issue", Button.primary, Button.onClick RestoreIssue, Button.settings ctx.settings ] (Bulk.restoreIssue l)
            ]

    else if detail.untriaged && canEdit ctx detail then
        Layout.stack [ Layout.gap 2 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.id "triage-banner", Alert.settings ctx.settings ] (D.triageBanner l)
            , Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.id "triage-accept", Button.primary, Button.loading busy, Button.onClick TriageAccept, Button.settings ctx.settings ] (D.accept l)
                , Button.view [ Button.id "triage-duplicate", Button.onClick (TriageAsk "duplicate"), Button.settings ctx.settings ] (D.closeAsDuplicate l)
                , Button.view [ Button.id "triage-decline", Button.onClick (TriageAsk "decline"), Button.settings ctx.settings ] (D.decline l)
                ]
            , case problem of
                Just text ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] text

                Nothing ->
                    Html.text ""
            ]

    else
        Html.text ""


{-| The modal of "Close as duplicate" and "Decline".
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        t =
            Maybe.withDefault { action = "", text = "", busy = False, problem = Nothing } model.triaging

        action =
            t.action

        text =
            t.text

        busy =
            t.busy

        problem =
            t.problem

        field =
            if action == "decline" then
                TextArea.view
                    [ TextArea.id "triage-text"
                    , TextArea.label (D.declineReason l)
                    , TextArea.value text
                    , TextArea.onInput TriageInput
                    , TextArea.errorMaybe problem
                    , TextArea.rows 4
                    , TextArea.settings ctx.settings
                    ]

            else
                TextInput.view
                    [ TextInput.id "triage-text"
                    , TextInput.label (D.duplicateOfLabel l)
                    , TextInput.value text
                    , TextInput.onInput TriageInput
                    , TextInput.onEnter TriageSubmit
                    , TextInput.errorMaybe problem
                    , TextInput.placeholder "WEB-1"
                    , TextInput.settings ctx.settings
                    ]
    in
    [ Modal.view TriageModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy busy
        , Modal.footer
            [ Button.view [ Button.id "triage-submit", Button.primary, Button.loading busy, Button.onClick TriageSubmit, Button.settings ctx.settings ]
                (if action == "decline" then
                    D.decline l

                 else
                    D.closeAsDuplicate l
                )
            ]
        ]
        model.triageModal
        (if action == "decline" then
            D.triageDeclineTitle l

         else
            D.triageDuplicateTitle l
        )
        [ field ]
    ]


{-| "Duplicate of WEB-3" or "Declined" next to the title of a closed issue.
-}
resolutionBadge : Context -> IssueDetail -> Html msg
resolutionBadge ctx detail =
    let
        l =
            Settings.locale ctx.settings
    in
    case detail.resolution of
        "duplicate" ->
            case List.filter (\k -> k.kind == "duplicates" && k.outgoing && not k.hidden) detail.links |> List.head of
                Just k ->
                    Badge.status Theme.Neutral (D.duplicateOf l k.otherKey)

                Nothing ->
                    Badge.status Theme.Neutral (D.duplicateOfShort l)

        "wontfix" ->
            Badge.status Theme.Neutral (D.declined l)

        _ ->
            Html.text ""


relationsCard : Context -> Model -> IssueDetail -> Html Msg
relationsCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        editable =
            canEdit ctx detail

        kindOptions =
            List.map (\( key, label ) -> Select.option key label) (D.relationKinds l)

        hitOptions =
            Remote.map
                (\issues ->
                    List.filter (\i -> i.id /= detail.issue.id) issues
                        |> List.map (\i -> Select.option i.key (i.key ++ "  " ++ i.title))
                )
                model.linkHits
    in
    Card.view [ Card.title (D.relations l), Card.id "issue-relations" ]
        [ Layout.stack [ Layout.gap 3 ]
            ((if List.isEmpty detail.links then
                [ Text.muted (D.noRelations l) ]

              else
                List.map (linkRow ctx model detail editable) detail.links
             )
                ++ (if editable then
                        [ Layout.row [ Layout.gap 3, Layout.alignEnd ]
                            [ Select.view LinkKindMsg
                                [ Select.label (D.relationKind l)
                                , Select.options kindOptions
                                , Select.settings ctx.settings
                                ]
                                model.linkKind
                            , Select.view LinkTargetMsg
                                [ Select.label (D.relationTarget l)
                                , Select.serverSearch
                                , Select.remote hitOptions
                                , Select.valueText identity
                                , Select.searchPlaceholder (D.searchHint l)
                                , Select.errorMaybe model.linkProblem
                                , Select.settings ctx.settings
                                ]
                                model.linkTarget
                            , Button.view
                                [ Button.id "add-link"
                                , Button.primary
                                , Button.loading model.linkBusy
                                , Button.onClick AddLink
                                , Button.settings ctx.settings
                                ]
                                (D.addRelation l)
                            ]
                        ]

                    else
                        []
                   )
            )
        ]


linkRow : Context -> Model -> IssueDetail -> Bool -> Link -> Html Msg
linkRow ctx model detail editable link =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.row [ Layout.gap 3, Layout.alignCenter ]
        ([ Text.strong (D.kindLabel l link.kind link.outgoing) ]
            ++ (if link.hidden then
                    [ Text.muted (D.hiddenRelation l) ]

                else
                    [ KLink.view [ KLink.settings ctx.settings ] (KLink.internal ("/issues/" ++ link.otherKey)) link.otherKey
                    , Text.text link.otherTitle
                    , Badge.status
                        (if link.otherDone then
                            Theme.Success

                         else
                            Theme.Neutral
                        )
                        (statusNameOf detail link.otherStatus)
                    ]
               )
            ++ (if editable && removable link then
                    [ Button.view
                        [ Button.id (removeId link.id)
                        , Button.small
                        , Button.disabled model.linkBusy
                        , Button.onClick (RemoveLink link.id)
                        , Button.settings ctx.settings
                        ]
                        (D.removeRelation l)
                    ]

                else
                    []
               )
        )


{-| The children of an epic with the progress by points; other issues have none.
-}
childrenCard : Context -> Model -> IssueDetail -> Html Msg
childrenCard ctx model detail =
    let
        l =
            Settings.locale ctx.settings

        children =
            detail.children

        isDone c =
            c.statusCategory == "done"

        totalPoints =
            List.sum (List.map .estimate children)

        donePoints =
            List.sum (List.map .estimate (List.filter isDone children))

        doneCount =
            List.length (List.filter isDone children)
    in
    if detail.issue.issueType == "epic" then
        Card.view [ Card.title (Copy.children l), Card.id "issue-children-card" ]
            [ if List.isEmpty children then
                Text.muted (Copy.noChildren l)

              else
                Layout.stack [ Layout.gap 3 ]
                    [ Progress.view
                        [ Progress.outOf donePoints (max 1 totalPoints)
                        , Progress.ariaLabel (D.progressLabel l)
                        , Progress.label (D.epicProgress l donePoints totalPoints doneCount (List.length children))
                        , Progress.settings ctx.settings
                        ]
                    , Table.view ChildTableMsg
                        [ Table.rowId Ids.int .id
                        , Table.rowLabel .key
                        , Table.ariaLabel (Copy.children l)
                        , Table.remote (Remote.Loaded children)
                        , Table.columns
                            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110, Table.cell (\c -> KLink.view [ KLink.settings ctx.settings ] (KLink.internal ("/issues/" ++ c.key)) c.key) ]
                            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 200 ]
                            , Table.custom (Table.columnId "status") (Copy.status l) Ui.statusBadge [ Table.width 130 ]
                            , Table.maybeInt (Table.columnId "estimate") (Copy.estimate l) Api.pointsOf [ Table.width 100, Table.alignRight ]
                            ]
                        , Table.settings ctx.settings
                        ]
                        model.childTable
                    ]
            ]

    else
        Html.text ""
