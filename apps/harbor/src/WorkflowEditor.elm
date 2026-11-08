module WorkflowEditor exposing (decode, encodeEdges, encodeNodes)

import Json.Decode as D
import Json.Encode as E
import Klar.Workflow as Workflow


decode : String -> String -> Workflow.Definition String
decode rawNodes rawEdges =
    let
        nodes =
            D.decodeString (D.list nodeDecoder) rawNodes |> Result.withDefault []

        edges =
            D.decodeString (D.list edgeDecoder) rawEdges
                |> Result.withDefault (List.map2 (\from to -> Workflow.edge from.id to.id "") nodes (List.drop 1 nodes))
    in
    { title = "Process definition", ownerRole = "manager", nodes = nodes, edges = edges }


nodeDecoder : D.Decoder (Workflow.Node String)
nodeDecoder =
    D.map7
        (\id kind title role action instructions seconds ->
            let
                node =
                    Workflow.node id (List.filter (\k -> kindKey k == kind) Workflow.kinds |> List.head |> Maybe.withDefault Workflow.task) title
            in
            { node | approverRole = role, performerRole = role, state = action, instructions = instructions, waitSeconds = seconds }
        )
        (D.field "id" D.string)
        (D.field "kind" D.string)
        (D.field "label" D.string)
        (D.oneOf [ D.field "role" D.string, D.succeed "manager" ])
        (D.oneOf [ D.field "action" D.string, D.succeed "record-evidence" ])
        (D.oneOf [ D.field "instructions" D.string, D.succeed "" ])
        (D.oneOf [ D.field "waitSeconds" D.int, D.succeed 0 ])


edgeDecoder : D.Decoder (Workflow.Edge String)
edgeDecoder =
    D.map4 (\from to label maxVisits -> { from = from, to = to, label = label, maxVisits = maxVisits })
        (D.field "from" D.string)
        (D.field "to" D.string)
        (D.field "label" D.string)
        (D.field "maxVisits" (D.nullable D.int))


kindKey : Workflow.Kind -> String
kindKey kind =
    if kind == Workflow.human then
        "review"

    else if kind == Workflow.task then
        "action"

    else
        Workflow.kindKey kind


encodeNodes : Workflow.Definition String -> String
encodeNodes definition =
    E.list
        (\node ->
            E.object
                [ ( "id", E.string node.id )
                , ( "kind", E.string (kindKey node.kind) )
                , ( "label", E.string node.title )
                , ( "instructions", E.string node.instructions )
                , ( "role"
                  , E.string
                        (if node.kind == Workflow.human then
                            node.approverRole

                         else
                            node.performerRole
                        )
                  )
                , ( "action"
                  , E.string
                        (if node.state == "" then
                            "record-evidence"

                         else
                            node.state
                        )
                  )
                , ( "waitSeconds", E.int node.waitSeconds )
                ]
        )
        definition.nodes
        |> E.encode 0


encodeEdges : Workflow.Definition String -> String
encodeEdges definition =
    E.list (\edge -> E.object [ ( "from", E.string edge.from ), ( "to", E.string edge.to ), ( "label", E.string edge.label ), ( "maxVisits", Maybe.map E.int edge.maxVisits |> Maybe.withDefault E.null ) ]) definition.edges |> E.encode 0
