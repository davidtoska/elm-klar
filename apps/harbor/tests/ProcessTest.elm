module ProcessTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Workflow as Workflow
import Page.Process as Process
import Test exposing (Test, describe, test)


{-| W02 as the seed writes it: no state, no names for the bindings.
-}
seeded : String
seeded =
    """[{"id":"step-0","kind":"input","label":"1 · input","action":"record-evidence","role":"manager"},{"id":"step-1","kind":"ai","label":"2 · ai","action":"record-evidence","role":"manager"},{"id":"step-2","kind":"review","label":"3 · review","action":"record-evidence","role":"manager"},{"id":"step-3","kind":"action","label":"4 · action","action":"reserve","role":"manager"},{"id":"step-4","kind":"output","label":"5 · output","action":"record-evidence","role":"manager"}]"""


actions : String -> List String
actions raw =
    D.decodeString (D.list (D.field "action" D.string)) raw |> Result.withDefault []


changed : (Workflow.Node String -> Workflow.Node String) -> Workflow.Definition String
changed change =
    let
        definition =
            Process.decode seeded ""
    in
    { definition | nodes = List.map change definition.nodes }


suite : Test
suite =
    describe "The workflow draft"
        [ test "a draft nobody has touched has nothing to complain about" <|
            \_ -> Workflow.validate (Process.decode seeded "") |> Expect.equal []
        , test "what an action step does survives the builder" <|
            \_ -> Process.encodeNodes (Process.decode seeded "") |> actions |> Expect.equal [ "record-evidence", "record-evidence", "record-evidence", "reserve", "record-evidence" ]
        , test "the state of an action step changes what it does" <|
            \_ ->
                changed
                    (\node ->
                        if node.id == "step-3" then
                            { node | state = """{"action":"place"}""" }

                        else
                            node
                    )
                    |> Process.encodeNodes
                    |> actions
                    |> List.drop 3
                    |> List.head
                    |> Expect.equal (Just "place")
        , test "bindings and state are kept" <|
            \_ ->
                changed (\node -> { node | inputKey = "in-" ++ node.id, outputKey = "out-" ++ node.id, state = """{"n":1}""" })
                    |> (\definition -> Process.decode (Process.encodeNodes definition) (Process.encodeEdges definition) |> Expect.equal definition)
        , test "an emptied name of an AI answer stays empty and is said to be missing" <|
            \_ ->
                changed (\node -> { node | outputKey = "" })
                    |> (\definition -> Process.decode (Process.encodeNodes definition) (Process.encodeEdges definition) |> Workflow.validate |> List.length |> Expect.equal 1)
        , test "an added AI step has a name for its answer" <|
            \_ ->
                Process.add Locale.en "new-1" Workflow.ai seeded ""
                    |> .nodes
                    |> List.reverse
                    |> List.head
                    |> Maybe.map .outputKey
                    |> Expect.equal (Just "new-1")
        ]
