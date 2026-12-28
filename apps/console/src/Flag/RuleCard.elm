module Flag.RuleCard exposing (overlays, view)

{-| The targeting editor on screen (S14): the master switch, the rules as cards in a `Sortable` list
(each a name, a `RuleBuilder` with the server's match count, and what it serves), the default rule,
the off variation, and the save bar with what the change does to exposure, the comment, undo and
redo. A stale save shows the conflict: the other person's comment and how the draft differs, in words.

The shape follows the targeting editors of LaunchDarkly and Unleash: rules read top to bottom as
"if … serve …", the default rule closes the list, the switch is apart from the draft, and the save
bar says who is affected before anything is written.

-}

import Api
import Context exposing (Context)
import Copy.FlagEditor as Texts
import Copy.Rollouts as RolloutTexts
import Dict
import Flag.Draft as Draft exposing (Serve(..), Target(..))
import Flag.Editor as Editor exposing (Model, Msg(..))
import Flag.Words as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Diff as Diff
import Klar.History as History
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Slider as Slider
import Klar.Sortable as Sortable
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Split


type Mode
    = Fixed String
    | Percent


variationName : Model -> String -> String
variationName model key =
    model.variations |> List.filter (\v -> v.key == key) |> List.head |> Maybe.map .name |> Maybe.withDefault key


serveEditor : Context -> Model -> { id : String, target : Target, serve : Serve } -> Html Msg
serveEditor context model config =
    let
        locale =
            Settings.locale context.settings

        keys =
            List.map .key model.variations

        mode =
            case config.serve of
                One v ->
                    Fixed v

                Rollout _ ->
                    Percent

        choose m =
            case m of
                Fixed v ->
                    ServeChanged config.target (One v)

                Percent ->
                    case config.serve of
                        Rollout _ ->
                            ServeChanged config.target config.serve

                        One _ ->
                            ServeChanged config.target
                                (Rollout
                                    (case keys of
                                        [ first, second ] ->
                                            Split.twoWay first second 50

                                        _ ->
                                            Split.even keys
                                    )
                                )
    in
    Layout.stack [ Layout.gap 2 ]
        (SegmentedControl.view
            [ SegmentedControl.label (Texts.serveLabel locale)
            , SegmentedControl.id config.id
            , SegmentedControl.options (List.map (\v -> SegmentedControl.option (Fixed v.key) v.name) model.variations ++ [ SegmentedControl.option Percent (Texts.percentOption locale) ])
            , SegmentedControl.selected mode
            , SegmentedControl.onChange choose
            , SegmentedControl.settings context.settings
            ]
            :: (case config.serve of
                    One _ ->
                        []

                    Rollout weights ->
                        splitEditor context model config weights
               )
        )


splitEditor : Context -> Model -> { id : String, target : Target, serve : Serve } -> List Split.Weight -> List (Html Msg)
splitEditor context model config weights =
    let
        locale =
            Settings.locale context.settings

        sliders =
            -- two variations: one slider, the other takes the rest; more: one slider each, with the sum rule
            if List.length weights == 2 then
                List.take 1 weights

            else
                weights

        problem =
            Split.problem weights |> Maybe.map (Texts.splitProblem locale)
    in
    List.map
        (\w ->
            Slider.view
                [ Slider.label (Texts.shareLabel locale (variationName model w.variation))
                , Slider.id (config.id ++ "-" ++ w.variation)
                , Slider.min 0
                , Slider.max 100
                , Slider.step 1
                , Slider.value (toFloat w.weight)
                , Slider.onInput (\x -> WeightInput config.target w.variation (round x))
                , Slider.onCommit (\_ -> WeightCommit)
                , Slider.unit "%"
                , Slider.marks [ ( 0, "0 %" ), ( 50, "50 %" ), ( 100, "100 %" ) ]
                , Slider.errorMaybe problem
                , Slider.settings context.settings
                ]
        )
        sliders
        ++ [ Layout.stack [ Layout.gap 1 ]
                (List.indexedMap
                    (\i w ->
                        Progress.view
                            [ Progress.label (variationName model w.variation)
                            , Progress.value (toFloat w.weight)
                            , Progress.showValue
                            , Progress.tone
                                (if i == 0 then
                                    Theme.Success

                                 else
                                    Theme.Neutral
                                )
                            , Progress.settings context.settings
                            ]
                    )
                    weights
                )
           ]


ruleCard : Context -> Model -> Int -> Draft.RuleDraft -> Html Msg
ruleCard context model index rule =
    let
        locale =
            Settings.locale context.settings

        id =
            Editor.builderId model.env rule.key

        number =
            index + 1
    in
    Card.view
        [ Card.title (Texts.ruleItem locale number rule.name)
        , Card.headingLevel 3
        , Card.id (id ++ "-card")
        , Card.actions
            [ Button.view
                [ Button.ghost
                , Button.small
                , Button.danger
                , Button.id (id ++ "-remove")
                , Button.onClick (RemoveRule rule.key)
                , Button.settings context.settings
                ]
                (Texts.removeRule locale number)
            ]
        ]
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.label (Texts.ruleName locale number)
                , TextInput.id (id ++ "-name")
                , TextInput.value rule.name
                , TextInput.onInput (NameChanged rule.key)
                , TextInput.maxLength 80
                , TextInput.settings context.settings
                ]
            , case Dict.get rule.key model.builders of
                Just builder ->
                    RuleBuilder.view (BuilderMsg rule.key)
                        [ RuleBuilder.fields (Editor.fieldsOf context model)
                        , RuleBuilder.ariaLabel (Texts.builderLabel locale number)
                        , RuleBuilder.maxDepth 3
                        , RuleBuilder.matchCount (Dict.get rule.key model.counts |> Maybe.withDefault Remote.NotAsked)
                        , RuleBuilder.totalCount model.total
                        , RuleBuilder.onRetry (RetryCount rule.key)
                        , RuleBuilder.settings context.settings
                        ]
                        builder

                Nothing ->
                    Html.text ""
            , serveEditor context model { id = id ++ "-serve", target = OfRule rule.key, serve = rule.serve }
            ]
        ]


