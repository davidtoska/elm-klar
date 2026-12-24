module Klar.RuleBuilder.Tree exposing (childrenOf, findNode, hasWords, indexOf, parentOf, rootGroup, subtreeIds)

{-| Looking things up in a rule tree.
-}

import Klar.Locale as Locale
import Klar.Rule as Rule exposing (Combinator(..), Field, Group, Rule(..))


findNode : Int -> Rule -> Maybe Rule
findNode id node =
    if Rule.idOf node == id then
        Just node

    else
        case node of
            GroupRule group ->
                List.foldl
                    (\child found ->
                        case found of
                            Just _ ->
                                found

                            Nothing ->
                                findNode id child
                    )
                    Nothing
                    group.children

            ConditionRule _ ->
                Nothing


parentOf : Int -> Rule -> Maybe Group
parentOf id node =
    case node of
        GroupRule group ->
            if List.any (\child -> Rule.idOf child == id) group.children then
                Just group

            else
                List.foldl
                    (\child found ->
                        case found of
                            Just _ ->
                                found

                            Nothing ->
                                parentOf id child
                    )
                    Nothing
                    group.children

        ConditionRule _ ->
            Nothing


indexOf : Int -> List Rule -> Int
indexOf id children =
    children
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, child ) -> Rule.idOf child == id)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0


childrenOf : Rule -> List Rule
childrenOf node =
    case node of
        GroupRule group ->
            group.children

        ConditionRule _ ->
            []


rootGroup : Rule -> Group
rootGroup node =
    case node of
        GroupRule group ->
            group

        ConditionRule condition ->
            { id = 0, combinator = All, negated = False, children = [ ConditionRule condition ] }


{-| Ids of every node below (and including) this one.
-}
subtreeIds : Rule -> List Int
subtreeIds node =
    case node of
        ConditionRule condition ->
            [ condition.id ]

        GroupRule group ->
            group.id :: List.concatMap subtreeIds group.children


{-| Whether `Rule.describe` has a condition to put into words: a complete one, or a
filled in one that the fields do not know. Otherwise it reads as the empty rule does.
-}
hasWords : List (Field row) -> Rule -> Bool
hasWords fieldList node =
    Rule.describe Locale.en fieldList node /= Rule.describe Locale.en fieldList Rule.emptyGroup
