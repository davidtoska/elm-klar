module RuleSetConditionOnTest exposing (suite)

{-| `Rule.setConditionOn`: the condition on one field at the top of a rule is set or
taken away, and everything else stays: the other nodes and their ids, and nested groups.
The control always narrows: a top group that is not a plain "all of" becomes one part of
a new "all of".
-}

import Expect
import Klar.Date as Date
import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))
import Test exposing (Test, describe, test)


{-| What a node says, without its id: the field and values of a condition, or the
combinator, negation and children of a group.
-}
type Shape
    = Cond String Operator (List String)
    | Grp Combinator Bool (List Shape)


shape : Rule -> Shape
shape rule =
    case rule of
        ConditionRule c ->
            Cond c.field c.operator c.values

        GroupRule g ->
            Grp g.combinator g.negated (List.map shape g.children)


ids : Rule -> List Int
ids rule =
    case rule of
        ConditionRule c ->
            [ c.id ]

        GroupRule g ->
            g.id :: List.concatMap ids g.children


unique : List Int -> Bool
unique list =
    case list of
        [] ->
            True

        first :: rest ->
            not (List.member first rest) && unique rest


{-| "status is open", "owner is ada", "any of (status is paid, total > 10)", "status is
packed": two top-level status conditions and one nested.
-}
base : Rule
base =
    Rule.allOf
        [ Rule.is "status" "open"
        , Rule.is "owner" "ada"
        , Rule.anyOf [ Rule.is "status" "paid", Rule.when "total" GreaterThan [ "10" ] ]
        , Rule.is "status" "packed"
        ]


type alias Row =
    { id : String, status : String, owner : String }


rows : List Row
rows =
    [ { id = "1", status = "open", owner = "ada" }
    , { id = "2", status = "paid", owner = "bo" }
    , { id = "3", status = "open", owner = "bo" }
    , { id = "4", status = "packed", owner = "cy" }
    , { id = "5", status = "paid", owner = "ada" }
    ]


fields : List (Rule.Field Row)
fields =
    [ Rule.textField "status" "Status" .status
    , Rule.textField "owner" "Owner" .owner
    ]


today : Date.Date
today =
    Date.fromEpochDay 20000


{-| "owner is ada or status is packed": a saved view with an "any of" top group.
-}
anyRoot : Rule
anyRoot =
    Rule.anyOf [ Rule.is "owner" "ada", Rule.is "status" "packed" ]


{-| "not (owner is ada)".
-}
notAda : Rule
notAda =
    Rule.toggleNegated 0 (Rule.allOf [ Rule.is "owner" "ada" ])


{-| A rule that is one condition, with the id 7.
-}
owner7 : Rule
owner7 =
    ConditionRule { id = 7, field = "owner", operator = Is, values = [ "ada" ] }


nested : Shape
nested =
    Grp Any False [ Cond "status" Is [ "paid" ], Cond "total" GreaterThan [ "10" ] ]


