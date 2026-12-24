module PoliciesTest exposing (suite)

import Api.Policies as Policies
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Rule as Rule
import Set
import Test exposing (Test, describe, test)


{-| `ruleOperators` in server/policies.go.
-}
known : Set.Set String
known =
    Set.fromList [ "is", "isNot", "lt", "lte", "gt", "gte", "between", "notBetween", "anyOf", "noneOf", "empty", "notEmpty", "true", "false", "contains" ]


policies : Policies.Policies
policies =
    { items = [], roles = [], segments = [ "public" ], suppliers = [ { value = "s-1", label = "North" } ] }


suite : Test
suite =
    describe "The policy editor (H32)"
        [ test "it offers no operator the server does not know" <|
            \_ ->
                Policies.targets
                    |> List.concatMap (Policies.fields Locale.en policies)
                    |> List.concatMap (\f -> Rule.fieldOperators f |> List.map (\o -> Rule.when (Rule.fieldId f) o [ "1", "2" ]))
                    |> List.map (Rule.encode >> D.decodeValue (D.field "operator" D.string) >> Result.withDefault "no operator")
                    |> List.filter (\name -> not (Set.member name known))
                    |> Expect.equal []
        , test "a stored rule is a sentence in both languages" <|
            \_ ->
                let
                    stored =
                        """{"type":"group","combinator":"any","not":false,"children":[{"type":"condition","field":"discount","operator":"gt","values":["15"]},{"type":"condition","field":"underFloor","operator":"true","values":[]}]}"""

                    say locale =
                        D.decodeString Rule.decoder stored |> Result.map (Rule.describe locale (Policies.fields locale policies "quotation")) |> Result.withDefault "unreadable"
                in
                ( say Locale.en, say Locale.nb )
                    |> Expect.all
                        [ Tuple.first >> String.contains "Highest line discount in %" >> Expect.equal True
                        , Tuple.second >> String.contains "Høyeste linjerabatt i %" >> Expect.equal True
                        ]
        , test "the settled rule reads back as itself" <|
            \_ ->
                let
                    fields =
                        Policies.fields Locale.nb policies "purchase"

                    rule =
                        Rule.allOf [ Rule.when "total" Rule.Between [ "9,5", "1000" ], Rule.isAnyOf "supplier" [ "s-1" ] ] |> Rule.settled fields
                in
                E.encode 0 (Rule.encode rule)
                    |> D.decodeString Rule.decoder
                    |> Result.map (Rule.encode >> E.encode 0)
                    |> Expect.equal (Ok (E.encode 0 (Rule.encode rule)))
        ]