diffView : Context -> Model -> Html Msg
diffView context model =
    let
        locale =
            Settings.locale context.settings
    in
    case Remote.toMaybe model.diff of
        Just d ->
            Layout.stack [ Layout.gap 1 ]
                (Text.strong (Texts.diffLine locale { before = d.before, after = d.after, added = d.added, removed = d.removed })
                    :: (if d.removed > 0 then
                            [ Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings context.settings ] (Texts.diffRemoves locale d.removed) ]

                        else
                            []
                       )
                )

        Nothing ->
            if Remote.isLoading model.diff then
                Text.muted (Texts.diffChecking locale)

            else
                case model.diff of
                    Remote.Failed problem ->
                        Alert.view [ Alert.tone Theme.Danger, Alert.compact, Alert.settings context.settings ] (Remote.title locale problem)

                    _ ->
                        Html.text ""


saveBar : Context -> Model -> Html Msg
saveBar context model =
    let
        locale =
            Settings.locale context.settings

        commentError =
            if model.showProblems && Editor.needsComment model && String.length (String.trim model.comment) < 5 then
                Just (Texts.commentRequired locale)

            else
                Maybe.andThen (Api.fieldMessage "comment") model.failure
    in
    Card.view [ Card.title (Texts.unsaved locale), Card.headingLevel 3, Card.accent Theme.Info, Card.id ("flag-" ++ model.env ++ "-save-bar") ]
        [ Layout.stack [ Layout.gap 3 ]
            [ diffView context model
            , TextArea.view
                ([ TextArea.label (Texts.commentLabel locale)
                 , TextArea.id ("flag-" ++ model.env ++ "-comment")
                 , TextArea.value model.comment
                 , TextArea.onInput CommentChanged
                 , TextArea.onCtrlEnter Save
                 , TextArea.hint (Texts.commentHint locale (Editor.needsComment model))
                 , TextArea.errorMaybe commentError
                 , TextArea.rows 2
                 , TextArea.maxLength 500
                 , TextArea.settings context.settings
                 ]
                    ++ (if Editor.needsComment model then
                            [ TextArea.required ]

                        else
                            []
                       )
                )
            , Layout.row [ Layout.gap 2 ]
                [ Button.view
                    [ Button.primary
                    , Button.id ("flag-" ++ model.env ++ "-save")
                    , Button.onClick Save
                    , Button.loading model.saving
                    , Button.settings context.settings
                    ]
                    (Texts.save locale)
                , Button.view
                    [ Button.secondary
                    , Button.id ("flag-" ++ model.env ++ "-discard")
                    , Button.onClick Discard
                    , Button.disabled model.saving
                    , Button.settings context.settings
                    ]
                    (Texts.discard locale)
                , History.controls [ History.settings context.settings, History.showShortcuts ] { onUndo = Undo, onRedo = Redo } model.history
                ]
            ]
        ]


