module RuleValuesOfTest exposing (suite)

{-| `Rule.valuesOf`: the values a choice field must have, for a server that takes one
parameter per field. It reads the tree as `matches` does (the same fields, the same
conditions left out), and says `Nothing` where the rule does not limit the field to a
list of values. The last test checks the promise against `matches` itself.
-}

import Expect
import Klar.Date as Date
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Test exposing (Test, describe, test)


type alias Ticket =
    { status : String
    , queue : String
    , priority : String
    , total : Float
    , note : String
    }


choices : List String -> List Rule.Choice
choices values =
    List.map (\value -> { value = value, label = value }) values


fields : List (Rule.Field Ticket)
fields =
    [ Rule.choiceField "status" "Status" (choices [ "open", "pending", "closed" ]) .status
    , Rule.choiceField "queue" "Queue" (choices [ "billing", "support" ]) .queue
    , Rule.choiceField "priority" "Priority" (choices [ "low", "high" ]) .priority
        |> Rule.withOperators [ IsAnyOf ]
    , Rule.numberField "total" "Total" (.total >> Just)
    , Rule.textField "note" "Note" .note
    ]


group : Combinator -> Bool -> List Rule -> Rule
group combinator negated children =
    GroupRule { id = 0, combinator = combinator, negated = negated, children = children }


valuesOf : String -> Rule -> Maybe (List String)
valuesOf =
    Rule.valuesOf fields


suite : Test
suite =
    describe "Rule.valuesOf"
        [ structureTests
        , fieldTests
        , agreesWithMatches
        ]


structureTests : Test
structureTests =
    describe "the tree"
        [ test "is gives its value" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.is "status" "open", Rule.is "queue" "billing" ])
                    |> Expect.equal (Just [ "open" ])
        , test "is any of gives its values, without repeats" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending", "open" ] ])
                    |> Expect.equal (Just [ "open", "pending" ])
        , test "a field the rule does not name is Nothing" <|
            \_ ->
                valuesOf "queue" (Rule.allOf [ Rule.is "status" "open" ])
                    |> Expect.equal Nothing
        , test "the empty rule is Nothing" <|
            \_ ->
                valuesOf "status" Rule.emptyGroup
                    |> Expect.equal Nothing
        , test "a bare condition is read too" <|
            \_ ->
                valuesOf "status" (Rule.is "status" "open")
                    |> Expect.equal (Just [ "open" ])
        , test "two conditions in all of keep the values they share" <|
            \_ ->
                valuesOf "status"
                    (Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending" ], Rule.isAnyOf "status" [ "pending", "closed" ] ])
                    |> Expect.equal (Just [ "pending" ])
        , test "two conditions that share no value match nothing" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.is "status" "open", Rule.is "status" "closed" ])
                    |> Expect.equal (Just [])
        , test "nested all of groups are read through" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.is "queue" "billing", Rule.allOf [ Rule.is "status" "open" ] ])
                    |> Expect.equal (Just [ "open" ])
        , test "any of where every part limits the field gives all their values" <|
            \_ ->
                valuesOf "status" (Rule.anyOf [ Rule.is "status" "open", Rule.isAnyOf "status" [ "pending", "open" ] ])
                    |> Expect.equal (Just [ "open", "pending" ])
        , test "any of across two fields limits neither" <|
            \_ ->
                valuesOf "status" (Rule.anyOf [ Rule.is "status" "open", Rule.is "queue" "billing" ])
                    |> Expect.equal Nothing
        , test "any of with one part limits as that part" <|
            \_ ->
                valuesOf "status" (Rule.anyOf [ Rule.is "status" "open" ])
                    |> Expect.equal (Just [ "open" ])
        , test "a negated group limits nothing" <|
            \_ ->
                valuesOf "status" (group All True [ Rule.is "status" "open" ])
                    |> Expect.equal Nothing
        , test "a negated group beside a condition leaves the condition" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.is "status" "open", group All True [ Rule.is "status" "closed" ] ])
                    |> Expect.equal (Just [ "open" ])
        , test "other operators on the field limit nothing" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.when "status" IsNot [ "open" ], Rule.when "status" IsNoneOf [ "closed" ] ])
                    |> Expect.equal Nothing
        , test "an any of group inside all of narrows the other condition" <|
            \_ ->
                valuesOf "status"
                    (Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending", "closed" ], Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "closed" ] ])
                    |> Expect.equal (Just [ "open", "closed" ])
        ]


