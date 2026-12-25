module Page.Simulator exposing (Model, Msg, init, subscriptions, update, view)

{-| Screen 30, the simulator: the state of the simulated clock, the four scenarios with a service picker,
the faults that are active (each can be ended) and, for the newest injected fault, the steps from deploy to
page with their times. On a server started with a frozen clock the page also advances it a minute at a time.
-}

import Api
import Api.Catalogue as Catalogue exposing (ServiceRow)
import Api.Telemetry as Telemetry exposing (Simulator)
import Context exposing (Context, Out(..))
import Copy
import Copy.Observe as Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time
import Ui


type alias Model =
    { sim : Remote Simulator
    , services : Remote (List ServiceRow)
    , scenario : Select.State String
    , service : Select.State String
    , busy : Bool
    , counter : Int
    }


type Msg
    = GotSim (Result Api.Failure Simulator)
    | GotServices (Result Api.Failure (List ServiceRow))
    | ScenarioMsg (Select.Msg String)
    | ServiceMsg (Select.Msg String)
    | Run
    | Ran String (Result Api.Failure ())
    | Step
    | Stepped (Result Api.Failure ())
    | EndFault Int
    | Ended Int (Result Api.Failure ())
    | Focused
    | Refresh Time.Posix
    | Retry


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { sim = Remote.Loading
      , services = Remote.Loading
      , scenario = Select.init "simulator-scenario"
      , service = Select.init "simulator-service"
      , busy = False
      , counter = 0
      }
    , Cmd.batch [ fetchSim ctx, fetchServices ctx ]
    , []
    )


fetchSim : Context -> Cmd Msg
fetchSim ctx =
    Telemetry.simulator (Settings.locale ctx.settings) GotSim


fetchServices : Context -> Cmd Msg
fetchServices ctx =
    Api.get (Settings.locale ctx.settings)
        "/services?pageSize=100&sort=name&dir=asc"
        (D.field "items" (D.list Catalogue.serviceRowDecoder))
        GotServices


subscriptions : Sub Msg
subscriptions =
    Time.every 4000 Refresh


