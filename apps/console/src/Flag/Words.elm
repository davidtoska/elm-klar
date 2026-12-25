module Flag.Words exposing (Rule, Snapshot, diff, encodedDiff, ofEnv)

{-| Two states of a flag environment compared in words (the history, the comparison of the
environments and the conflict box): "Everyone else gets: On 25 %, Off 75 %" to "On 50 %, Off 50 %",
with the rules by their number and name and their conditions as the rule builder reads them.
-}

import Api.Flags as Flags
import Copy.FlagWords as Texts
import Dict
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Diff as Diff
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Rule as Rule


type alias Rule =
    { id : Int, name : String, rule : Rule.Rule, serve : Flags.Serve }


{-| What a version of an environment holds. A rule that is not saved yet has the id 0.
-}
type alias Snapshot =
    { enabled : Bool, offVariation : String, fallthrough : Flags.Serve, rules : List Rule }


ofEnv : Flags.Env -> Snapshot
ofEnv env =
    { enabled = env.enabled
    , offVariation = env.offVariation
    , fallthrough = env.fallthrough
    , rules = List.map (\r -> { id = r.id, name = r.name, rule = r.rule, serve = r.serve }) env.rules
    }


snapshotDecoder : Decoder Snapshot
snapshotDecoder =
    Decode.map4 Snapshot
        (Decode.field "enabled" Decode.bool)
        (Decode.field "offVariation" Decode.string)
        (Decode.field "fallthrough" Flags.serveDecoder)
        (Decode.field "rules"
            (Decode.list
                (Decode.map4 Rule
                    (Decode.field "id" Decode.int)
                    (Decode.field "name" Decode.string)
                    (Decode.field "rule" Rule.decoder)
                    (Decode.field "serve" Flags.serveDecoder)
                )
            )
        )


type alias Words =
    { locale : Locale, fields : List (Rule.Field ()), variations : List Flags.Variation }


{-| The difference between two stored versions; the first has none before it. A version that cannot be
read as an environment is compared as the data it is.
-}
encodedDiff : Words -> Maybe Decode.Value -> Decode.Value -> Diff.Diff
encodedDiff words before after =
    let
        read =
            Decode.decodeValue snapshotDecoder
    in
    case ( Maybe.map read before, read after ) of
        ( Nothing, Ok new ) ->
            diff words Nothing new

        ( Just (Ok old), Ok new ) ->
            diff words (Just old) new

        _ ->
            Diff.json [] (Maybe.withDefault (Encode.object []) before) after


diff : Words -> Maybe Snapshot -> Snapshot -> Diff.Diff
diff words before after =
    let
        locale =
            words.locale

        field label read =
            { label = label, before = Maybe.map read before, after = Just (read after) }

        old =
            before |> Maybe.map (.rules >> keyed) |> Maybe.withDefault []

        new =
            keyed after.rules

        ( oldRules, newRules ) =
            ( Dict.fromList old, Dict.fromList new )

        keys =
            List.map Tuple.first new ++ (List.map Tuple.first old |> List.filter (\key -> not (Dict.member key newRules)))

        kept from other =
            List.map Tuple.first from |> List.filter (\key -> Dict.member key other)
    in
    Diff.fields
        ([ field (Texts.state locale) (.enabled >> Texts.onOff locale)
         , field (Texts.whenOff locale) (.offVariation >> variationName words)
         , field (Texts.everyoneElse locale) (.fallthrough >> serveText words)
         ]
            ++ List.concatMap (\key -> ruleFields words (Dict.get key oldRules) (Dict.get key newRules)) keys
            ++ (if kept old newRules == kept new oldRules then
                    []

                else
                    [ { label = Texts.ruleOrder locale, before = Just (order old), after = Just (order new) } ]
               )
        )


type alias Numbered =
    { number : Int, rule : Rule }


{-| The rules by what identifies them: the server's id, or for a new rule its place.
-}
keyed : List Rule -> List ( Int, Numbered )
keyed rules =
    List.indexedMap
        (\index rule ->
            ( if rule.id > 0 then
                rule.id

              else
                -1 - index
            , { number = index + 1, rule = rule }
            )
        )
        rules


order : List ( Int, Numbered ) -> String
order rules =
    rules
        |> List.map
            (\( _, numbered ) ->
                if String.isEmpty numbered.rule.name then
                    String.fromInt numbered.number

                else
                    numbered.rule.name
            )
        |> String.join ", "


ruleFields : Words -> Maybe Numbered -> Maybe Numbered -> List { label : String, before : Maybe String, after : Maybe String }
ruleFields words before after =
    let
        locale =
            words.locale

        number =
            List.filterMap identity [ after, before ] |> List.head |> Maybe.map .number |> Maybe.withDefault 0

        field label read =
            { label = Texts.ruleField locale number label
            , before = Maybe.map (.rule >> read) before
            , after = Maybe.map (.rule >> read) after
            }
    in
    [ { label = Texts.ruleField locale number (Texts.name locale)
      , before = Maybe.andThen (.rule >> named) before
      , after = Maybe.andThen (.rule >> named) after
      }
    , field (Texts.appliesTo locale) (.rule >> conditions words)
    , field (Texts.gets locale) (.serve >> serveText words)
    ]


{-| A rule without a name says nothing about it.
-}
named : Rule -> Maybe String
named rule =
    if String.isEmpty rule.name then
        Nothing

    else
        Just rule.name


conditions : Words -> Rule.Rule -> String
conditions words rule =
    if Rule.isEmpty rule then
        Texts.everyTenant words.locale

    else
        Rule.describe words.locale words.fields rule


variationName : Words -> String -> String
variationName words key =
    words.variations |> List.filter (\v -> v.key == key) |> List.head |> Maybe.map .name |> Maybe.withDefault key


serveText : Words -> Flags.Serve -> String
serveText words serve =
    case serve.variation of
        Just key ->
            variationName words key

        Nothing ->
            serve.rollout
                |> List.map (\w -> variationName words w.variation ++ " " ++ Format.int words.locale w.weight ++ " %")
                |> String.join ", "
