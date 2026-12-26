module AlertsTest exposing (suite)

import Api.Alerts as Alerts
import Copy.Alerts as Copy
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Rule as Rule
import Test exposing (Test, describe, test)
import Ui.Rules as Rules


rule : String
rule =
    """{"id":7,"name":"Payments error rate","description":"","team":{"id":1,"key":"payments","name":"Payments","colorHex":"#123456"},"level":"critical",
"scope":{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"service","operator":"is","values":["payments"]}]},
"condition":{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"error_rate","operator":"gt","values":["5"]}]},
"agg":"avg","windowMinutes":1,"forMinutes":0,"recoverMinutes":2,"noData":"ok","action":"page","incidentSeverity":null,"runbookMd":"","enabled":true,"version":3,
"createdBy":"Ada","createdAt":0,"updatedAt":60000,"firing":0,"pending":0,"services":1}"""


names : { teams : List { key : String, name : String }, services : List { key : String, name : String }, tags : List String }
names =
    { teams = [ { key = "payments", name = "Payments" } ]
    , services = [ { key = "card-acquirer", name = "Card acquirer" }, { key = "payments", name = "Payments" } ]
    , tags = [ "pci" ]
    }


suite : Test
suite =
    describe "Alerts"
        [ test "a rule row decodes and its sentence is Rule.describe plus the four words" <|
            \_ ->
                case D.decodeString Alerts.ruleRowDecoder rule of
                    Ok row ->
                        Expect.all
                            [ \r -> Expect.equal "Error rate (%) > 5 (average over 1 min, at once, recovers after 2 min)" (Rules.describeCondition Locale.en r)
                            , \r -> Expect.equal "Feilrate (%) > 5 (snitt over 1 min, med en gang, friskmelder etter 2 min)" (Rules.describeCondition Locale.nb r)
                            , \r -> Expect.equal (Just ( "error_rate", 5 )) (Rules.firstThreshold r.condition)
                            , \r -> Expect.equal 3 r.version
                            ]
                            row

                    Err error ->
                        Expect.fail (D.errorToString error)
        , test "the sentence says the for time when there is one" <|
            \_ ->
                Expect.equal "X (latest over 5 min, for 10 min, recovers after 5 min)"
                    (Copy.ruleSentence Locale.en "X" { agg = "last", windowMinutes = 5, forMinutes = 10, recoverMinutes = 5 })
        , test "a scope is described with the names of its team and its service" <|
            \_ ->
                List.map (Rules.describeScope Locale.en names) [ Rule.is "team" "payments", Rule.when "service" Rule.IsNot [ "card-acquirer" ], Rule.is "tag" "pci" ]
                    |> Expect.equal [ "Team is Payments", "Service is not Card acquirer", "Tag is pci" ]
        , test "pulse-g1-1: the service and the tag of a scope are chosen from what exists, and a name in place of a key is a problem" <|
            \_ ->
                let
                    problems value =
                        Rule.validate Locale.en (Rules.scopeFields Locale.en names) (Rule.when "service" Rule.IsNot [ value ]) |> List.length
                in
                ( List.map (Rule.fieldChoices >> List.map .label) (List.filterMap (Rule.fieldById (Rules.scopeFields Locale.en names)) [ "service", "tag" ])
                , List.map problems [ "card-acquirer", "Card acquirer" ]
                )
                    |> Expect.equal ( [ [ "Card acquirer", "Payments" ], [ "pci" ] ], [ 0, 1 ] )
        ]
