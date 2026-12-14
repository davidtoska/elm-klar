module ServerListOutsideControlTest exposing (suite)

{-| A control outside the table (a status Select) changes one condition of the list's
rule with `Rule.setConditionOn` and sets it with `ServerList.setRule`: the user's other
conditions stay, a value that is already there asks for nothing, and a new one asks once
from page 1.
-}

import Expect
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList exposing (Step)
import Klar.Table as Table
import Test exposing (Test, describe, test)


type alias Order =
    { id : String
    , status : String
    , owner : String
    }


type alias State =
    ServerList.State String Order


page : Result Remote.Problem (ServerList.Answer Order)
page =
    Ok { rows = [ { id = "a", status = "open", owner = "ada" } ], total = Just 100 }


{-| Answer every request of a step and give back the state.
-}
answered : Step String Order -> State
answered step =
    List.foldl
        (\request state -> (ServerList.update (ServerList.got request page) state).state)
        step.state
        step.requests


{-| A list whose rule is "status is open and owner is ada" (a chip of the filter bar
and the status Select), answered.
-}
loaded : State
loaded =
    answered
        (ServerList.setRule
            (Rule.allOf [ Rule.is "status" "open", Rule.is "owner" "ada" ])
            (ServerList.init "orders" []).state
        )


{-| The same list on page 3, answered.
-}
onPage3 : State
onPage3 =
    answered (ServerList.mapTable (Table.setPage 3) loaded)


{-| The status Select is set to this value (or cleared).
-}
selectStatus : Maybe String -> State -> Step String Order
selectStatus selected state =
    ServerList.setRule
        (Rule.setConditionOn "status" (Maybe.map (Rule.is "status") selected) (ServerList.rule state))
        state


suite : Test
suite =
    describe "a control outside the table: setRule with Rule.setConditionOn"
        [ test "the value the list has already asks for nothing" <|
            \_ ->
                (selectStatus (Just "open") onPage3).requests
                    |> List.length
                    |> Expect.equal 0
        , test "the value the list has already keeps the page" <|
            \_ ->
                (ServerList.query (selectStatus (Just "open") onPage3).state).page
                    |> Expect.equal 3
        , test "another value keeps the other condition" <|
            \_ ->
                Rule.valuesOf fields "owner" (ServerList.rule (selectStatus (Just "packed") loaded).state)
                    |> Expect.equal (Just [ "ada" ])
        , test "another value asks once, from page 1, with the new condition" <|
            \_ ->
                case (selectStatus (Just "packed") onPage3).requests of
                    [ request ] ->
                        Expect.equal
                            ( ( request.query.page, request.offset )
                            , Rule.valuesOf fields "status" request.rule
                            , Rule.conditionCount request.rule
                            )
                            ( ( 1, 0 ), Just [ "packed" ], 2 )

                    _ ->
                        Expect.fail "a changed rule should ask exactly once"
        , test "clearing the control takes its condition away and keeps the other" <|
            \_ ->
                ServerList.rule (selectStatus Nothing loaded).state
                    |> Rule.conditionCount
                    |> Expect.equal 1
        ]


fields : List (Rule.Field Order)
fields =
    [ Rule.choiceField "status" "Status" [ { value = "open", label = "Open" }, { value = "packed", label = "Packed" } ] .status
    , Rule.choiceField "owner" "Owner" [ { value = "ada", label = "Ada" } ] .owner
    ]
