module RuleParamsTest exposing (suite)

import Api.Issues exposing (ruleParams, unsupported)
import Expect
import Klar.Date as Date exposing (Date)
import Klar.Rule as Rule exposing (Operator(..))
import Test exposing (Test, describe, test)


today : Date
today =
    Date.fromParts 2026 12 15 |> Maybe.withDefault (Date.fromEpochDay 0)


choices : List String -> Rule.FieldKind
choices values =
    Rule.choiceKind (List.map (\v -> { value = v, label = v }) values)


fields : List (Rule.Field ())
fields =
    [ Rule.bareField "project" "Project" (choices [ "WEB", "API" ])
    , Rule.bareField "status" "Status" (choices [ "todo", "done" ])
    , Rule.bareField "priority" "Priority" (choices [ "low", "high" ])
    , Rule.bareField "assignee" "Assignee" (choices [ "me", "7" ]) |> Rule.withOperators [ Is, IsAnyOf, IsNot, IsNoneOf, IsEmpty ]
    , Rule.bareField "sprint" "Sprint" (choices [ "active", "3" ]) |> Rule.withOperators [ Is, IsAnyOf, IsNot, IsNoneOf, IsEmpty ]
    , Rule.bareField "due" "Due" Rule.dateKind
    , Rule.bareField "overdue" "Overdue" Rule.booleanKind
    ]


params : Rule.Rule -> List ( String, String )
params =
    ruleParams today fields


suite : Test
suite =
    describe "ruleParams"
        [ test "an empty rule sends nothing" <|
            \_ -> Expect.equal [] (params Rule.emptyGroup)
        , test "is gives one value" <|
            \_ -> Expect.equal [ ( "project", "WEB" ) ] (params (Rule.allOf [ Rule.is "project" "WEB" ]))
        , test "is any of gives a list" <|
            \_ -> Expect.equal [ ( "priority", "low,high" ) ] (params (Rule.allOf [ Rule.isAnyOf "priority" [ "low", "high" ] ]))
        , test "is not gives the Not parameter" <|
            \_ -> Expect.equal [ ( "priorityNot", "low" ) ] (params (Rule.allOf [ Rule.when "priority" IsNot [ "low" ] ]))
        , test "is none of gives the Not parameter with a list" <|
            \_ -> Expect.equal [ ( "statusNot", "todo,done" ) ] (params (Rule.allOf [ Rule.when "status" IsNoneOf [ "todo", "done" ] ]))
        , test "is empty on the assignee is none" <|
            \_ -> Expect.equal [ ( "assignee", "none" ) ] (params (Rule.allOf [ Rule.when "assignee" IsEmpty [] ]))
        , test "is empty on the sprint is none" <|
            \_ -> Expect.equal [ ( "sprint", "none" ) ] (params (Rule.allOf [ Rule.when "sprint" IsEmpty [] ]))
        , test "the assignee me stays me" <|
            \_ -> Expect.equal [ ( "assignee", "me" ) ] (params (Rule.allOf [ Rule.is "assignee" "me" ]))
        , test "a true flag is 1 and a false one 0" <|
            \_ ->
                Expect.equal [ ( "overdue", "1" ) ] (params (Rule.allOf [ Rule.when "overdue" IsTrue [] ]))
        , test "a false flag" <|
            \_ -> Expect.equal [ ( "overdue", "0" ) ] (params (Rule.allOf [ Rule.when "overdue" IsFalse [] ]))
        , test "due on or after" <|
            \_ -> Expect.equal [ ( "dueFrom", "2026-12-20" ) ] (params (Rule.allOf [ Rule.when "due" OnOrAfter [ "2026-12-20" ] ]))
        , test "due after is the next day" <|
            \_ -> Expect.equal [ ( "dueFrom", "2026-12-21" ) ] (params (Rule.allOf [ Rule.when "due" After [ "2026-12-20" ] ]))
        , test "due before is the day before" <|
            \_ -> Expect.equal [ ( "dueTo", "2026-12-19" ) ] (params (Rule.allOf [ Rule.when "due" Before [ "2026-12-20" ] ]))
        , test "due between has both ends" <|
            \_ -> Expect.equal [ ( "dueFrom", "2026-12-01" ), ( "dueTo", "2026-12-31" ) ] (params (Rule.allOf [ Rule.when "due" Between [ "2026-12-01", "2026-12-31" ] ]))
        , test "due in the last 7 days is resolved against today" <|
            \_ -> Expect.equal [ ( "dueFrom", "2026-12-08" ), ( "dueTo", "2026-12-15" ) ] (params (Rule.allOf [ Rule.when "due" InLastDays [ "7" ] ]))
        , test "due in the next 3 days is resolved against today" <|
            \_ -> Expect.equal [ ( "dueFrom", "2026-12-15" ), ( "dueTo", "2026-12-18" ) ] (params (Rule.allOf [ Rule.when "due" InNextDays [ "3" ] ]))
        , test "a field the list does not know sends nothing" <|
            \_ -> Expect.equal [] (params (Rule.allOf [ Rule.is "colour" "red" ]))
        , test "an any-of group over one field is read as its values" <|
            \_ -> Expect.equal [ ( "priority", "low,high" ) ] (params (Rule.allOf [ Rule.anyOf [ Rule.is "priority" "low", Rule.is "priority" "high" ] ]))
        , describe "unsupported"
            [ test "all of conditions is fine" <|
                \_ -> Expect.equal False (unsupported (Rule.allOf [ Rule.is "project" "WEB", Rule.is "priority" "low" ]))
            , test "any of across two fields cannot be sent" <|
                \_ -> Expect.equal True (unsupported (Rule.anyOf [ Rule.is "project" "WEB", Rule.is "priority" "low" ]))
            , test "an any-of group over one field is fine" <|
                \_ -> Expect.equal False (unsupported (Rule.allOf [ Rule.anyOf [ Rule.is "priority" "low", Rule.is "priority" "high" ] ]))
            , test "an any-of group across fields inside all of cannot be sent" <|
                \_ -> Expect.equal True (unsupported (Rule.allOf [ Rule.anyOf [ Rule.is "project" "WEB", Rule.is "priority" "low" ] ]))
            ]
        ]
