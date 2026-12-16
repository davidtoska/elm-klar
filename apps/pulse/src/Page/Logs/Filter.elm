module Page.Logs.Filter exposing (addCondition, fields, levelTone)

{-| What the log list's filter bar offers (screen 7) and the helpers that edit its rule: the fields, the
tone of a level badge, and "add one condition to what is there" for the row menu's quick filters.
-}

import Api.Logs exposing (Line)
import Copy.Logs as Copy
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.Theme as Theme


addCondition : Rule.Rule -> Rule.Rule -> Rule.Rule
addCondition current extra =
    if Rule.isEmpty current then
        extra

    else
        Rule.allOf [ current, extra ]


fields : Locale -> List (Rule.Field Line)
fields l =
    [ Rule.textField "service" (Copy.filterService l) .serviceKey |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.choiceField "level"
        (Copy.filterLevel l)
        (List.map (\v -> { value = v, label = v }) [ "debug", "info", "warn", "error", "fatal" ])
        .level
        |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf ]
    , Rule.textField "host" (Copy.filterHost l) .host |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.numberField "status" (Copy.filterStatus l) (.status >> Maybe.map toFloat)
    , Rule.numberField "duration" (Copy.filterDuration l) (\_ -> Nothing)
    ]


levelTone : String -> Theme.Tone
levelTone level =
    case level of
        "error" ->
            Theme.Danger

        "fatal" ->
            Theme.Danger

        "warn" ->
            Theme.Warning

        _ ->
            Theme.Neutral
