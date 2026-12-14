module Page.Incident exposing (Model, Msg, failure, init, update, view)

{-| Screen 10: one incident and its timeline (opened, notes, status and severity changes,
assignments), oldest first, with who and when.
-}

import Api exposing (Event, Failure, Incident)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Session exposing (Context, tr)
import Time


type alias Model =
    { id : Int, data : Remote ( Incident, List Event ) }


type Msg
    = Got (Result Failure ( Incident, List Event ))
    | Reload


init : Int -> ( Model, Cmd Msg )
init id =
    load { id = id, data = Remote.Loading }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | data = Remote.refresh model.data }
    , Api.get ("/incidents/" ++ String.fromInt model.id) Api.incidentDetailDecoder Got
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got result ->
            ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            tr ctx.settings

        title =
            Remote.toMaybe model.data |> Maybe.map (Tuple.first >> .title) |> Maybe.withDefault (t "Incident" "Hendelse")
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { label = t "Incidents" "Hendelser", href = Route.toPath Route.Incidents }
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings ctx.settings ] (t "Refresh" "Oppdater") ]
            ]
        , Layout.stack [ Layout.gap 6 ]
            (RemoteView.view [ RemoteView.id "incident-detail", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.data
                (\( incident, events ) ->
                    [ Card.view [ Card.title (t "Summary" "Sammendrag"), Card.headingLevel 2 ]
                        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                            [ DescriptionList.html (t "Severity" "Alvorlighet") (Badge.status (Session.severityTone incident.severity) incident.severity)
                            , DescriptionList.html "Status" (Badge.status (Session.statusTone incident.status) incident.status)
                            , DescriptionList.text (t "Service" "Tjeneste") incident.serviceName
                            , DescriptionList.maybe (t "Commander" "Leder") incident.commander
                            , DescriptionList.text (t "Started" "Startet") (Session.timeText incident.startedAt)
                            , DescriptionList.maybe (t "Resolved" "Løst")
                                (if String.isEmpty incident.resolvedAt then
                                    Nothing

                                 else
                                    Just (Session.timeText incident.resolvedAt)
                                )
                            , DescriptionList.fullWidth (DescriptionList.text (t "Summary" "Sammendrag") incident.summary)
                            ]
                        ]
                    , Card.view [ Card.title (t "Timeline" "Tidslinje"), Card.headingLevel 2 ]
                        [ Timeline.view
                            [ Timeline.ariaLabel (t "Timeline" "Tidslinje")
                            , Timeline.headingLevel 3
                            , Timeline.emptyTitle (t "No events yet" "Ingen hendelser ennå")
                            , Timeline.settings ctx.settings
                            ]
                            (List.map (event ctx) events)
                        ]
                    ]
                )
            )
        ]


event : Context -> Event -> Timeline.Event Msg
event ctx e =
    let
        t =
            tr ctx.settings

        ( label, tone ) =
            case e.kind of
                "opened" ->
                    ( t "Opened" "Åpnet", Theme.Danger )

                "status" ->
                    ( t "Status: " "Status: " ++ e.oldValue ++ " → " ++ e.newValue, Theme.Info )

                "severity" ->
                    ( t "Severity: " "Alvorlighet: " ++ e.oldValue ++ " → " ++ e.newValue, Theme.Warning )

                "assign" ->
                    ( t "Commander: " "Leder: " ++ e.newValue, Theme.Neutral )

                "alert" ->
                    ( t "Alert fired" "Varsel utløst", Theme.Warning )

                "resolved" ->
                    ( t "Resolved" "Løst", Theme.Success )

                "note" ->
                    ( t "Note" "Notat", Theme.Neutral )

                _ ->
                    ( t "Updated" "Oppdatert", Theme.Neutral )

        base =
            Timeline.event (String.fromInt e.id) (Session.parseTime e.at |> Maybe.withDefault (Time.millisToPosix 0)) label
                |> Timeline.withTone tone

        withBody =
            if String.isEmpty e.body then
                base

            else
                Timeline.withDescription e.body base
    in
    case e.actor of
        Just name ->
            Timeline.withAuthor name withBody

        Nothing ->
            withBody
