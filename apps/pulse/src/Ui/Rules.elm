module Ui.Rules exposing (conditionFields, describeCondition, describeScope, firstThreshold, scopeFields)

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


scopeFields : Locale -> List { key : String, name : String } -> List (Rule.Field ())
scopeFields l teams =
    let
        sets =
            [ Rule.Is, Rule.IsNot, Rule.IsAnyOf, Rule.IsNoneOf ]
    in
    [ Rule.textField "service" (Alerts.scopeFieldLabel l "service") (\_ -> "") |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.choiceField "team" (Alerts.scopeFieldLabel l "team") (List.map (\t -> { value = t.key, label = t.name }) teams) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.choiceField "tier" (Alerts.scopeFieldLabel l "tier") (List.map (\n -> { value = String.fromInt n, label = Copy.tierName l n }) [ 1, 2, 3 ]) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.choiceField "kind" (Alerts.scopeFieldLabel l "kind") (List.map (\k -> { value = k, label = Copy.kindName l k }) [ "service", "datastore", "queue", "external" ]) (\_ -> "")
        |> Rule.withOperators sets
    , Rule.textField "tag" (Alerts.scopeFieldLabel l "tag") (\_ -> "") |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    ]


describeCondition : Locale -> RuleRow -> String
describeCondition l row =
    Alerts.ruleSentence l
        (Rule.describe l (conditionFields l) row.condition)
        { agg = row.agg, windowMinutes = row.windowMinutes, forMinutes = row.forMinutes, recoverMinutes = row.recoverMinutes }


describeScope : Locale -> List { key : String, name : String } -> Rule -> String
describeScope l teams scope =
    Rule.describe l (scopeFields l teams) scope


{-| The metric and number of the first condition of a rule that has one operand: what the chart draws as the threshold.
-}
firstThreshold : Rule -> Maybe ( String, Float )
firstThreshold rule =
    case rule of
        Rule.ConditionRule c ->
            List.head c.values |> Maybe.andThen Rule.parseNumber |> Maybe.map (\v -> ( c.field, v ))

        Rule.GroupRule g ->
            List.filterMap firstThreshold g.children |> List.head