fieldTests : Test
fieldTests =
    describe "what matches leaves out"
        [ test "a condition without a value is ignored; a value of spaces is kept, as matches keeps it" <|
            \_ ->
                valuesOf "status" (Rule.allOf [ Rule.is "status" "", Rule.isAnyOf "status" [], Rule.isAnyOf "status" [ "open", "  ", "" ] ])
                    |> Expect.equal (Just [ "open", "  " ])
        , test "a field that is not in the list is ignored" <|
            \_ ->
                Expect.equal
                    ( valuesOf "region" (Rule.allOf [ Rule.is "region" "north" ])
                    , valuesOf "status" (Rule.allOf [ Rule.is "status" "open", Rule.is "region" "north" ])
                    )
                    ( Nothing, Just [ "open" ] )
        , test "with no fields nothing takes part" <|
            \_ ->
                Rule.valuesOf [] "status" (Rule.is "status" "open")
                    |> Expect.equal Nothing
        , test "an operator the field does not offer (withOperators) is ignored" <|
            \_ ->
                Expect.equal
                    ( valuesOf "priority" (Rule.allOf [ Rule.is "priority" "low" ])
                    , valuesOf "priority" (Rule.allOf [ Rule.isAnyOf "priority" [ "high" ], Rule.is "priority" "low" ])
                    )
                    ( Nothing, Just [ "high" ] )
        , test "a text field is never limited to values (it compares without case)" <|
            \_ ->
                valuesOf "note" (Rule.allOf [ Rule.is "note" "Urgent" ])
                    |> Expect.equal Nothing
        , test "a number field is never limited to values" <|
            \_ ->
                valuesOf "total" (Rule.allOf [ Rule.is "total" "1,5" ])
                    |> Expect.equal Nothing
        , test "an unusable operand on another field in any of is ignored, as matches ignores it" <|
            \_ ->
                valuesOf "status" (Rule.anyOf [ Rule.is "status" "open", Rule.when "total" GreaterThan [ "abc" ] ])
                    |> Expect.equal (Just [ "open" ])
        , test "a complete condition on another field in any of keeps the field free" <|
            \_ ->
                valuesOf "status" (Rule.anyOf [ Rule.is "status" "open", Rule.when "note" IsEmpty [] ])
                    |> Expect.equal Nothing
        ]


rows : List Ticket
rows =
    List.concatMap
        (\status ->
            List.concatMap
                (\queue ->
                    List.map
                        (\priority -> { status = status, queue = queue, priority = priority, total = 10, note = "" })
                        [ "low", "high", "" ]
                )
                [ "billing", "support" ]
        )
        [ "open", "pending", "closed", "  ", "" ]


rules : List Rule
rules =
    [ Rule.allOf [ Rule.is "status" "open" ]
    , Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending" ], Rule.is "queue" "billing" ]
    , Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending" ], Rule.isAnyOf "status" [ "pending", "closed" ] ]
    , Rule.allOf [ Rule.is "status" "open", Rule.is "status" "closed" ]
    , Rule.anyOf [ Rule.is "status" "open", Rule.isAnyOf "status" [ "closed" ] ]
    , Rule.anyOf [ Rule.is "status" "open", Rule.is "queue" "billing" ]
    , Rule.anyOf [ Rule.is "status" "open", Rule.when "total" GreaterThan [ "abc" ] ]
    , Rule.allOf [ Rule.isAnyOf "status" [ "open", "  " ], group Any True [ Rule.is "status" "open" ] ]
    , Rule.allOf [ Rule.isAnyOf "priority" [ "high" ], Rule.is "priority" "low", Rule.is "region" "north" ]
    , Rule.allOf [ Rule.is "priority" "low" ]
    , Rule.allOf [ Rule.is "status" "", Rule.when "status" IsNot [ "closed" ] ]
    , Rule.allOf [ Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "pending" ], Rule.anyOf [ Rule.is "status" "pending", Rule.isAnyOf "status" [ "closed", "open" ] ] ]
    ]


agreesWithMatches : Test
agreesWithMatches =
    let
        today =
            Date.fromEpochDay 20000

        check name get rule =
            case Rule.valuesOf fields name rule of
                Just values ->
                    rows
                        |> List.filter (Rule.matches today fields rule)
                        |> List.filter (\row -> not (List.member (get row) values))
                        |> List.length

                Nothing ->
                    0
    in
    test "every row that matches keeps has its value among the values (status, queue, priority)" <|
        \_ ->
            rules
                |> List.map (\rule -> check "status" .status rule + check "queue" .queue rule + check "priority" .priority rule)
                |> Expect.equal (List.map (always 0) rules)
