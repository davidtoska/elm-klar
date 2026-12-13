module Page.Gallery.Processes exposing (Model, Msg, init, leave, subscriptions, update, view)

{-| Isolated workflow component demonstrations, without simulated transport.
-}

import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.Workflow as Workflow
import Klar.Workflow.Codec as Codec
import Klar.Workflow.Engine as Engine
import Klar.WorkflowBuilder as Builder
import Klar.WorkflowNode as Node
import Klar.WorkflowRun as Runner
import Showcase.Config exposing (Config)
import Showcase.Doc as Doc
import Showcase.ProcessOptions as Options
import Showcase.Workflows as Samples


type alias Model =
    { definition : Workflow.Definition String, selected : Maybe String, run : Maybe (Engine.Run String), machine : Machine.Machine String }


type Msg
    = Change (Workflow.Definition String)
    | Select String
    | Start
    | Complete
    | Choose String
    | Event String


init : ( Model, Cmd Msg )
init =
    ( { definition = Samples.membership, selected = Nothing, run = localRun Samples.membership, machine = Samples.lifecycle }, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    ( case msg of
        Change definition ->
            { model | definition = definition }

        Select id ->
            { model | selected = Just id }

        Start ->
            { model | run = localRun model.definition }

        Complete ->
            { model | run = Maybe.map (Engine.complete (Encode.string "Explicit local result")) model.run }

        Choose label ->
            { model | run = Maybe.map (Engine.choose label "Website visitor") model.run }

        Event event ->
            { model | machine = Machine.transition event model.machine |> Maybe.withDefault model.machine }
    , Cmd.none
    )


view : Config -> Settings -> Locale -> Model -> Html Msg
view config _ locale model =
    Doc.configuredPage config
        { title = "Workflows", description = "Edit a definition and advance its pure execution state explicitly. Persistent application workflows live in Kitchen Sink." }
        [ componentSection config
            [ "Workflow", "Workflow.Codec", "Workflow.Engine", "WorkflowBuilder" ]
            "Workflow builder"
            "Select and edit nodes. Starting a run freezes the definition."
            [ Builder.view Ids.string (Options.klarWorkflowBuilder config [ Builder.settings (Settings.withLocale locale Settings.default), Builder.selected model.selected, Builder.onSelect Select, Builder.onChange Change ]) model.definition
            , Button.view [ Button.onClick Start ] "Start local run"
            , Text.codeBlock (Encode.encode 2 (Codec.encode Ids.string model.definition))
            ]
        , componentSection config
            [ "WorkflowRun" ]
            "Run inspector"
            "Each transition is an explicit local action."
            [ Button.view [ Button.onClick Start ] "Restart local run"
            , case model.run of
                Nothing ->
                    Text.paragraph "Start a local run in the builder."

                Just run ->
                    Layout.stack [ Layout.gap 3 ]
                        [ Runner.view (Options.klarWorkflowRun config [ Runner.settings (Settings.withLocale locale Settings.default), Runner.onSelect Select ]) run
                        , Button.view [ Button.onClick Complete ] "Complete current step"
                        , Layout.row [ Layout.gap 2, Layout.wrap ] (List.map (\edge -> Button.view [ Button.onClick (Choose edge.label) ] edge.label) (Engine.available run))
                        ]
            ]
        , componentSection config
            [ "WorkflowNode" ]
            "Node vocabulary"
            "The standard workflow node kinds."
            [ Layout.grid [ Layout.minColumn 220, Layout.gap 3 ] (List.map (\kind -> Node.view (Options.klarWorkflowNode config [ Node.settings (Settings.withLocale locale Settings.default) ]) (Workflow.node (Workflow.kindKey kind) kind (Workflow.kindLabel locale kind))) Workflow.kinds) ]
        , componentSection config
            [ "StateMachine" ]
            "State machine"
            "Only valid events advance the state."
            [ Machine.view (Options.klarStateMachine config [ Machine.settings (Settings.withLocale locale Settings.default), Machine.onTransition Event ]) model.machine ]
        ]


localRun : Workflow.Definition String -> Maybe (Engine.Run String)
localRun definition =
    Engine.start "component-run" definition Dict.empty |> Result.toMaybe


componentSection : Config -> List String -> String -> String -> List (Html msg) -> Html msg
componentSection config names title description children =
    Doc.configuredSection config
        names
        title
        description
        [ Doc.example { title = title, description = Nothing, code = Nothing }
            (Layout.stack [ Layout.gap 3 ] children)
        ]


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none


leave : Model -> Model
leave =
    identity
