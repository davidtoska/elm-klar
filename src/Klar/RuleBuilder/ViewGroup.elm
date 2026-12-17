module Klar.RuleBuilder.ViewGroup exposing (viewGroup)

{-| The tree: groups, their heads and menus, conditions and the add buttons.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Menu as Menu
import Klar.Rule as Rule exposing (Combinator(..), Condition, Field, Group, Rule(..))
import Klar.RuleBuilder.DomIds exposing (addGroupDomId, addRuleDomId, bodyDomId, menuDomId, nodeDomId, toggleDomId)
import Klar.RuleBuilder.Editor as Editor
import Klar.RuleBuilder.Support as Support
import Klar.RuleBuilder.Texts exposing (Texts)
import Klar.RuleBuilder.Tree exposing (hasComplete, subtreeIds)
import Klar.RuleBuilder.Types exposing (Action(..), Ctx, Position)
import Klar.SegmentedControl as SegmentedControl
import Klar.Theme exposing (Size(..), Tone(..))
import Set exposing (Set)


viewGroup : Ctx row msg -> Int -> Maybe Position -> Group -> Html msg
viewGroup ctx depth position group =
    let
        prefix =
            ctx.state.id

        collapsed =
            Set.member group.id ctx.state.collapsed

        invalid =
            Dict.member group.id ctx.issues
    in
    Html.div
        [ Internal.cls
            [ "klar-rules__group"
            , if depth == 0 then
                "klar-rules__group--root"

              else
                "klar-rules__group--nested"
            , if modBy 2 depth == 1 then
                "klar-rules__group--odd"

              else
                ""
            , if invalid then
                "klar-rules__group--invalid"

              else
                ""
            , if group.negated then
                "klar-rules__group--negated"

              else
                ""
            , if collapsed then
                "klar-rules__group--collapsed"

              else
                ""
            ]
        , Attr.id (nodeDomId prefix group.id)
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (groupName ctx.texts depth position group)
        ]
        [ viewHead ctx depth position group collapsed
        , if collapsed then
            Html.text ""

          else
            viewBody ctx depth group
        ]


groupName : Texts -> Int -> Maybe Position -> Group -> String
groupName t depth position group =
    let
        how =
            (if group.negated then
                t.not ++ " "

             else
                ""
            )
                ++ (case group.combinator of
                        All ->
                            t.all

                        Any ->
                            t.any
                   )
                ++ " "
                ++ t.ofTheFollowing
    in
    case position of
        Just pos ->
            t.groupN (pos.index + 1) ++ ": " ++ String.toLower how

        Nothing ->
            if depth == 0 then
                how

            else
                t.groupN 1 ++ ": " ++ String.toLower how


viewHead : Ctx row msg -> Int -> Maybe Position -> Group -> Bool -> Html msg
viewHead ctx depth position group collapsed =
    let
        t =
            ctx.texts

        prefix =
            ctx.state.id

        count =
            Rule.conditionCount (GroupRule group)

        hiddenIssues =
            if collapsed then
                subtreeIds (GroupRule group)
                    |> List.filter (\id -> Dict.member id ctx.issues)
                    |> List.length

            else
                0

        peek =
            if hasComplete ctx.config.fields (GroupRule group) then
                Rule.describe ctx.config.locale ctx.config.fields (GroupRule { group | negated = False })

            else
                t.noComplete
    in
    Html.div [ Internal.cls [ "klar-rules__head" ] ]
        [ Button.iconOnly
            [ Button.ghost
            , Button.small
            , Button.id (toggleDomId prefix group.id)
            , Button.expanded (not collapsed)

            -- the body is not in the page while the group is collapsed
            , Button.htmlAttrs [ Internal.attrIf (not collapsed) (Attr.attribute "aria-controls" (bodyDomId prefix group.id)) ]
            , Button.onClick (ctx.toMsg (CollapseToggled group.id))
            ]
            (if collapsed then
                Icon.chevronRight

             else
                Icon.chevronDown
            )
            (if collapsed then
                t.expand

             else
                t.collapse
            )
        , viewCombinator ctx group
        , Html.span [ Internal.cls [ "klar-rules__phrase" ] ] [ Html.text t.ofTheFollowing ]
        , -- without negation a group that is negated anyway (setRule, an import)
          -- keeps its box, so the user can see it and take the negation away
          if ctx.config.negation || group.negated then
            Html.span [ Internal.cls [ "klar-rules__negate" ] ]
                [ Checkbox.view
                    [ Checkbox.label t.not
                    , Checkbox.ariaLabel
                        (if depth == 0 then
                            t.negateRule

                         else
                            t.negateGroup
                        )
                    , Checkbox.checked group.negated
                    , Checkbox.onCheck
                        (\_ ->
                            ctx.toMsg
                                (NegationToggled group.id
                                    (if ctx.config.negation then
                                        Nothing

                                     else
                                        -- unchecking removes the box: focus goes to the switch before it
                                        -- (SegmentedControl puts this id on the chosen radio)
                                        Just (nodeDomId prefix group.id ++ "-combinator")
                                    )
                                )
                        )
                    , Checkbox.id (nodeDomId prefix group.id ++ "-not")
                    ]
                ]

          else
            Html.text ""
        , if collapsed then
            Html.span [ Internal.cls [ "klar-rules__peek", "klar-truncate" ], Attr.title peek ] [ Html.text peek ]

          else
            Html.text ""
        , Html.span [ Internal.cls [ "klar-rules__head-end" ] ]
            [ if hiddenIssues > 0 then
                Badge.view [ Badge.tone Danger, Badge.size Small ] (t.issues hiddenIssues)

              else
                Html.text ""
            , Html.span [ Internal.cls [ "klar-rules__count", "klar-tabular" ] ] [ Html.text (t.conditions count) ]
            , case position of
                Just pos ->
                    viewGroupMenu ctx group pos

                Nothing ->
                    Html.text ""
            ]
        ]


viewCombinator : Ctx row msg -> Group -> Html msg
viewCombinator ctx group =
    let
        t =
            ctx.texts
    in
    Html.span [ Internal.cls [ "klar-rules__combinator" ] ]
        [ SegmentedControl.view
            [ SegmentedControl.id (nodeDomId ctx.state.id group.id ++ "-combinator")
            , SegmentedControl.label t.combine
            , SegmentedControl.labelHidden
            , SegmentedControl.size Small
            , SegmentedControl.options
                [ SegmentedControl.option All t.all
                , SegmentedControl.option Any t.any
                ]
            , SegmentedControl.selected group.combinator
            , SegmentedControl.onChange (CombinatorPicked group.id >> ctx.toMsg)
            ]
        ]


viewGroupMenu : Ctx row msg -> Group -> Position -> Html msg
viewGroupMenu ctx group position =
    let
        t =
            ctx.texts

        menu =
            Dict.get group.id ctx.state.menus
                |> Maybe.withDefault (Menu.init (menuDomId ctx.state.id group.id))

        disabledIf condition item =
            if condition then
                Menu.disabledItem item

            else
                item
    in
    Menu.view (\inner -> ctx.toMsg (MenuMsg group.id inner))
        [ Menu.kebab t.groupActions
        , Menu.alignEnd
        , Menu.trigger [ Button.small ]
        , Menu.items
            [ Menu.item t.moveGroupUp (ctx.toMsg (Moved group.id -1))
                |> Menu.withIcon Icon.arrowUp
                |> disabledIf (position.index == 0)
            , Menu.item t.moveGroupDown (ctx.toMsg (Moved group.id 1))
                |> Menu.withIcon Icon.arrowDown
                |> disabledIf (position.index >= position.count - 1)
            , Menu.item t.duplicateGroup (ctx.toMsg (Duplicated group.id))
                |> Menu.withIcon Icon.copy
            , Menu.separator
            , Menu.item t.removeGroup (ctx.toMsg (Removed group.id))
                |> Menu.withIcon Icon.trash
                |> Menu.danger
            ]
        ]
        menu


viewBody : Ctx row msg -> Int -> Group -> Html msg
viewBody ctx depth group =
    let
        count =
            List.length group.children

        children =
            List.indexedMap
                (\index child ->
                    ( String.fromInt (Rule.idOf child)
                    , viewChild ctx depth group { index = index, count = count } child
                    )
                )
                group.children
    in
    Html.div [ Internal.cls [ "klar-rules__body" ], Attr.id (bodyDomId ctx.state.id group.id) ]
        [ Keyed.ul [ Internal.cls [ "klar-rules__children" ] ]
            (children ++ [ ( "add", viewAddLine ctx depth group ) ])
        ]


viewChild : Ctx row msg -> Int -> Group -> Position -> Rule -> Html msg
viewChild ctx depth parent position child =
    Html.li
        [ Internal.cls
            [ "klar-rules__child"
            , case child of
                GroupRule _ ->
                    "klar-rules__child--group"

                ConditionRule _ ->
                    "klar-rules__child--condition"
            ]
        ]
        [ if position.index > 0 then
            Html.span [ Internal.cls [ "klar-rules__joiner" ] ]
                [ Html.text
                    (case parent.combinator of
                        All ->
                            ctx.texts.and

                        Any ->
                            ctx.texts.or
                    )
                ]

          else
            Html.text ""
        , case child of
            GroupRule group ->
                viewGroup ctx (depth + 1) (Just position) group

            ConditionRule condition ->
                viewCondition ctx position condition
        ]


viewCondition : Ctx row msg -> Position -> Condition -> Html msg
viewCondition ctx position condition =
    let
        t =
            ctx.texts

        base =
            nodeDomId ctx.state.id condition.id

        issue =
            Dict.get condition.id ctx.issues

        editorSettings =
            { toMsg = ctx.toMsg << EditorMsg
            , fields = ctx.config.fields
            , locale = ctx.config.locale
            , controls = ctx.state.controls
            , issue = issue
            , layout = Editor.Inline
            , appSettings = ctx.config.settings
            , onEnter = Nothing
            , number = Just (position.index + 1)
            }

        action suffix icon text disabled msg =
            Button.iconOnly
                [ Button.ghost
                , Button.small
                , Button.id (base ++ suffix)
                , Button.disabled disabled
                , Button.onClick (ctx.toMsg msg)
                ]
                icon
                text
    in
    Html.div
        [ Internal.cls
            [ "klar-rules__condition"
            , if issue /= Nothing then
                "klar-rules__condition--invalid"

              else
                ""
            ]
        , Attr.id base
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (t.ruleOf (position.index + 1) position.count)
        ]
        [ Html.div [ Internal.cls [ "klar-rules__editor" ] ]
            [ Editor.viewField editorSettings condition
            , Editor.viewOperator editorSettings condition
            , Editor.viewValues editorSettings condition
            ]
        , Html.div [ Internal.cls [ "klar-rules__actions" ] ]
            [ action "-up" Icon.arrowUp t.moveUp (position.index == 0) (Moved condition.id -1)
            , action "-down" Icon.arrowDown t.moveDown (position.index >= position.count - 1) (Moved condition.id 1)
            , action "-dup" Icon.copy t.duplicate False (Duplicated condition.id)
            , action "-remove" Icon.close t.remove False (Removed condition.id)
            ]
        , case issue of
            Just message ->
                -- the pickers carry the same text for screen readers (aria-describedby);
                -- this visible line stays out of the accessibility tree
                Html.p [ Internal.cls [ "klar-rules__issue" ], Attr.attribute "aria-hidden" "true" ]
                    [ Icon.sized Icon.Small Icon.errorCircle
                    , Html.span [] [ Html.text message ]
                    ]

            Nothing ->
                Html.text ""
        ]


viewAddLine : Ctx row msg -> Int -> Group -> Html msg
viewAddLine ctx depth group =
    let
        t =
            ctx.texts

        prefix =
            ctx.state.id

        first =
            ctx.config.fields |> List.head |> Maybe.map (\field -> ( Rule.fieldId field, Support.infoOf field ))

        isEmpty =
            List.isEmpty group.children
    in
    Html.li [ Internal.cls [ "klar-rules__child", "klar-rules__child--add" ] ]
        [ Html.div [ Internal.cls [ "klar-rules__add" ] ]
            [ Button.view
                [ Button.ghost
                , Button.small
                , Button.icon Icon.plus
                , Button.id (addRuleDomId prefix group.id)
                , Button.ariaLabel t.addRuleLong
                , Button.onClick (ctx.toMsg (ConditionAdded group.id first))
                ]
                t.addRule
            , if depth + 1 < ctx.config.maxDepth then
                Button.view
                    [ Button.ghost
                    , Button.small
                    , Button.icon Icon.plus
                    , Button.id (addGroupDomId prefix group.id)
                    , Button.ariaLabel t.addGroupLong
                    , Button.onClick (ctx.toMsg (GroupAdded group.id first))
                    ]
                    t.addGroup

              else
                Html.text ""
            , case Dict.get group.id ctx.issues of
                Just message ->
                    Html.span [ Internal.cls [ "klar-rules__issue", "klar-rules__issue--inline" ] ]
                        [ Icon.sized Icon.Small Icon.errorCircle
                        , Html.span [] [ Html.text message ]
                        ]

                Nothing ->
                    if isEmpty then
                        Html.span [ Internal.cls [ "klar-rules__empty" ] ]
                            [ Html.text
                                (if depth == 0 then
                                    t.rootEmpty

                                 else
                                    t.groupEmpty
                                )
                            ]

                    else
                        Html.text ""
            ]
        ]
