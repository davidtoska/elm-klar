module Page.Inbox.Detail exposing (alert, incident)

{-| The pane of the alert inbox (screen 10) under its buttons: the alerts of an incident, or an alert against its rule.
-}

import Api.Alerts exposing (RuleDetail)
import Api.Inbox as Inbox exposing (Row)
import Api.Telemetry exposing (Query)
import Context exposing (Context)
import Copy.Alerts as AlertCopy
import Copy.Inbox as Copy
import Html exposing (Html)
import Klar.Chart as Chart
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Route
import Ui
import Ui.Rules as Rules


incident : Context -> Row -> Inbox.Incident -> List (Html msg)
incident ctx row held =
    let
        l =
            Settings.locale ctx.settings
    in
    [ case held.ackedBy of
        Just name ->
            Text.muted (Copy.heldBy l name)

        Nothing ->
            Html.text ""
    , Text.strong (Copy.pageAlerts l)
    , if List.isEmpty row.alerts then
        Text.muted (Copy.alertCount l 0)

      else
        DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (List.map
                (\a ->
                    DescriptionList.html (a.serviceName ++ ", " ++ Ui.timeText ctx.settings a.at)
                        (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.AlertRule a.ruleId))) a.ruleName)
                )
                row.alerts
            )
    ]


{-| What was measured, the rule in words, its metric against the threshold and the runbook.
-}
alert : Context -> msg -> Row -> Remote RuleDetail -> Remote Query -> List (Html msg)
alert ctx retry row rule metric =
    let
        l =
            Settings.locale ctx.settings
    in
    [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
        (DescriptionList.text (AlertCopy.filterAction l)
            (if row.action == "page" then
                Copy.pagedAway l

             else
                Copy.notifyOnly l
            )
            :: List.map (\( name, value ) -> DescriptionList.text (Copy.measured l (AlertCopy.metricName l name)) (valueText l name value)) row.values
        )
    , Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "inbox-rule", RemoteView.onRetry retry, RemoteView.settings ctx.settings ]
            rule
            (\d ->
                Text.paragraph (Rules.describeCondition l d.row)
                    :: chart ctx retry d metric
                    ++ (if String.isEmpty d.row.runbookMd then
                            []

                        else
                            [ Text.strong (AlertCopy.runbookHeading l)
                            , Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] d.row.runbookMd
                            ]
                       )
            )
        )
    ]


chart : Context -> msg -> RuleDetail -> Remote Query -> List (Html msg)
chart ctx retry d metric =
    let
        l =
            Settings.locale ctx.settings
    in
    case Rules.firstThreshold d.row.condition of
        Nothing ->
            []

        Just ( name, threshold ) ->
            [ Chart.lineRemote
                [ Chart.id "inbox-metric"
                , Chart.title (Copy.chartTitle l (AlertCopy.metricName l name))
                , Chart.height 200
                , Chart.onRetry retry
                , Chart.settings ctx.settings
                ]
                (Remote.map
                    (\q ->
                        Chart.byTime q.times
                            (List.map (\s -> Chart.seriesMaybe s.name s.values) q.series
                                ++ [ Chart.series (AlertCopy.thresholdName l) (List.map (\_ -> threshold) q.times) |> Chart.dashed ]
                            )
                    )
                    metric
                )
            ]


valueText : Locale -> String -> Float -> String
valueText l name value =
    if String.startsWith "latency" name then
        Format.decimal l 0 value ++ " ms"

    else if List.member name [ "error_rate", "cpu", "memory", "saturation" ] then
        Format.decimal l 1 value ++ " %"

    else
        Format.decimalUpTo l 1 value
