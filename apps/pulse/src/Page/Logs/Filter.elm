module Page.Logs.Filter exposing (addCondition, exclude, fields, has, levelTone, toggle)

{-| What the log list's filter bar offers (screen 7) and the helpers that edit its rule: the fields, the
tone of a level badge, and "add one condition to what is there" for the row menu's quick filters.
-}

import Api.Logs exposing (Line)
import Copy.Logs as Copy
import Copy.Tail as Tail
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.Theme as Theme


addCondition : Rule.Rule -> Rule.Rule -> Rule.Rule
addCondition current extra =
    if Rule.isEmpty current then
        extra

    else
        case current of
            Rule.GroupRule group ->
                if group.combinator == Rule.All && not group.negated then
                    -- beside the others, so each is a chip of its own
                    Rule.allOf (group.children ++ [ extra ])

                else
                    Rule.allOf [ current, extra ]

            Rule.ConditionRule _ ->
                Rule.allOf [ current, extra ]


{-| Only this value of the field, whatever the filter said about it; the same value again takes it away.
-}
toggle : String -> String -> Rule.Rule -> Rule.Rule
toggle field value rule =
    Rule.setConditionOn field
        (if has field value rule then
            Nothing

         else
            Just (Rule.is field value)
        )
        rule


{-| Lines with this value are left out. "Only" on the same value goes away, since nothing could match both.
-}
exclude : String -> String -> Rule.Rule -> Rule.Rule
exclude field value rule =
    let
        rest =
            if has field value rule then
                Rule.setConditionOn field Nothing rule

            else
                rule
    in
    addCondition rest (Rule.when field Rule.IsNot [ value ])


{-| Whether the filter keeps only this value: setting it once more changes nothing.
-}
has : String -> String -> Rule.Rule -> Bool
has field value rule =
    not (Rule.isEmpty rule) && Rule.setConditionOn field (Just (Rule.is field value)) rule == rule


{-| The services are those of the page context. The patterns are known when the server has named some: their numbers and texts.
-}
fields : Locale -> List { key : String, name : String } -> List ( String, String ) -> List (Rule.Field Line)
fields l services patterns =
    [ Rule.choiceField "service" (Copy.filterService l) (List.map (\s -> { value = s.key, label = s.name }) services) .serviceKey
        |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.choiceField "level"
        (Copy.filterLevel l)
        (List.map (\v -> { value = v, label = v }) [ "debug", "info", "warn", "error", "fatal" ])
        .level
        |> Rule.withOperators [ Rule.Is, Rule.IsNot, Rule.IsAnyOf ]
    , Rule.textField "host" (Copy.filterHost l) .host |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
    , Rule.numberField "status" (Copy.filterStatus l) (.status >> Maybe.map toFloat)
    , Rule.numberField "duration" (Copy.filterDuration l) (\_ -> Nothing)
    , Rule.numberField "trace" (Copy.filterTrace l) (.trace >> Maybe.map toFloat)
    , Rule.choiceField "pattern" (Tail.columnPattern l) (List.map (\( value, label ) -> { value = value, label = label }) patterns) (\_ -> "")
        |> Rule.withOperators [ Rule.Is, Rule.IsNot ]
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