write : Context -> Model -> String -> String -> Maybe E.Value -> (Result Api.Failure () -> Msg) -> ( Model, Cmd Msg, List Out )
write ctx model method path body toMsg =
    ( { model | busy = True, counter = model.counter + 1 }
    , Api.send (Settings.locale ctx.settings) method path (ctx.keySeed ++ "-sim-" ++ String.fromInt model.counter) body (D.succeed ()) toMsg
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings

        done outs =
            ( { model | busy = False }, fetchSim ctx, outs )

        failed failure =
            if Api.endsSession failure then
                ( { model | busy = False }, Cmd.none, [ SessionEnded ] )

            else
                ( { model | busy = False }, fetchSim ctx, [ Notify Theme.Danger (Remote.title l (Api.toProblem failure) ++ pieceOf failure) ] )
    in
    case msg of
        GotSim result ->
            Api.settle model.sim result |> (\( r, ended ) -> ( { model | sim = r }, Cmd.none, endOf ended ))

        GotServices result ->
            Api.settle model.services result |> (\( r, ended ) -> ( { model | services = r }, Cmd.none, endOf ended ))

        ScenarioMsg inner ->
            Select.update inner model.scenario |> (\( s, cmd ) -> ( { model | scenario = s }, Cmd.map ScenarioMsg cmd, [] ))

        ServiceMsg inner ->
            Select.update inner model.service |> (\( s, cmd ) -> ( { model | service = s }, Cmd.map ServiceMsg cmd, [] ))

        Run ->
            case ( Select.value model.scenario, Select.value model.service ) of
                ( Just scenario, Just service ) ->
                    write ctx model "POST" "/simulator/scenarios" (Just (E.object [ ( "scenario", E.string scenario ), ( "service", E.string service ) ])) (Ran scenario)

                _ ->
                    ( model, Cmd.none, [] )

        Ran scenario (Ok ()) ->
            done [ Notify Theme.Success (Copy.scenarioStarted l (scenarioName model scenario)) ]

        Ran _ (Err failure) ->
            failed failure

        Step ->
            write ctx model "POST" "/simulator/step" (Just (E.object [ ( "steps", E.int 1 ), ( "seconds", E.int 60 ) ])) Stepped

        Stepped (Ok ()) ->
            -- the clock in the first card says it: a toast for each minute piles up over the page
            done []

        Stepped (Err failure) ->
            failed failure

        EndFault id ->
            write ctx model "POST" ("/simulator/faults/" ++ String.fromInt id ++ "/end") Nothing (Ended id)

        Ended id (Ok ()) ->
            -- the button that was pressed goes away with its row
            let
                next =
                    Remote.toMaybe model.sim |> Maybe.andThen (.faults >> Ui.neighbour .id id) |> Maybe.map (.id >> endId) |> Maybe.withDefault "simulator-scenario"
            in
            ( { model | busy = False }, Cmd.batch [ fetchSim ctx, Klar.focus next Focused ], [ Notify Theme.Success (Copy.faultEnded l) ] )

        Ended _ (Err failure) ->
            failed failure

        Focused ->
            ( model, Cmd.none, [] )

        Refresh _ ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                ( { model | sim = Remote.refresh model.sim }, fetchSim ctx, [] )

        Retry ->
            ( { model | sim = Remote.refresh model.sim }, Cmd.batch [ fetchSim ctx, fetchServices ctx ], [] )


endId : Int -> String
endId id =
    "end-fault-" ++ String.fromInt id


pieceOf : Api.Failure -> String
pieceOf failure =
    if String.isEmpty failure.message then
        ""

    else
        ": " ++ failure.message


endOf : Bool -> List Out
endOf ended =
    if ended then
        [ SessionEnded ]

    else
        []


scenarioName : Model -> String -> String
scenarioName model key =
    Remote.toMaybe model.sim |> Maybe.map (\sim -> nameIn sim key) |> Maybe.withDefault key


nameIn : Simulator -> String -> String
nameIn sim key =
    sim.scenarios |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault key


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.simulatorTitle l), PageHeader.subtitle (Copy.simulatorLead l) ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "simulator", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.sim
                (\sim -> [ state ctx sim, runCard ctx model sim, faults ctx sim, chain ctx sim ])
            )
    , overlays = []
    }


state : Context -> Simulator -> Html Msg
state ctx sim =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.stateHeading l), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 2 ]
            ([ Text.text (Copy.simModeName l sim.mode)
             , Text.caption (Copy.stateLine l (Ui.timeText ctx.settings sim.now))
             ]
                ++ (if sim.mode == "frozen" then
                        [ Text.caption (Copy.steppedHint l) ]

                    else
                        []
                   )
            )
        ]


runCard : Context -> Model -> Simulator -> Html Msg
runCard ctx model sim =
    let
        l =
            Settings.locale ctx.settings

        ready =
            Select.value model.scenario /= Nothing && Select.value model.service /= Nothing

        services =
            Remote.toMaybe model.services |> Maybe.withDefault []
    in
    Card.view [ Card.title (Copy.scenarioLabel l), Card.headingLevel 2 ]
        [ Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            ([ Select.view ScenarioMsg
                [ Select.label (Copy.scenarioLabel l)
                , Select.placeholder (Copy.pickScenario l)
                , Select.options (List.map (\( key, name ) -> Select.option key name) sim.scenarios)
                , Select.settings ctx.settings
                ]
                model.scenario
             , Select.view ServiceMsg
                [ Select.label (Copy.serviceLabel l)
                , Select.placeholder (Copy.servicePlaceholder l)
                , Select.options (List.map (\s -> Select.option s.key s.name) services)
                , Select.settings ctx.settings
                ]
                model.service
             , Button.view
                [ Button.id "run-scenario"
                , Button.primary
                , Button.icon Icon.play
                , Button.loading model.busy
                , Button.disabled (not ready || model.busy)
                , Button.onClick Run
                , Button.settings ctx.settings
                ]
                (Copy.runScenario l)
             ]
                ++ (if sim.mode == "frozen" then
                        [ Button.view
                            [ Button.id "step-clock"
                            , Button.secondary
                            , Button.icon Icon.refresh
                            , Button.disabled model.busy
                            , Button.onClick Step
                            , Button.settings ctx.settings
                            ]
                            (Copy.stepClock l)
                        ]

                    else
                        []
                   )
            )
        ]


