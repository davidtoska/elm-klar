module Page.Reports.Agents exposing (Msg, State, init, open, update, view)

{-| Report: agents (screen 26). One row per agent with tickets in the period: solved, median
first response in business hours, the shares solved with one reply and reopened, customer
satisfaction, and how many of the assistant's proposals were accepted. A row opens the
agent's tickets of the period.
-}

import Api
import Api.Ratings as Ratings
import Context exposing (Context, Out(..))
import Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Page.Dashboard exposing (ticketsRoute)
import Sla


type alias State =
    { agents : Remote (List Ratings.Agent)
    , address : String
    , table : Table.State Int
    }


type Msg
    = Got String (Result Remote.Problem (List Ratings.Agent))
    | TableMsg Table.Msg
    | OpenList String
    | Retry


init : State
init =
    { agents = Remote.NotAsked, address = "", table = Table.init "agents-report" }


open : Context -> String -> State -> ( State, Cmd Msg )
open context address state =
    ( { state | agents = Remote.refresh state.agents, address = address }
    , Api.get (Context.locale context) ("/api/reports/agents?" ++ address) Ratings.agents (Got address)
    )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case msg of
        Got address result ->
            if address /= state.address then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok agents ->
                        ( { state | agents = Remote.settle state.agents (Ok agents) }, Cmd.none, Nothing )

                    Err failure ->
                        ( { state | agents = Remote.settle state.agents (Err failure) }
                        , Cmd.none
                        , if KlarApi.sessionEnded failure then
                            Just SessionEnded

                          else
                            Nothing
                        )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, Nothing )

        OpenList query ->
            ( state, Cmd.none, Just (Go (ticketsRoute query)) )

        Retry ->
            open context state.address state |> (\( next, cmd ) -> ( next, cmd, Nothing ))


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4, Layout.id "report-agents" ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Text.headingAt 2 (Copy.p l "Løste saker" "Solved tickets")
            , Chart.barRemote
                [ Chart.id "chart-agents"
                , Chart.ariaLabel (Copy.p l "Løste saker per agent" "Solved tickets by agent")
                , Chart.settings settings
                , Chart.onRetry Retry
                , Chart.horizontal
                , Chart.valueLabels
                , Chart.emptyText (Copy.p l "Ingen saker i perioden." "No tickets in the period.")
                ]
                (Remote.map
                    (\list ->
                        Chart.byCategory (List.map .name list)
                            [ Chart.series (Copy.p l "Løst" "Solved") (List.map (.solved >> toFloat) list) ]
                    )
                    state.agents
                )
            ]
        , Layout.stack [ Layout.gap 2, Layout.id "agents-section" ]
            [ Text.headingAt 2 (Copy.p l "Per agent" "By agent")
            , Text.muted (Copy.p l "Første svar regnes i arbeidstid etter sakens SLA-avtale. Andelene er av løste saker." "First response counts business time by the ticket's SLA plan. The shares are of solved tickets.")
            , results settings state
            ]
        ]


results : Settings -> State -> Html Msg
results settings state =
    let
        l =
            Settings.locale settings

        id =
            Table.columnId

        percent part =
            Format.percent l 0 (part / 100)

        -- A share of nothing is no number.
        share whole read row =
            if whole row == 0 then
                "–"

            else
                percent (read row)
    in
    Table.view TableMsg
        [ Table.columns
            [ Table.text (id "agent") (Copy.p l "Agent" "Agent") .name [ Table.minWidth 160 ]
            , Table.int (id "tickets") (Copy.p l "Saker" "Tickets") .tickets []
            , Table.int (id "solved") (Copy.p l "Løst" "Solved") .solved []
            , Table.text (id "first")
                (Copy.p l "Første svar (median)" "First response (median)")
                (.firstResponse >> Maybe.map (Sla.workingTime l) >> Maybe.withDefault "–")
                [ Table.sortMaybeNumber (.firstResponse >> Maybe.map toFloat), Table.minWidth 150 ]
            , Table.text (id "oneTouch") (Copy.p l "Løst med ett svar" "Solved with one reply") (share .solved .oneTouch) [ Table.sortNumber .oneTouch ]
            , Table.text (id "reopened") (Copy.p l "Gjenåpnet" "Reopened") (share .solved .reopened) [ Table.sortNumber .reopened ]
            , Table.text (id "csat")
                (Copy.p l "Gode vurderinger" "Good ratings")
                (\a ->
                    if a.csat.ratings == 0 then
                        "–"

                    else
                        percent a.csat.good ++ " (" ++ String.fromInt a.csat.ratings ++ ")"
                )
                [ Table.sortNumber (.csat >> .good), Table.minWidth 130 ]
            , Table.text (id "proposals")
                (Copy.p l "Forslag godtatt" "Proposals accepted")
                (\a ->
                    if a.proposals == 0 then
                        "–"

                    else
                        Copy.p l (String.fromInt a.accepted ++ " av " ++ String.fromInt a.proposals) (String.fromInt a.accepted ++ " of " ++ String.fromInt a.proposals)
                )
                [ Table.sortNumber (.accepted >> toFloat) ]
            ]
        , Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.remote state.agents
        , Table.onRetry Retry
        , Table.onRowClick (.query >> OpenList)
        , Table.exportCsv "agents.csv"
        , Table.ariaLabel (Copy.p l "Resultat per agent" "Results by agent")
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (Copy.p l "Ingen saker i perioden" "No tickets in the period"), EmptyState.settings settings ]
        ]
        state.table
