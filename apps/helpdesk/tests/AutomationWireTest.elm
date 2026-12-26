module AutomationWireTest exposing (suite)

import Api.Automations as Automations
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Rule as Rule
import Test exposing (Test, describe, test)


allFields : List String
allFields =
    [ "status", "priority", "type", "queue", "topic", "channel", "assignee", "tag", "orgPlan", "customerLanguage", "slaState", "subject", "lastCustomerMessage", "csatScore", "hoursInStatus", "hoursSinceCustomerReply", "businessHours" ]


allOps : List String
allOps =
    [ "is", "isNot", "isAnyOf", "isNoneOf", "contains", "notContains", "lessThan", "greaterThan", "isEmpty", "isNotEmpty" ]


condition : String -> String -> { field : String, op : String, values : List String }
condition field op =
    { field = field, op = op, values = [ "a", "b" ] }


suite : Test
suite =
    describe "the automation wire format"
        [ describe "every operator comes back as it went"
            (List.map
                (\op ->
                    test op <|
                        \_ ->
                            Automations.fromWire "all" [ condition "status" op ]
                                |> Automations.toWire
                                |> Expect.equal { combinator = "all", conditions = [ condition "status" op ] }
                )
                allOps
            )
        , describe "every field comes back as it went"
            (List.map
                (\field ->
                    test field <|
                        \_ ->
                            Automations.fromWire "any" [ condition field "is" ]
                                |> Automations.toWire
                                |> Expect.equal { combinator = "any", conditions = [ condition field "is" ] }
                )
                allFields
            )
        , test "the builder knows every field the server evaluates" <|
            \_ ->
                Automations.fields Locale.en Automations.emptyOptions
                    |> List.map Rule.fieldId
                    |> Expect.equal allFields
        , test "the builder offers only operators the wire has" <|
            \_ ->
                Automations.fields Locale.en Automations.emptyOptions
                    |> List.concatMap Rule.fieldOperators
                    |> List.all (\op -> Automations.wireOperator op /= Nothing)
                    |> Expect.equal True
        , test "a rule without a finished condition is about every ticket, not about open ones or rows" <|
            \_ ->
                [ [], [ { field = "subject", op = "contains", values = [ "" ] } ] ]
                    |> List.concatMap (\conditions -> List.map (\l -> Automations.sentence l Automations.emptyOptions (Automations.fromWire "all" conditions)) [ Locale.en, Locale.nb ])
                    |> Expect.equal [ "Every ticket", "Alle saker", "Every ticket", "Alle saker" ]
        , test "a rule with a condition is that condition in words" <|
            \_ ->
                Automations.sentence Locale.en Automations.emptyOptions (Automations.fromWire "all" [ { field = "status", op = "is", values = [ "solved" ] } ])
                    |> Expect.equal "Status is Solved"
        , test "helpdesk-g2-2: a queue or a macro that the person does not have is no number" <|
            \_ ->
                let
                    options =
                        Automations.emptyOptions
                            |> Automations.withPair "queues" [ ( "1", "Billing" ) ]
                            |> Automations.withPair "macros" [ ( "1", "Acknowledge" ) ]

                    actions =
                        [ { kind = "setQueue", value = "7" }, { kind = "setQueue", value = "1" }, { kind = "assignRoundRobin", value = "" }, { kind = "assignRoundRobin", value = "7" }, { kind = "sendReply", value = "9" } ]

                    said l =
                        [ Automations.sentence l options (Automations.fromWire "all" [ { field = "queue", op = "is", values = [ "6" ] } ])
                        , Automations.summary l options actions
                        ]
                in
                said Locale.en
                    ++ said Locale.nb
                    |> Expect.equal
                        [ "Queue is a restricted queue"
                        , "Move to a restricted queue, Move to queue Billing, Assign round robin The ticket's own queue, Assign round robin in a restricted queue, Send a macro that is not in your list"
                        , "Kø er en begrenset kø"
                        , "Flytt til en begrenset kø, Flytt til kø Billing, Tildel etter tur Sakens egen kø, Tildel etter tur i en begrenset kø, Send en makro som ikke er i listen din"
                        ]
        , test "until the server has listed the queues, none is called restricted" <|
            \_ ->
                Automations.sentence Locale.en Automations.emptyOptions (Automations.fromWire "all" [ { field = "queue", op = "is", values = [ "1" ] } ])
                    |> Expect.equal "Queue is 1"
        , test "the order of the conditions is kept" <|
            \_ ->
                Automations.fromWire "all" [ condition "tag" "is", condition "status" "isNot", condition "subject" "contains" ]
                    |> Automations.toWire
                    |> .conditions
                    |> List.map .field
                    |> Expect.equal [ "tag", "status", "subject" ]
        , test "the rule is sent as the wire object and as the builder's own JSON" <|
            \_ ->
                let
                    body =
                        Automations.encode
                            { name = "N", description = "", kind = "trigger", event = "ticket.created", active = True, actions = [ { kind = "setPriority", value = "high" } ] }
                            (Automations.fromWire "all" [ condition "status" "is" ])
                            3
                in
                body
                    |> E.encode 0
                    |> D.decodeString
                        (D.map3 (\combinator ruleJson version -> ( combinator, String.length ruleJson > 0, version ))
                            (D.field "combinator" D.string)
                            (D.field "ruleJson" D.string)
                            (D.field "version" D.int)
                        )
                    |> Expect.equal (Ok ( "all", True, 3 ))
        ]
