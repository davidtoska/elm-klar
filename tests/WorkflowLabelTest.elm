module WorkflowLabelTest exposing (suite)

{-| A connection needs a label only where there is something to choose between.
-}

import Dict
import Expect
import Html
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Workflow as W
import Klar.Workflow.Engine as Engine
import Klar.WorkflowBuilder as Builder
import Klar.WorkflowRun as Runner
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


withEdges : List (W.Edge String) -> W.Definition String
withEdges edges =
    { title = "Leave"
    , ownerRole = "hr"
    , nodes = [ W.node "ask" W.input "Request", W.node "pack" W.task "Pack", W.node "review" W.human "Review", W.node "done" W.output "Done" ]
    , edges = edges
    }


plain : W.Definition String
plain =
    withEdges [ W.edge "ask" "pack" "", W.edge "pack" "review" " ", W.edge "review" "done" "Approve", W.loop 2 "review" "pack" "Again" ]


issues : W.Definition String -> List String
issues definition =
    List.map (W.issueText Locale.en definition) (W.validate definition)


needsNames : String -> String
needsNames title =
    title ++ ": Name every connection out of this step, each with a different name, so that they can be told apart."


suite : Test
suite =
    describe "Klar.Workflow, connections without a label"
        [ test "the only way out of a step may be blank" <|
            \_ -> issues plain |> Expect.equal []
        , test "also when it is a bounded return" <|
            \_ ->
                { title = "Loop"
                , ownerRole = "hr"
                , nodes = [ W.node "ask" W.input "Request", W.node "review" W.human "Review", W.node "done" W.output "Done", W.node "fix" W.task "Fix" ]
                , edges = [ W.edge "ask" "review" "", W.edge "review" "done" "Approve", W.edge "review" "fix" "Fix it", W.loop 2 "fix" "review" "" ]
                }
                    |> issues
                    |> Expect.equal []
        , test "two ways out with one blank are refused" <|
            \_ ->
                withEdges [ W.edge "ask" "pack" "", W.edge "pack" "review" "", W.edge "review" "done" "", W.loop 2 "review" "pack" "Again" ]
                    |> issues
                    |> Expect.equal [ needsNames "Review" ]
        , test "two ways out with the same label are refused" <|
            \_ ->
                withEdges [ W.edge "ask" "pack" "", W.edge "pack" "review" "", W.edge "review" "done" "Go", W.loop 2 "review" "pack" "Go" ]
                    |> issues
                    |> Expect.equal [ needsNames "Review" ]
        , test "a decision needs labels whatever its number of ways out" <|
            \_ ->
                { plain | nodes = List.map (\n -> { n | kind = W.decision } |> keepUnless [ "ask", "review", "done" ] n) plain.nodes }
                    |> issues
                    |> Expect.equal [ "Pack: A branch needs at least two outgoing connections.", needsNames "Pack" ]
        , test "the run follows a blank connection and records the step as completed" <|
            \_ ->
                case Engine.start "r" plain Dict.empty of
                    Ok run ->
                        run
                            |> Engine.complete Encode.null
                            |> Engine.choose "" ""
                            |> Expect.all
                                [ .active >> Expect.equal (Just "review")
                                , .attempts >> List.map .outcome >> Expect.equal [ "completed", "completed" ]
                                ]

                    Err _ ->
                        Expect.fail "the definition is valid"
        , test "the builder names the button by the destination alone" <|
            \_ ->
                Builder.view Ids.string [ Builder.onSelect identity ] plain
                    |> Expect.all
                        [ H.none [ Selector.tag "button", Selector.containing [ Selector.text " → Pack" ], Selector.containing [ Selector.text "Request" ] ]
                        , Query.fromHtml
                            >> Query.findAll [ Selector.class "klar-workflow-builder__edge" ]
                            >> Expect.all
                                [ Query.index 0 >> Query.find [ Selector.tag "button" ] >> Query.has [ Selector.exactText "Pack" ]
                                , Query.index 2 >> Query.find [ Selector.tag "button" ] >> Query.has [ Selector.exactText "Approve → Done" ]
                                ]
                        ]
        , test "a builder that only shows says where the connection goes, never an empty box" <|
            \_ ->
                Builder.view Ids.string [ Builder.selected (Just "ask") ] plain
                    |> H.inside [ Selector.class "klar-workflow-builder__connection" ] [ Selector.exactText "Pack" ]
        , test "the runner draws the arrow and the destination" <|
            \_ ->
                case Engine.start "r" plain Dict.empty of
                    Ok run ->
                        Runner.view [] run
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-workflow-run__routes" ]
                            |> Expect.all
                                [ Query.index 0 >> Query.has [ Selector.exactText "↓ Pack" ]
                                , Query.index 2 >> Query.has [ Selector.exactText "↓ Approve → Done", Selector.exactText "↰ Again → Pack · max 2" ]
                                ]

                    Err _ ->
                        Expect.fail "the definition is valid"
        ]


keepUnless : List String -> W.Node String -> W.Node String -> W.Node String
keepUnless ids old new =
    if List.member new.id ids then
        old

    else
        new
