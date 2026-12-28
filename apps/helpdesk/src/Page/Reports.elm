module Page.Reports exposing (Kind(..), Msg, State, init, kindOf, open, update, view)

{-| The reports (screens 23 to 26) on their common frame: the period and the queue are in
the address, the frame's controls change the address, and the report loads when the address
is entered. `Page.Reports.Sla`, `Volume`, `Csat` and
`Agents` hold what each draws.
-}

import Api
import Api.Tickets as Tickets exposing (QueueInfo)
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Page.Reports.Agents as Agents
import Page.Reports.Csat as Csat
import Page.Reports.Frame as Frame
import Page.Reports.Sla as Sla
import Page.Reports.Volume as Volume
import Route


type Kind
    = SlaReport
    | VolumeReport
    | CsatReport
    | AgentsReport


type alias State =
    { frame : Frame.State
    , sla : Sla.State
    , volume : Volume.State
    , csat : Csat.State
    , agents : Agents.State
    , queues : List QueueInfo
    }


type Msg
    = FrameMsg Frame.Msg
    | SlaMsg Sla.Msg
    | VolumeMsg Volume.Msg
    | CsatMsg Csat.Msg
    | AgentsMsg Agents.Msg
    | GotQueues (Result Remote.Problem (List QueueInfo))


init : State
init =
    { frame = Frame.init "report-period"
    , sla = Sla.init
    , volume = Volume.init
    , csat = Csat.init
    , agents = Agents.init
    , queues = []
    }


{-| The report a route shows (the volume report for any other route).
-}
kindOf : Route.Route -> Kind
kindOf r =
    case r of
        Route.ReportSla _ ->
            SlaReport

        Route.ReportCsat _ ->
            CsatReport

        Route.ReportAgents _ ->
            AgentsReport

        _ ->
            VolumeReport


route : Kind -> String -> Route.Route
route kind address =
    case kind of
        SlaReport ->
            Route.ReportSla address

        VolumeReport ->
            Route.ReportVolume address

        CsatReport ->
            Route.ReportCsat address

        AgentsReport ->
            Route.ReportAgents address


{-| Enter a report with the query of its address.
-}
open : Context -> Kind -> String -> State -> ( State, Cmd Msg )
open context kind address state =
    let
        frame =
            Frame.open context.settings state.queues address state.frame

        query =
            Frame.query frame

        ( next, cmd ) =
            case kind of
                SlaReport ->
                    Sla.open context query state.sla |> Tuple.mapBoth (\s -> { state | frame = frame, sla = s }) (Cmd.map SlaMsg)

                VolumeReport ->
                    Volume.open context query state.volume |> Tuple.mapBoth (\s -> { state | frame = frame, volume = s }) (Cmd.map VolumeMsg)

                CsatReport ->
                    Csat.open context query state.csat |> Tuple.mapBoth (\s -> { state | frame = frame, csat = s }) (Cmd.map CsatMsg)

                AgentsReport ->
                    Agents.open context query state.agents |> Tuple.mapBoth (\s -> { state | frame = frame, agents = s }) (Cmd.map AgentsMsg)
    in
    ( next, Cmd.batch [ cmd, Api.get (Context.locale context) "/api/queues" Tickets.queue GotQueues ] )


update : Context -> Kind -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context kind msg state =
    case msg of
        FrameMsg inner ->
            let
                ( frame, cmd, changed ) =
                    Frame.update context.settings inner state.frame
            in
            ( { state | frame = frame }
            , Cmd.map FrameMsg cmd
            , Maybe.map (route kind >> Address) changed
            )

        SlaMsg inner ->
            Sla.update context inner state.sla
                |> (\( s, cmd, out ) -> ( { state | sla = s }, Cmd.map SlaMsg cmd, out ))

        VolumeMsg inner ->
            Volume.update context inner state.volume
                |> (\( s, cmd, out ) -> ( { state | volume = s }, Cmd.map VolumeMsg cmd, out ))

        CsatMsg inner ->
            Csat.update context inner state.csat
                |> (\( s, cmd, out ) -> ( { state | csat = s }, Cmd.map CsatMsg cmd, out ))

        AgentsMsg inner ->
            Agents.update context inner state.agents
                |> (\( s, cmd, out ) -> ( { state | agents = s }, Cmd.map AgentsMsg cmd, out ))

        GotQueues (Ok queues) ->
            let
                frame =
                    state.frame
            in
            ( { state | queues = queues, frame = { frame | queues = queues } }, Cmd.none, Nothing )

        GotQueues (Err failure) ->
            ( state
            , Cmd.none
            , if KlarApi.sessionEnded failure then
                Just SessionEnded

              else
                Nothing
            )


view : Settings -> Kind -> State -> Html Msg
view settings kind state =
    let
        l =
            Settings.locale settings

        ( title, subtitle ) =
            case kind of
                SlaReport ->
                    ( Copy.p l "Rapport: SLA-overholdelse" "Report: SLA compliance"
                    , Copy.p l "Saker opprettet i perioden: overholdt, brutt og brutt nå." "Tickets created in the period: met, missed and breached now."
                    )

                VolumeReport ->
                    ( Copy.p l "Rapport: volum og kontaktårsaker" "Report: volume and contact reasons"
                    , Copy.p l "Opprettet, løst og restanse, og hva kundene tar kontakt om." "Created, solved and backlog, and what customers contact us about."
                    )

                CsatReport ->
                    ( Copy.p l "Rapport: kundetilfredshet" "Report: customer satisfaction"
                    , Copy.p l "Vurderinger av saker opprettet i perioden." "Ratings of the tickets created in the period."
                    )

                AgentsReport ->
                    ( Copy.p l "Rapport: agenter" "Report: agents"
                    , Copy.p l "Saker opprettet i perioden, etter hvem de er tildelt." "Tickets created in the period, by who they are assigned to."
                    )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title title, PageHeader.subtitle subtitle ]
        , Frame.view settings state.frame |> Html.map FrameMsg
        , case kind of
            SlaReport ->
                Sla.view settings state.sla |> Html.map SlaMsg

            VolumeReport ->
                Volume.view settings state.volume |> Html.map VolumeMsg

            CsatReport ->
                Csat.view settings state.csat |> Html.map CsatMsg

            AgentsReport ->
                Agents.view settings state.agents |> Html.map AgentsMsg
        ]