failureView : Context -> Model -> Html Msg
failureView context model =
    case model.failure of
        Just failure ->
            Alert.viewWith [ Alert.tone Theme.Danger, Alert.title (Texts.saveFailed (Settings.locale context.settings)), Alert.id ("flag-" ++ model.env ++ "-failure"), Alert.settings context.settings ]
                (case Dict.values (KlarApi.fields failure) of
                    [] ->
                        [ Text.paragraph (Api.message (Settings.locale context.settings) failure) ]

                    texts ->
                        List.map Text.paragraph texts
                )

        Nothing ->
            Html.text ""


conflictView : Context -> Model -> Html Msg
conflictView context model =
    let
        locale =
            Settings.locale context.settings

        fields =
            Editor.fieldsOf context model
    in
    case model.conflict of
        Just theirs ->
            let
                draft =
                    History.present model.history

                mine =
                    { enabled = model.enabled
                    , offVariation = draft.offVariation
                    , fallthrough = Draft.serveToApi draft.fallthrough
                    , rules = List.map (\r -> { id = r.id, name = r.name, rule = Rule.settled fields r.rule, serve = Draft.serveToApi r.serve }) draft.rules
                    }
            in
            Alert.viewWith
                [ Alert.tone Theme.Warning
                , Alert.title (Texts.conflictTitle locale)
                , Alert.id ("flag-" ++ model.env ++ "-conflict")
                , Alert.actions
                    [ Button.view [ Button.primary, Button.id ("flag-" ++ model.env ++ "-keep-mine"), Button.onClick KeepMine, Button.settings context.settings ] (Texts.keepMine locale)
                    , Button.view [ Button.secondary, Button.id ("flag-" ++ model.env ++ "-take-theirs"), Button.onClick TakeTheirs, Button.settings context.settings ] (Texts.takeTheirs locale)
                    ]
                , Alert.settings context.settings
                ]
                [ Text.paragraph (Texts.conflictWho locale { by = theirs.last.by, n = theirs.last.n, comment = theirs.last.comment })
                , Diff.viewStatic [ Diff.ariaLabel (Texts.conflictTitle locale), Diff.settings context.settings ]
                    (Words.diff { locale = locale, fields = fields, variations = model.variations } (Just (Words.ofEnv theirs)) mine)
                ]

        Nothing ->
            Html.text ""


