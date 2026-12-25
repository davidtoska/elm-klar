module Page.Process exposing (add, decode, encodeEdges, encodeNodes, view)

{-| The workflow builder on a workflow definition's action form: the nodes and edges are
two text fields of the action, decoded here into a `Workflow.Definition` and encoded back.
What an action step does (record-evidence, reserve, place, send or match) stands in its state, a JSON
object, where the builder lets the planner change it.
-}

import Copy.Record as T
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Workflow as Workflow
import Klar.WorkflowBuilder as WorkflowBuilder


{-| The builder for the raw `nodes` and `edges` field values.
-}
view :
    { selected : Maybe String
    , onSelect : String -> msg
    , onChange : Workflow.Definition String -> msg
    , onAdd : Workflow.Kind -> msg
    , locale : Locale
    }
    -> String
    -> String
    -> Html msg
view config rawNodes rawEdges =
    let
        settings =
            Settings.withLocale config.locale Settings.default

        definition =
            decode rawNodes rawEdges
    in
    Layout.stack [ Layout.gap 3 ]
        [ if List.isEmpty (Workflow.validate definition) then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.id "process-unfinished", Alert.settings settings ] (T.unfinishedProcess config.locale)
        , WorkflowBuilder.view Ids.string [ WorkflowBuilder.id "process-builder", WorkflowBuilder.selected config.selected, WorkflowBuilder.onSelect config.onSelect, WorkflowBuilder.onChange config.onChange, WorkflowBuilder.onAdd config.onAdd, WorkflowBuilder.settings settings ] definition
        ]


{-| The raw fields with one more step at the end, joined to the step before it.
-}
add : Locale -> String -> Workflow.Kind -> String -> String -> Workflow.Definition String
add locale id kind rawNodes rawEdges =
    let
        definition =
            decode rawNodes rawEdges

        node =
            Workflow.node id kind (Workflow.kindLabel locale kind)

        way =
            List.reverse definition.nodes |> List.head |> Maybe.map (\previous -> [ Workflow.edge previous.id id "" ]) |> Maybe.withDefault []
    in
    { definition | nodes = definition.nodes ++ [ { node | outputKey = outputOf (Workflow.kindKey kind) id } ], edges = definition.edges ++ way }


{-| The name an AI step's answer gets until somebody gives it a better one: its own id.
-}
outputOf : String -> String -> String
outputOf kind id =
    if kind == Workflow.kindKey Workflow.ai then
        id

    else
        ""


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
    let
        optional key fallback =
            D.oneOf [ D.field key D.string, D.succeed fallback ]

        start id kind title =
            Workflow.node id (List.filter (\k -> kindKey k == kind) Workflow.kinds |> List.head |> Maybe.withDefault Workflow.task) title

        withRole node role instructions seconds =
            { node | approverRole = role, performerRole = role, instructions = instructions, waitSeconds = seconds }

        withKeys node kind =
            D.map3 (\state input output -> { node | state = state, inputKey = input, outputKey = output })
                (optional "action" recordEvidence |> D.andThen (stateOf kind >> optional "state"))
                (optional "inputKey" "")
                (optional "outputKey" (outputOf kind node.id))
    in
    D.map3 start (D.field "id" D.string) (D.field "kind" D.string) (D.field "label" D.string)
        |> D.andThen (\node -> D.map3 (withRole node) (optional "role" "manager") (optional "instructions" "") (D.oneOf [ D.field "waitSeconds" D.int, D.succeed 0 ]))
        |> D.andThen (\node -> withKeys node (kindKey node.kind))


recordEvidence : String
recordEvidence =
    "record-evidence"


{-| The state of a step that has none of its own: what an action step does, nothing for the others.
-}
stateOf : String -> String -> String
stateOf kind action =
    if kind == kindKey Workflow.task then
        E.encode 0 (E.object [ ( "action", E.string action ) ])

    else
        "{}"


{-| What a step does, read from its state.
-}
actionOf : Workflow.Node String -> String
actionOf node =
    D.decodeString (D.field "action" D.string) node.state |> Result.withDefault recordEvidence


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
                , ( "action", E.string (actionOf node) )
                , ( "state", E.string node.state )
                , ( "inputKey", E.string node.inputKey )
                , ( "outputKey", E.string node.outputKey )
                , ( "waitSeconds", E.int node.waitSeconds )
                ]
        )
        definition.nodes
        |> E.encode 0


encodeEdges : Workflow.Definition String -> String
encodeEdges definition =
    E.list (\edge -> E.object [ ( "from", E.string edge.from ), ( "to", E.string edge.to ), ( "label", E.string edge.label ), ( "maxVisits", Maybe.map E.int edge.maxVisits |> Maybe.withDefault E.null ) ]) definition.edges |> E.encode 0