faults : Context -> Simulator -> Html Msg
faults ctx sim =
    let
        l =
            Settings.locale ctx.settings

        row f =
            ( String.fromInt f.id
            , ListItem.view
                [ ListItem.secondary
                    ((if String.isEmpty f.scenario then
                        -- a fault of the platform itself, not one a person started
                        ""

                      else
                        nameIn sim f.scenario ++ " · "
                     )
                        ++ Copy.faultKind l f.kind
                        ++ (if f.waiting then
                                " · " ++ Copy.whenWaiting l (Ui.timeText ctx.settings f.startedAt)

                            else
                                ""
                           )
                    )
                , ListItem.trailing
                    [ if f.waiting then
                        Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] (Copy.waiting l)

                      else
                        Html.text ""
                    , Button.view
                        [ Button.small
                        , Button.secondary
                        , Button.id (endId f.id)
                        , Button.ariaLabel (Copy.endFault l ++ " " ++ f.serviceName)
                        , Button.onClick (EndFault f.id)
                        , Button.settings ctx.settings
                        ]
                        (Copy.endFault l)
                    ]
                ]
                f.serviceName
            )
    in
    Card.view [ Card.title (Copy.faultsHeading l), Card.headingLevel 2 ]
        [ if List.isEmpty sim.faults then
            Text.muted (Copy.faultsEmpty l)

          else
            ListItem.keyedList [ ListItem.ariaLabel (Copy.faultsHeading l) ] (List.map row sim.faults)
        ]


{-| The steps from deploy to page of the newest injected fault: which have happened, when, and a link to what each
made. The server leaves the deploy out for a fault that has none. `Klar.Stepper` does not fit: a step with a link is
never drawn as completed there, and neither is the last one.
-}
chain : Context -> Simulator -> Html Msg
chain ctx sim =
    let
        l =
            Settings.locale ctx.settings

        step s =
            let
                ( icon, tone, word ) =
                    if s.at == Nothing then
                        ( Icon.circle, Theme.Neutral, Copy.notYet l )

                    else
                        ( Icon.checkCircle, Theme.Success, Copy.happened l )
            in
            ( s.key
            , ListItem.view
                (List.filterMap identity
                    [ Just (ListItem.icon icon)
                    , Maybe.map (Ui.timeText ctx.settings >> ListItem.secondary) s.at
                    , Maybe.map (Route.href >> ListItem.href) (target s)
                    , Just (ListItem.trailing [ Badge.view [ Badge.tone tone, Badge.settings ctx.settings ] word ])
                    ]
                )
                (Copy.chainStep l s.key)
            )

        target s =
            case ( s.key, String.toInt s.ref ) of
                ( "rulePending", Just id ) ->
                    Just (Route.AlertRule id)

                ( "ruleFiring", Just id ) ->
                    Just (Route.AlertRule id)

                ( "incident", Just number ) ->
                    Just (Route.Incident number)

                ( "page", Just number ) ->
                    Just (Route.Incident number)

                _ ->
                    if String.isEmpty s.ref then
                        Nothing

                    else
                        Just (Route.Service s.ref)
    in
    Card.view [ Card.title (Copy.chainHeading l), Card.headingLevel 2 ]
        [ if List.isEmpty sim.chain then
            Text.muted (Copy.chainEmpty l)

          else
            ListItem.keyedList [ ListItem.ariaLabel (Copy.chainHeading l) ] (List.map step sim.chain)
        ]
