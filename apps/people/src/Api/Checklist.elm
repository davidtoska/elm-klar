module Api.Checklist exposing
    ( DefEdge
    , DefNode
    , Definition
    , Detail
    , NodeInfo
    , RunRow
    , Step
    , Task
    , definitionDecoder
    , detailDecoder
    , rowsDecoder
    , toWorkflow
    )

{-| Checklist runs as the server sends them (plan 3.2, 6): the definition is the app's own
JSON, the status of every node comes with the run, so the client draws the process
without replaying anything.
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)
import Klar.Locale as Locale exposing (Locale)
import Klar.Workflow as Workflow
import Time


type alias RunRow =
    { id : Int
    , employeeId : Int
    , employeeName : String
    , kind : String
    , anchorDate : String
    , status : String
    , activeNode : String
    , stageEn : String
    , stageNb : String
    , total : Int
    , done : Int
    , overdue : Int
    , nextOwner : String
    , nextDue : String
    }


type alias Task =
    { id : Int
    , nodeId : String
    , itemId : String
    , titleEn : String
    , titleNb : String
    , owner : String
    , assigneeId : Int
    , assigneeName : String
    , dueDate : String
    , kind : String
    , param : String
    , status : String
    , doneByName : String
    , doneAt : Maybe Time.Posix
    , note : String
    , overdue : Bool
    , canAct : Bool
    }


type alias NodeInfo =
    { id : String, status : String, visits : Int, openTasks : Int }


type alias Step =
    { seq : Int, nodeId : String, outcome : String, label : String, byName : String }


type alias DefNode =
    { id : String, kind : String, titleEn : String, titleNb : String }


type alias DefEdge =
    { from : String, to : String, label : String, maxVisits : Maybe Int }


type alias Definition =
    { nodes : List DefNode, edges : List DefEdge }


type alias Detail =
    { id : Int
    , employeeId : Int
    , employeeName : String
    , kind : String
    , anchorDate : String
    , status : String
    , activeNode : String
    , canManage : Bool
    , canDecide : Bool
    , definition : Definition
    , nodes : List NodeInfo
    , steps : List Step
    , tasks : List Task
    , exits : List String
    }


rowDecoder : Decoder RunRow
rowDecoder =
    D.succeed RunRow
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "anchorDate" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "activeNode" D.string)
        |> andMap (D.field "stageEn" D.string)
        |> andMap (D.field "stageNb" D.string)
        |> andMap (D.field "total" D.int)
        |> andMap (D.field "done" D.int)
        |> andMap (D.field "overdue" D.int)
        |> andMap (D.field "nextOwner" D.string)
        |> andMap (D.field "nextDue" D.string)


{-| The list answer of `/checklists` and `/employees/{id}/checklists`.
-}
rowsDecoder : Decoder (Api.Page RunRow)
rowsDecoder =
    D.oneOf
        [ Api.pageDecoder rowDecoder
        , D.map (\rows -> { items = rows, total = List.length rows, page = 1, pageSize = List.length rows }) (D.field "items" (D.list rowDecoder))
        ]


taskDecoder : Decoder Task
taskDecoder =
    D.succeed Task
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "nodeId" D.string)
        |> andMap (D.field "itemId" D.string)
        |> andMap (D.field "titleEn" D.string)
        |> andMap (D.field "titleNb" D.string)
        |> andMap (D.field "owner" D.string)
        |> andMap (D.field "assigneeId" D.int)
        |> andMap (D.field "assigneeName" D.string)
        |> andMap (D.field "dueDate" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "param" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "doneByName" D.string)
        |> andMap (D.field "doneAt" (D.nullable Api.moment))
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "overdue" D.bool)
        |> andMap (D.field "canAct" D.bool)


nodeInfoDecoder : Decoder NodeInfo
nodeInfoDecoder =
    D.map4 NodeInfo (D.field "id" D.string) (D.field "status" D.string) (D.field "visits" D.int) (D.field "openTasks" D.int)


stepDecoder : Decoder Step
stepDecoder =
    D.map5 Step (D.field "seq" D.int) (D.field "nodeId" D.string) (D.field "outcome" D.string) (D.field "label" D.string) (D.field "byName" D.string)


{-| The definition JSON of a template or a run.
-}
definitionDecoder : Decoder Definition
definitionDecoder =
    D.map2 Definition
        (D.field "nodes"
            (D.list
                (D.map4 DefNode (D.field "id" D.string) (D.field "kind" D.string) (D.field "title_en" D.string) (D.field "title_nb" D.string))
            )
        )
        (D.field "edges"
            (D.list
                (D.map4 DefEdge
                    (D.field "from" D.string)
                    (D.field "to" D.string)
                    (D.field "label" D.string)
                    (D.oneOf [ D.field "maxVisits" (D.nullable D.int), D.succeed Nothing ])
                )
            )
        )


detailDecoder : Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "anchorDate" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "activeNode" D.string)
        |> andMap (D.field "canManage" D.bool)
        |> andMap (D.field "canDecide" D.bool)
        |> andMap (D.field "definition" definitionDecoder)
        |> andMap (D.field "nodes" (D.list nodeInfoDecoder))
        |> andMap (D.field "steps" (D.list stepDecoder))
        |> andMap (D.field "tasks" (D.list taskDecoder))
        |> andMap (D.field "exits" (D.list D.string))


{-| The definition as a `Workflow.Definition` for the read-only diagram.
-}
toWorkflow : Locale -> String -> Definition -> Workflow.Definition String
toWorkflow locale title def =
    let
        pick node =
            Locale.pick locale { nb = node.titleNb, en = node.titleEn }

        kindOf key =
            case key of
                "input" ->
                    Workflow.input

                "wait" ->
                    Workflow.wait

                "decision" ->
                    Workflow.decision

                "output" ->
                    Workflow.output

                _ ->
                    Workflow.task

        -- KLAR GAP: the library wants every connection labelled; the server's plain edges have none
        labelOf e =
            if e.label == "" then
                Locale.pick locale { nb = "Fortsett", en = "Continue" }

            else
                e.label

        edgeOf e =
            case e.maxVisits of
                Just n ->
                    Workflow.loop n e.from e.to (labelOf e)

                Nothing ->
                    Workflow.edge e.from e.to (labelOf e)
    in
    { title = title
    , ownerRole = "hr"
    , nodes = List.map (\n -> Workflow.node n.id (kindOf n.kind) (pick n)) def.nodes
    , edges = List.map edgeOf def.edges
    }
