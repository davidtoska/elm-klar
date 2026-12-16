module WorkflowTest exposing (suite)

import Copy.Activity
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Workflow exposing (Event(..))


statuses : List { key : String, name : String, category : String }
statuses =
    [ { key = "todo", name = "To do", category = "todo" }
    , { key = "doing", name = "In progress", category = "doing" }
    , { key = "done", name = "Done", category = "done" }
    ]


transitions : List { from : String, to : String, name : String }
transitions =
    [ { from = "todo", to = "doing", name = "Start work" }
    , { from = "doing", to = "done", name = "Finish" }
    , { from = "done", to = "todo", name = "Reopen" }
    ]


machine : String -> String -> List { from : String, to : Workflow.Event, label : String }
machine mode current =
    Workflow.toMachine Locale.en { mode = mode, statuses = statuses, transitions = transitions, current = current }
        |> .transitions
        |> List.map (\t -> { from = t.from, to = t.event, label = t.label })


names : { actor : String, kind : String, field : String, old : String, new : String }
names =
    { actor = "Mia", kind = "changed", field = "priority", old = "high", new = "urgent" }


suite : Test
suite =
    describe "Workflow and Copy.Activity"
        [ test "a strict project offers only the transitions out of the current status" <|
            \_ ->
                machine "strict" "todo"
                    |> List.map .label
                    |> Expect.equal [ "Start work" ]
        , test "a strict project with two ways out offers both, by name" <|
            \_ ->
                Workflow.toMachine Locale.en
                    { mode = "strict"
                    , statuses = statuses
                    , transitions = transitions ++ [ { from = "todo", to = "done", name = "Skip" } ]
                    , current = "todo"
                    }
                    |> .transitions
                    |> List.map (\t -> ( t.label, t.event ))
                    |> Expect.equal [ ( "Start work", MoveTo "doing" ), ( "Skip", MoveTo "done" ) ]
        , test "a free project offers a move to every other status" <|
            \_ ->
                machine "free" "doing"
                    |> List.map .label
                    |> Expect.equal [ "Move to To do", "Move to Done" ]
        , test "a free project in Norwegian says Flytt til" <|
            \_ ->
                Workflow.toMachine Locale.nb { mode = "free", statuses = statuses, transitions = [], current = "todo" }
                    |> .transitions
                    |> List.map .label
                    |> Expect.equal [ "Flytt til In progress", "Flytt til Done" ]
        , test "the machine keeps every status and the current one" <|
            \_ ->
                Workflow.toMachine Locale.en { mode = "strict", statuses = statuses, transitions = transitions, current = "doing" }
                    |> (\m -> ( List.length m.states, m.current ))
                    |> Expect.equal ( 3, "doing" )
        , test "a status with no way out has no events" <|
            \_ ->
                machine "strict" "nowhere" |> Expect.equal []
        , test "the history says who changed what, in English" <|
            \_ ->
                Copy.Activity.line Locale.en identity names
                    |> Expect.equal "Mia changed priority from High to Urgent"
        , test "the history says it in Norwegian" <|
            \_ ->
                Copy.Activity.line Locale.nb identity names
                    |> Expect.equal "Mia endret prioritet fra Høy til Haster"
        , test "a status is shown by the project's name for it" <|
            \_ ->
                Copy.Activity.line Locale.en (\key -> "Name of " ++ key) { names | field = "status", old = "todo", new = "doing" }
                    |> Expect.equal "Mia changed status from Name of todo to Name of doing"
        , test "an undone change and a reopened issue have their own sentences" <|
            \_ ->
                [ Copy.Activity.line Locale.en identity { names | kind = "undone", field = "status", new = "todo" }
                , Copy.Activity.line Locale.nb identity { names | kind = "reopened" }
                ]
                    |> Expect.equal [ "Mia undid the change of status (back to todo)", "Mia gjenåpnet saken" ]
        ]