suite : Test
suite =
    describe "Rule.setConditionOn"
        [ test "Just replaces every top-level condition on the field, at the place of the first" <|
            \_ ->
                Rule.setConditionOn "status" (Just (Rule.isAnyOf "status" [ "open", "paid" ])) base
                    |> shape
                    |> Expect.equal
                        (Grp All
                            False
                            [ Cond "status" IsAnyOf [ "open", "paid" ]
                            , Cond "owner" Is [ "ada" ]
                            , nested
                            ]
                        )
        , test "Nothing removes every top-level condition on the field, nested ones stay" <|
            \_ ->
                Rule.setConditionOn "status" Nothing base
                    |> shape
                    |> Expect.equal (Grp All False [ Cond "owner" Is [ "ada" ], nested ])
        , test "a field with no condition yet gets one at the end" <|
            \_ ->
                Rule.setConditionOn "customer" (Just (Rule.is "customer" "c1")) (Rule.allOf [ Rule.is "owner" "ada" ])
                    |> shape
                    |> Expect.equal (Grp All False [ Cond "owner" Is [ "ada" ], Cond "customer" Is [ "c1" ] ])
        , test "Nothing on a field with no condition changes nothing" <|
            \_ ->
                Rule.setConditionOn "customer" Nothing base
                    |> Expect.equal base
        , test "an any-of top group is kept whole as one part of a new all-of" <|
            \_ ->
                Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) anyRoot
                    |> shape
                    |> Expect.equal (Grp All False [ shape anyRoot, Cond "status" Is [ "paid" ] ])
        , test "in an any-of top group the control narrows: only rows with its status match" <|
            \_ ->
                List.filter (Rule.matches today fields (Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) anyRoot)) rows
                    |> List.map .id
                    -- not 1, 2 and 4, as "any of" with the control's condition inside would give
                    |> Expect.equal [ "5" ]
        , test "in a negated top group the control is not negated" <|
            \_ ->
                List.filter (Rule.matches today fields (Rule.setConditionOn "status" (Just (Rule.is "status" "open")) notAda)) rows
                    |> List.map .id
                    |> Expect.equal [ "3" ]
        , test "Nothing gives a rule that is not a plain all-of back as it is" <|
            \_ ->
                Rule.setConditionOn "status" Nothing anyRoot
                    |> Expect.equal anyRoot
        , test "the old any-of keeps its ids and the new top group gets a fresh one" <|
            \_ ->
                case Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) anyRoot of
                    GroupRule g ->
                        Expect.equal ( g.id, List.head g.children ) ( Rule.nextId anyRoot, Just anyRoot )

                    ConditionRule _ ->
                        Expect.fail "the top of the rule should be a group"
        , test "a second call on a wrapped any-of replaces the control's condition" <|
            \_ ->
                anyRoot
                    |> Rule.setConditionOn "status" (Just (Rule.is "status" "paid"))
                    |> Rule.setConditionOn "status" (Just (Rule.is "status" "open"))
                    |> shape
                    |> Expect.equal (Grp All False [ shape anyRoot, Cond "status" Is [ "open" ] ])
        , test "calling twice with the same value gives the same rule as calling once" <|
            \_ ->
                let
                    once =
                        Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) base
                in
                Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) once
                    |> Expect.equal once
        , test "a group on the field is found again: twice equals once" <|
            \_ ->
                let
                    group =
                        Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "paid" ]

                    once =
                        Rule.setConditionOn "status" (Just group) base
                in
                Rule.setConditionOn "status" (Just group) once
                    |> Expect.equal once
        , test "Nothing after a group on the field gives the original back" <|
            \_ ->
                let
                    original =
                        Rule.allOf [ Rule.is "owner" "ada" ]
                in
                original
                    |> Rule.setConditionOn "status" (Just (Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "paid" ]))
                    |> Rule.setConditionOn "status" Nothing
                    |> Expect.equal original
        , test "a single-condition rule keeps its condition's id" <|
            \_ ->
                case Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) owner7 of
                    GroupRule g ->
                        Expect.all
                            [ \_ -> Expect.equal (List.head g.children) (Just owner7)
                            , \_ -> Expect.equal g.id 8
                            , \_ -> Expect.equal True (unique (ids (GroupRule g)))
                            ]
                            ()

                    ConditionRule _ ->
                        Expect.fail "the top of the rule should be a group"
        , test "Nothing on a single condition on the field takes it away" <|
            \_ ->
                Rule.setConditionOn "owner" Nothing owner7
                    |> Rule.isEmpty
                    |> Expect.equal True
        , test "the nested group is the same node, id and all" <|
            \_ ->
                case Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) base of
                    GroupRule g ->
                        Expect.equal (List.filter (\child -> Rule.depth child > 0) g.children)
                            (case base of
                                GroupRule before ->
                                    List.filter (\child -> Rule.depth child > 0) before.children

                                ConditionRule _ ->
                                    []
                            )

                    ConditionRule _ ->
                        Expect.fail "the top of the rule should stay a group"
        , test "the other nodes keep their ids and the new node gets a fresh one" <|
            \_ ->
                let
                    after =
                        Rule.setConditionOn "owner" (Just (Rule.is "owner" "bo")) base

                    kept =
                        ids (Rule.setConditionOn "owner" Nothing base)
                in
                Expect.all
                    [ \_ -> Expect.equal True (unique (ids after))
                    , \_ -> Expect.equal True (List.all (\id -> List.member id (ids after)) kept)
                    , \_ -> Expect.equal True (List.member (Rule.nextId base) (ids after))
                    ]
                    ()
        , test "a group as the new condition gets fresh, unique ids" <|
            \_ ->
                Rule.setConditionOn "status" (Just (Rule.anyOf [ Rule.is "status" "open", Rule.is "status" "paid" ])) base
                    |> ids
                    |> unique
                    |> Expect.equal True
        , test "a rule that is one condition is put in an all-of group first" <|
            \_ ->
                let
                    after =
                        Rule.setConditionOn "status" (Just (Rule.is "status" "paid")) (Rule.is "owner" "ada")
                in
                Expect.all
                    [ \_ -> Expect.equal (shape after) (Grp All False [ Cond "owner" Is [ "ada" ], Cond "status" Is [ "paid" ] ])
                    , \_ -> Expect.equal True (unique (ids after))
                    ]
                    ()
        ]
