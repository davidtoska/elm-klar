module RuleConditionsOnTest exposing (suite)

{-| `Rule.conditionsOn`: every condition on a field that a matching row satisfies, with
any operator, settled. Conditions under "any of" or a negated group are left out; the
last test checks the promise against `matches` itself.
-}

import Expect
import Klar.Date as Date
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Test exposing (Test, describe, test)


type alias Ticket =
    { status : String
    , total : Maybe Float
    , note : String
    }


fields : List (Rule.Field Ticket)
fields =
    [ Rule.choiceField "status" "Status" (List.map (\v -> { value = v, label = v }) [ "open", "pending", "closed" ]) .status
    , Rule.numberField "total" "Total" .total
    , Rule.textField "note" "Note" .note
    ]


group : Combinator -> Bool -> List Rule -> Rule
group combinator negated children =
    GroupRule { id = 0, combinator = combinator, negated = negated, children = children }


on : String -> Rule -> List ( Operator, List String )
on field rule =
    Rule.conditionsOn fields field rule |> List.map (\c -> ( c.operator, c.values ))


suite : Test
suite =
    describe "Rule.conditionsOn"
        [ test "every operator, in the order of the rule" <|
            \_ ->
                on "status"
                    (Rule.allOf
                        [ Rule.when "status" IsNot [ "closed" ]
                        , Rule.when "note" Contains [ "x" ]
                        , Rule.when "status" IsNoneOf [ "pending", "closed", "pending", "" ]
                        , Rule.when "status" IsNotEmpty []
                        ]
                    )
                    |> Expect.equal [ ( IsNot, [ "closed" ] ), ( IsNoneOf, [ "closed", "pending" ] ), ( IsNotEmpty, [] ) ]
        , test "operands settled: numbers in one form, Between low first" <|
            \_ ->
                on "total" (Rule.allOf [ Rule.when "total" Between [ "1 000", "5" ], Rule.when "total" IsEmpty [ "junk" ] ])
                    |> Expect.equal [ ( Between, [ "5", "1000" ] ), ( IsEmpty, [] ) ]
        , test "a nested all-of group and a one-part any-of group count" <|
            \_ ->
                on "status"
                    (group All False [ group All False [ Rule.is "status" "open" ], group Any False [ Rule.when "status" IsNot [ "closed" ] ] ])
                    |> Expect.equal [ ( Is, [ "open" ] ), ( IsNot, [ "closed" ] ) ]
        , test "an any-of group of several parts and a negated group are left out" <|
            \_ ->
                on "status"
                    (Rule.allOf
                        [ group Any False [ Rule.is "status" "open", Rule.is "note" "x" ]
                        , group All True [ Rule.is "status" "closed" ]
                        , Rule.is "status" "pending"
                        ]
                    )
                    |> Expect.equal [ ( Is, [ "pending" ] ) ]
        , test "a root of any of with one part counts" <|
            \_ ->
                on "status" (Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "" ])
                    |> Expect.equal [ ( Is, [ "open" ] ) ]
        , test "incomplete conditions, unknown fields and operators of another kind are left out" <|
            \_ ->
                Expect.equal
                    ( on "status" (Rule.allOf [ Rule.when "status" Is [ "" ], Rule.when "status" Contains [ "op" ] ])
                    , on "queue" (Rule.allOf [ Rule.is "queue" "billing" ])
                    )
                    ( [], [] )
        , test "a field with no condition and an empty rule give nothing" <|
            \_ ->
                Expect.equal ( on "note" (Rule.allOf [ Rule.is "status" "open" ]), on "status" Rule.emptyGroup ) ( [], [] )
        , test "every row the rule matches satisfies each condition read" <|
            \_ ->
                let
                    today =
                        Date.fromEpochDay 20000

                    rule =
                        Rule.allOf
                            [ Rule.when "status" IsNoneOf [ "closed" ]
                            , group Any False [ Rule.is "status" "open", Rule.when "note" Contains [ "urgent" ] ]
                            , Rule.when "total" GreaterOrEqual [ "10" ]
                            , group All True [ Rule.when "total" GreaterThan [ "100" ] ]
                            ]

                    rows =
                        List.concatMap
                            (\status ->
                                List.concatMap
                                    (\total -> List.map (\note -> { status = status, total = total, note = note }) [ "", "urgent" ])
                                    [ Nothing, Just 5, Just 10, Just 50, Just 200 ]
                            )
                            [ "open", "pending", "closed" ]

                    read =
                        List.concatMap (\field -> Rule.conditionsOn fields field rule) [ "status", "total", "note" ]

                    holds row =
                        List.all (\c -> Rule.matches today fields (ConditionRule c) row) read
                in
                Expect.equal
                    ( List.all holds (List.filter (Rule.matches today fields rule) rows), List.length read )
                    ( True, 2 )
        ]
