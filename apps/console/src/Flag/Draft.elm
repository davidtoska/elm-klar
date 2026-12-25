module Flag.Draft exposing (Draft, RuleDraft, Serve(..), Target(..), encodeDraft, mapRule, serveAt, serveOfApi, serveProblem, serveToApi, setServe, settledText, splitsOk)

{-| The draft of a flag environment as plain data (S14): the off variation, the ordered rules (a local
key that stays with the rule, the server id, a name, the conditions, what it serves) and the default
rule; and the draft as the server reads it, with every rule settled.
-}

import Api.Flags as Flags
import Json.Encode as Encode
import Klar.Rule as Rule
import Split


type Serve
    = One String
    | Rollout (List Split.Weight)


type alias RuleDraft =
    { key : Int, id : Int, name : String, rule : Rule.Rule, serve : Serve }


type alias Draft =
    { offVariation : String, fallthrough : Serve, rules : List RuleDraft }


{-| Where a serve editor is: the fallthrough or the rule with this key.
-}
type Target
    = Fallthrough
    | OfRule Int


{-| Edits that become one undo step while they last (typing a name, dragging a slider).
-}
serveOfApi : Flags.Serve -> Serve
serveOfApi serve =
    case serve.variation of
        Just v ->
            One v

        Nothing ->
            Rollout serve.rollout


serveToApi : Serve -> Flags.Serve
serveToApi serve =
    case serve of
        One v ->
            { variation = Just v, rollout = [] }

        Rollout weights ->
            { variation = Nothing, rollout = weights }


serveProblem : Serve -> Maybe Split.Problem
serveProblem serve =
    case serve of
        One _ ->
            Nothing

        Rollout weights ->
            Split.problem weights


splitsOk : Draft -> Bool
splitsOk draft =
    List.all (\s -> serveProblem s == Nothing) (draft.fallthrough :: List.map .serve draft.rules)


encodeServe : Serve -> Encode.Value
encodeServe serve =
    case serve of
        One v ->
            Encode.object [ ( "variation", Encode.string v ) ]

        Rollout weights ->
            Encode.object
                [ ( "rollout"
                  , Encode.list (\w -> Encode.object [ ( "variation", Encode.string w.variation ), ( "weight", Encode.int w.weight ) ]) weights
                  )
                ]


settledText : List (Rule.Field ()) -> Rule.Rule -> String
settledText fields rule =
    Encode.encode 0 (Rule.encode (Rule.settled fields rule))


{-| The draft as the server reads it: each rule settled (only complete conditions), in order.
-}
encodeDraft : List (Rule.Field ()) -> Draft -> List ( String, Encode.Value )
encodeDraft fields draft =
    [ ( "offVariation", Encode.string draft.offVariation )
    , ( "fallthrough", encodeServe draft.fallthrough )
    , ( "rules"
      , Encode.list
            (\r ->
                Encode.object
                    [ ( "id", Encode.int r.id )
                    , ( "name", Encode.string r.name )
                    , ( "rule", Rule.encode (Rule.settled fields r.rule) )
                    , ( "serve", encodeServe r.serve )
                    ]
            )
            draft.rules
      )
    ]


mapRule : Int -> (RuleDraft -> RuleDraft) -> Draft -> Draft
mapRule key f draft =
    { draft
        | rules =
            List.map
                (\r ->
                    if r.key == key then
                        f r

                    else
                        r
                )
                draft.rules
    }


setServe : Target -> Serve -> Draft -> Draft
setServe target serve draft =
    case target of
        Fallthrough ->
            { draft | fallthrough = serve }

        OfRule key ->
            mapRule key (\r -> { r | serve = serve }) draft


serveAt : Target -> Draft -> Serve
serveAt target draft =
    case target of
        Fallthrough ->
            draft.fallthrough

        OfRule key ->
            draft.rules |> List.filter (\r -> r.key == key) |> List.head |> Maybe.map .serve |> Maybe.withDefault (One draft.offVariation)