view : Context -> Model -> Html Msg
view context model =
    let
        locale =
            Settings.locale context.settings

        draft =
            History.present model.history

        production =
            Editor.needsComment model
    in
    Layout.stack [ Layout.gap 4 ]
        [ Switch.view
            [ Switch.label (Texts.switchLabel locale model.env)
            , Switch.id ("flag-" ++ model.env ++ "-switch")
            , Switch.checked model.enabled
            , Switch.onCheck ToggleAsked
            , Switch.hint (Texts.switchHint locale production ++ " " ++ Texts.lastSaved locale { n = model.last.n, by = model.last.by, at = Settings.dateTime context.settings model.last.at, comment = model.last.comment })
            , Switch.settings context.settings
            ]
        , conflictView context model
        , failureView context model
        , Text.paragraph (Texts.editorIntro locale)
        , Card.view
            [ Card.title (Texts.rulesTitle locale)
            , Card.headingLevel 2
            , Card.actions
                [ Button.view
                    [ Button.secondary
                    , Button.id ("flag-" ++ model.env ++ "-add-rule")
                    , Button.onClick AddRule
                    , Button.disabled (List.length draft.rules >= 20)
                    , Button.settings context.settings
                    ]
                    (Texts.addRule locale)
                ]
            ]
            [ if List.isEmpty draft.rules then
                Text.muted (Texts.noRulesYet locale)

              else
                Sortable.view SortMsg
                    [ Sortable.ariaLabel (Texts.rulesListLabel locale), Sortable.moveButtons, Sortable.settings context.settings ]
                    model.sortable
                    (List.indexedMap (\i r -> Sortable.item Ids.int r.key (Texts.ruleItem locale (i + 1) r.name) (ruleCard context model i r)) draft.rules)
            ]
        , Card.view [ Card.title (Texts.fallthroughTitle locale), Card.headingLevel 2, Card.subtitle (Texts.fallthroughHint locale) ]
            [ case model.rollout of
                Just _ ->
                    Layout.stack [ Layout.gap 2 ]
                        [ Alert.view [ Alert.tone Theme.Info, Alert.id ("flag-" ++ model.env ++ "-managed"), Alert.settings context.settings ] (RolloutTexts.managedBy locale)
                        , Link.view [ Link.id ("flag-" ++ model.env ++ "-rollout-link"), Link.settings context.settings ] (Link.internal (Route.href Route.Rollouts)) (RolloutTexts.rolloutsTitle locale)
                        ]

                Nothing ->
                    serveEditor context model { id = "flag-" ++ model.env ++ "-fallthrough", target = Fallthrough, serve = draft.fallthrough }
            ]
        , SegmentedControl.view
            [ SegmentedControl.label (Texts.offLabel locale)
            , SegmentedControl.id ("flag-" ++ model.env ++ "-off")
            , SegmentedControl.hint (Texts.offHint locale)
            , SegmentedControl.options (List.map (\v -> SegmentedControl.option v.key v.name) model.variations)
            , SegmentedControl.selected draft.offVariation
            , SegmentedControl.onChange OffChanged
            , SegmentedControl.settings context.settings
            ]
        , if Editor.isDirty model then
            saveBar context model

          else
            Html.text ""
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings
    in
    [ ConfirmDialog.view ToggleMsg
        [ ConfirmDialog.body
            [ TextArea.view
                [ TextArea.label (Texts.commentLabel locale)
                , TextArea.id ("flag-" ++ model.env ++ "-switch-comment")
                , TextArea.value model.toggleComment
                , TextArea.onInput ToggleCommentChanged
                , TextArea.required
                , TextArea.hint (Texts.commentHint locale True)
                , TextArea.errorMaybe
                    (if model.toggleProblem then
                        Just (Texts.commentRequired locale)

                     else
                        Nothing
                    )
                , TextArea.rows 2
                , TextArea.settings context.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Texts.toggleConfirm locale model.toggleTo)
        , ConfirmDialog.tone
            (if model.toggleTo then
                Theme.Primary

             else
                Theme.Danger
            )
        , ConfirmDialog.onConfirm ToggleConfirm
        , ConfirmDialog.onCancel ToggleCancel
        , ConfirmDialog.settings context.settings
        ]
        model.toggle
        (Texts.toggleTitle locale model.toggleTo)
    ]
