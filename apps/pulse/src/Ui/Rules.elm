module Ui.Rules exposing (Names, conditionFields, describeCondition, describeScope, firstThreshold, noNames, scopeFields)

{-| The fields an alert rule may talk about (plan 5.3), named for the person: what a condition can
say about a metric and what a scope can say about a service. Both are what the server whitelists.
-}

import Api.Alerts exposing (RuleRow)
import Copy
import Copy.Alerts as Alerts
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)


conditionFields : Locale -> List (Rule.Field ())
conditionFields l =
    List.map
        (\metric ->
            Rule.numberField metric (Alerts.metricName l metric ++ unitOf metric) (\_ -> Nothing)
                |> Rule.withOperators [ Rule.LessThan, Rule.LessOrEqual, Rule.GreaterThan, Rule.GreaterOrEqual, Rule.Between ]
        )
        [ "error_rate", "latency_p50", "latency_p95", "requests", "cpu", "memory", "saturation", "burn_rate_1h", "burn_rate_6h" ]


{-| The unit a threshold is written in: a rule holds the bare number.
-}
unitOf : String -> String
unitOf metric =
    case metric of
        "latency_p50" ->
            " (ms)"

        "latency_p95" ->
            " (ms)"

        "requests" ->
            ""

        "burn_rate_1h" ->
            ""

        "burn_rate_6h" ->
            ""

        _ ->
            " (%)"


{-| What a scope is chosen from. The page context is one, so `scopeFields l ctx` offers every name the person can see.
-}
type alias Names names team service =
    { names
        | teams : List { team | key : String, name : String }
        , services : List { service | key : String, name : String }
        , tags : List String
    }


{-| For the declaration of a form, which is made before anything is known; the builder in the view gets the names.
-}
noNames : Names {} {} {}
noNames =
    { teams = [], services = [], tags = [] }


{-| The rule holds the keys, the person sees and chooses the names. The server refuses a key it does not know.
-}
scopeFields : Locale -> Names names team service -> List (Rule.Field ())
scopeFields l names =
    let
        sets =
            [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ]
    in
    [ Rule.choiceField "service" (Alerts.scopeFieldLabel l "service") (List.map (\s -> { value = s.key, label = s.name }) names.services) (\_ -> "")
        |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.choiceField "team" (Alerts.scopeFieldLabel l "team") (List.map (\t -> { value = t.key, label = t.name }) names.teams) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.choiceField "tier" (Alerts.scopeFieldLabel l "tier") (List.map (\n -> { value = String.fromInt n, label = Copy.tierName l n }) [ 1, 2, 3 ]) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.choiceField "kind" (Alerts.scopeFieldLabel l "kind") (List.map (\k -> { value = k, label = Copy.kindName l k }) [ "service", "datastore", "queue", "external" ]) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.choiceField "tag" (Alerts.scopeFieldLabel l "tag") (List.map (\t -> { value = t, label = t }) names.tags) (\_ -> "")
        |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    ]


describeCondition : Locale -> RuleRow -> String
describeCondition l row =
    Alerts.ruleSentence l
        (Rule.describe l (conditionFields l) row.condition)
        { agg = row.agg, windowMinutes = row.windowMinutes, forMinutes = row.forMinutes, recoverMinutes = row.recoverMinutes }


describeScope : Locale -> Names names team service -> Rule -> String
describeScope l names scope =
    Rule.describe l (scopeFields l names) scope


{-| The metric and number of the first condition of a rule that has one operand: what the chart draws as the threshold.
-}
firstThreshold : Rule -> Maybe ( String, Float )
firstThreshold rule =
    case rule of
        Rule.ConditionRule c ->
            List.head c.values |> Maybe.andThen Rule.parseNumber |> Maybe.map (\v -> ( c.field, v ))

        Rule.GroupRule g ->
            List.filterMap firstThreshold g.children |> List.head
