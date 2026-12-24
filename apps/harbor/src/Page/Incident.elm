module Page.Incident exposing (Config, view)

{-| Screen 49, one incident (H31): the problem, and per batch it holds the orders and deliveries the
hold touches. The decisions are the server's actions; "Release" on a batch opens the same form with
that batch in it.
-}

import Api.Quality exposing (Held, Incident)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy.Quality as T
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customer
import Page.Incidents
import Route
import Ui


type alias Config a msg =
    { a | command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool }


view : Context -> Config a msg -> Remote Incident -> Html msg
view ctx config remote =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map .title |> Maybe.withDefault (T.incident ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "incidents"), label = T.incidents ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map (.actions >> List.filter (\a -> a.id /= "release-batch") >> List.map (actionButton ctx config)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "incident-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config))
        ]


actionButton : Context -> Config a msg -> Action -> Html msg
actionButton ctx config action =
    Button.view [ Button.secondary, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label


body : Context -> Config a msg -> Incident -> List (Html msg)
body ctx config incident =
    let
        locale =
            ctx.locale

        shown label value =
            if value == "" then
                []

            else
                [ DescriptionList.text label value ]
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone incident.status) (T.stateName locale incident.status)
        , Badge.status (Page.Incidents.severityTone incident.severity) (T.severity locale ++ ": " ++ T.severityName locale incident.severity)
        ]
    , Card.view [ Card.title (T.problem locale), Card.id "incident-problem" ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Text.paragraph incident.notes
            , DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
                (shown (T.owner locale) incident.owner
                    ++ shown (T.customer locale) incident.party
                    ++ (case incident.target of
                            Just target ->
                                [ DescriptionList.html (T.about locale) (link ctx target.kind target.id target.title) ]

                            Nothing ->
                                []
                       )
                    ++ shown (T.resolution locale) incident.resolution
                )
            ]
        ]
    , Card.view [ Card.title (T.heldBatches locale), Card.id "incident-batches" ]
        [ if List.isEmpty incident.batches then
            EmptyState.view [ EmptyState.title (T.noBatches locale), EmptyState.description (T.noBatchesHint locale), EmptyState.settings ctx.settings ]

          else
            Layout.stack [ Layout.gap 5 ] (List.map (batch ctx config incident) incident.batches)
        ]
    , Card.view [ Card.id "incident-history" ] [ Page.Customer.historyPanel ctx (T.history locale) incident.history ]
    ]


link : Context -> String -> String -> String -> Html msg
link ctx kind id label =
    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))) label


batch : Context -> Config a msg -> Incident -> Held -> Html msg
batch ctx config incident held =
    let
        locale =
            ctx.locale

        onHold =
            held.status == "quarantined"

        affected : String -> (item -> Html msg) -> List item -> List (DescriptionList.Item msg)
        affected label show items =
            if List.isEmpty items then
                []

            else
                [ DescriptionList.html label (Layout.stack [ Layout.gap 1 ] (List.map show items)) ]

        release action =
            Button.view
                [ Button.secondary
                , Button.small
                , Button.id ("release-" ++ held.id)
                , Button.disabled config.blocked
                , Button.onClick (config.command (Command.OpenAction { action | fields = List.map (withBatch held.id) action.fields }))
                , Button.settings ctx.settings
                ]
                (T.release locale)
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap ]
            [ link ctx "stock" held.id (held.number ++ " · " ++ held.product)
            , if onHold then
                Badge.status Theme.Danger (T.onHold locale)

              else
                Badge.status Theme.Success (T.released locale)
            , if onHold then
                incident.actions |> List.filter (\a -> a.id == "release-batch") |> List.head |> Maybe.map release |> Maybe.withDefault (Html.text "")

              else
                Html.text ""
            ]
        , DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (T.warehouse locale) held.warehouse
            , DescriptionList.text (T.onHand locale) (String.fromInt held.onHand)
            , DescriptionList.text (T.reserved locale) (String.fromInt held.reserved)
            ]
        , if List.isEmpty held.reservations && List.isEmpty held.shipments then
            Text.caption (T.noneAffected locale)

          else
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                (affected (T.affectedOrders locale) (\r -> link ctx "orders" r.order (String.fromInt r.quantity ++ " · " ++ r.title)) held.reservations
                    ++ affected (T.affectedShipments locale) (\s -> link ctx "shipments" s.id s.title) held.shipments
                )
        ]


withBatch : String -> Api.Records.Field -> Api.Records.Field
withBatch id field =
    if field.key == "batch" then
        { field | value = id }

    else
        field
