module Showcase.ProcessOptions exposing (klarStateMachine, klarWorkflowBuilder, klarWorkflowNode, klarWorkflowRun)

import Klar.Settings as Settings
import Klar.StateMachine as KlarStateMachine
import Klar.Theme as Theme
import Klar.WorkflowBuilder as KlarWorkflowBuilder
import Klar.WorkflowNode as KlarWorkflowNode
import Klar.WorkflowRun as KlarWorkflowRun
import Showcase.Config as Config exposing (Config)
import Showcase.Sample as Sample


settingsChoice : String -> Maybe Settings.Settings
settingsChoice value =
    Config.choice [ ( "Compact", Settings.withDensity Theme.Compact Sample.settings ), ( "Normal", Sample.settings ), ( "Comfortable", Settings.withDensity Theme.Comfortable Sample.settings ), ( "Mac keyboard", Settings.withPlatform Settings.mac Sample.settings ) ] value


klarWorkflowNode : Config -> List (KlarWorkflowNode.Attribute msg) -> List (KlarWorkflowNode.Attribute msg)
klarWorkflowNode config original =
    original
        ++ List.filterMap identity
            [ Config.get config "WorkflowNode" "settings" |> Maybe.andThen settingsChoice |> Maybe.map KlarWorkflowNode.settings
            , Config.get config "WorkflowNode" "selected" |> Maybe.andThen (\value -> Just (value == "True") |> Maybe.map KlarWorkflowNode.selected)
            , Config.get config "WorkflowNode" "status" |> Maybe.andThen (\value -> Just value |> Maybe.map KlarWorkflowNode.status)
            , Config.get config "WorkflowNode" "detail" |> Maybe.andThen (\value -> Just value |> Maybe.map KlarWorkflowNode.detail)
            ]


klarWorkflowBuilder : Config -> List (KlarWorkflowBuilder.Attribute id msg) -> List (KlarWorkflowBuilder.Attribute id msg)
klarWorkflowBuilder config original =
    original
        ++ List.filterMap identity
            [ Config.get config "WorkflowBuilder" "id" |> Maybe.map KlarWorkflowBuilder.id
            , Config.get config "WorkflowBuilder" "settings" |> Maybe.andThen settingsChoice |> Maybe.map KlarWorkflowBuilder.settings
            , Config.get config "WorkflowBuilder" "readOnly" |> Maybe.andThen (\value -> Just (value == "True") |> Maybe.map KlarWorkflowBuilder.readOnly)
            ]


klarWorkflowRun : Config -> List (KlarWorkflowRun.Attribute id msg) -> List (KlarWorkflowRun.Attribute id msg)
klarWorkflowRun config original =
    original
        ++ List.filterMap identity
            [ Config.get config "WorkflowRun" "settings" |> Maybe.andThen settingsChoice |> Maybe.map KlarWorkflowRun.settings
            , Config.get config "WorkflowRun" "id" |> Maybe.andThen (\value -> Just value |> Maybe.map KlarWorkflowRun.id)
            ]


klarStateMachine : Config -> List (KlarStateMachine.Attribute event msg) -> List (KlarStateMachine.Attribute event msg)
klarStateMachine config original =
    original
        ++ List.filterMap identity
            [ Config.get config "StateMachine" "settings" |> Maybe.andThen settingsChoice |> Maybe.map KlarStateMachine.settings
            ]
