module WorkflowEditTest exposing (suite)

import Api.Workflow exposing (Flow)
import Dict
import Expect
import Klar.History as History
import Test exposing (Test, describe, test)
import Workflow


status : String -> String -> Bool -> Api.Workflow.Status
status key category initial =
    { key = key, name = String.toUpper key, category = category, wipLimit = Nothing, resolution = "", initial = initial }


flow : Flow
flow =
    { mode = "strict"
    , statuses = [ status "todo" "todo" True, status "doing" "doing" False, status "review" "doing" False, status "done" "done" False ]
    , transitions =
        [ { from = "todo", to = "doing", name = "Start" }
        , { from = "doing", to = "review", name = "Review" }
        , { from = "review", to = "done", name = "Approve" }
        , { from = "done", to = "todo", name = "Reopen" }
        ]
    }


suite : Test
suite =
    describe "Workflow editing (screen 18)"
        [ test "a valid workflow has no problems" <|
            \_ -> Workflow.problems flow |> Expect.equal []
        , test "a status without a way in is unreachable in strict mode only" <|
            \_ ->
                let
                    cut =
                        Workflow.setTarget "doing" "review" Nothing flow
                in
                ( Workflow.unreachable cut, Workflow.unreachable { cut | mode = "free" } )
                    |> Expect.equal ( [ "review", "done" ], [] )
        , test "removing a status takes its transitions along, and its initial mark moves" <|
            \_ ->
                Workflow.removeStatus "todo" flow
                    |> (\f -> ( List.map .key (List.filter .initial f.statuses), List.length f.transitions ))
                    |> Expect.equal ( [ "doing" ], 2 )
        , test "a done status loses its WIP limit, and a limit out of range is a problem" <|
            \_ ->
                ( Workflow.updateStatus "done" (\s -> { s | wipLimit = Just 3 }) flow |> .statuses |> List.filterMap .wipLimit
                , Workflow.updateStatus "doing" (\s -> { s | wipLimit = Just 60 }) flow |> Workflow.problems
                )
                    |> Expect.equal ( [], [ Workflow.LimitRange "doing" ] )
        , test "a new status gets a free key and is reachable only after a transition" <|
            \_ ->
                let
                    ( added, key ) =
                        Workflow.addStatus "QA" flow
                in
                ( key, Workflow.unreachable added, Workflow.unreachable (Workflow.setTarget "review" key (Just "To QA") added) )
                    |> Expect.equal ( "status_1", [ "status_1" ], [] )
        , test "undo and redo restore the exact previous workflow, step by labelled step" <|
            \_ ->
                let
                    ( added, key ) =
                        Workflow.addStatus "QA" flow

                    linked =
                        added |> Workflow.setTarget "review" key (Just "To QA") |> Workflow.setTarget key "done" (Just "Pass")

                    history =
                        History.init flow
                            |> History.record [ History.label "Add status" ] added
                            |> History.record [ History.label "Transitions" ] linked

                    undone =
                        history |> History.undo |> History.undo
                in
                ( ( History.present undone == flow, History.redoLabel undone )
                , History.present (History.redo (History.redo undone)) == linked
                )
                    |> Expect.equal ( ( True, Just "Add status" ), True )
        , test "a removed status that holds issues needs a remap; an empty one does not" <|
            \_ ->
                Workflow.removedInUse (Dict.fromList [ ( "review", 4 ), ( "doing", 0 ) ]) flow (flow |> Workflow.removeStatus "review" |> Workflow.removeStatus "doing")
                    |> Expect.equal [ ( "review", 4 ) ]
        , test "only one status is initial after setInitial" <|
            \_ ->
                Workflow.setInitial "doing" flow
                    |> .statuses
                    |> List.filter .initial
                    |> List.map .key
                    |> Expect.equal [ "doing" ]
        ]
