module Page.Incident.Cards exposing (alerts, chart, responders, runbook, services, similar, suspect, tone, windowLinks)

{-| The side cards of the incident page (screen 16): responders with the result of each page, impacted
services, linked alerts, the suspect deploy, the runbooks, similar incidents and the two window links.
They only read; the actions are the page's.
-}

import Api.Incidents exposing (AlertLine, Detail, PageRow, Row, Similar, Suspect)
import Api.Telemetry exposing (Query)
import Context exposing (Context)
import Copy.Incidents as Copy
import Html exposing (Html)
import Html.Attributes
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time
import Ui
import Ui.Signals as Signals
import Url.Builder


tone : String -> Theme.Tone
tone value =
    case value of
        "sev1" ->
            Theme.Danger

        "sev2" ->
            Theme.Warning

        "sev3" ->
            Theme.Info

        "triggered" ->
            Theme.Danger

        "acknowledged" ->
            Theme.Warning

        "mitigated" ->
            Theme.Info

        "firing" ->
            Theme.Danger

        "pending" ->
            Theme.Warning

        _ ->
            Theme.Neutral


card : Context -> String -> List (Html msg) -> Html msg
card ctx title body =
    Card.view [ Card.title title, Card.headingLevel 2 ] body


link : Context -> String -> String -> Html msg
link ctx href label =
    Link.view [ Link.settings ctx.settings ] (Link.internal href) label


responders : Context -> Detail -> Html msg
responders ctx d =
    let
        l =
            Settings.locale ctx.settings

        person name =
            Layout.row [ Layout.gap 2, Layout.alignCenter ] [ Avatar.view [ Avatar.settings ctx.settings ] name, Text.text name ]

        commander =
            case d.row.commander of
                Just who ->
                    [ Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ] [ person who.name, Badge.view [ Badge.outline, Badge.settings ctx.settings ] (Copy.commander l) ] ]

                Nothing ->
                    []
    in
    card ctx
        (Copy.respondersHeading l)
        [ Layout.stack [ Layout.gap 2 ]
            (commander
                ++ (if List.isEmpty d.pages then
                        [ Text.muted (Copy.noPages l) ]

                    else
                        List.map (pageLine ctx) d.pages
                   )
            )
        ]


pageLine : Context -> PageRow -> Html msg
pageLine ctx p =
    let
        l =
            Settings.locale ctx.settings

        name =
            Maybe.map .name p.user |> Maybe.withDefault "-"
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ Avatar.view [ Avatar.settings ctx.settings ] name
        , Text.text name
        , Text.caption (Copy.pageDetail l p.level p.channel (Ui.timeText ctx.settings p.sentAt))
        , Badge.view
            [ Badge.tone
                (if p.ackedAt /= Nothing then
                    Theme.Success

                 else
                    Theme.Neutral
                )
            , Badge.outline
            , Badge.settings ctx.settings
            ]
            (Copy.pageResult l p.result (p.ackedAt /= Nothing))
        ]


services : Context -> Detail -> Html msg
services ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    card ctx
        (Copy.servicesHeading l)
        [ Layout.stack [ Layout.gap 1 ] (List.map (\s -> link ctx (Route.href (Route.Service s.key)) s.name) d.services) ]


alerts : Context -> Detail -> Html msg
alerts ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    card ctx
        (Copy.alertsHeading l)
        [ if List.isEmpty d.alerts then
            Text.muted (Copy.noAlerts l d.row.source)

          else
            Layout.stack [ Layout.gap 2 ] (List.map (alertLine ctx) d.alerts)
        ]


alertLine : Context -> AlertLine -> Html msg
alertLine ctx a =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ if ctx.can "alert.read" then
            link ctx (Route.href (Route.AlertRule a.ruleId)) a.ruleName

          else
            Text.text a.ruleName
        , Text.caption a.serviceName
        , Badge.view [ Badge.tone (tone a.state), Badge.dot, Badge.settings ctx.settings ] (Copy.alertState l a.state)
        ]


suspect : Context -> Detail -> Html msg -> Html msg
suspect ctx d rollback =
    let
        l =
            Settings.locale ctx.settings
    in
    case d.suspect of
        Nothing ->
            Html.text ""

        Just s ->
            card ctx
                (Copy.suspectHeading l)
                [ Layout.stack [ Layout.gap 1, Layout.alignStart ]
                    [ Link.view [ Link.id "suspect-deploy", Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service s.serviceKey))) (s.serviceName ++ " " ++ s.versionTag)
                    , Text.caption (Copy.suspectDetail l s.minutesBefore (Maybe.map .name s.author |> Maybe.withDefault "-") (Ui.timeText ctx.settings s.at))
                    , if s.rolledBack then
                        Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] (Copy.rolledBack l)

                      else
                        rollback
                    ]
                ]


runbook : Context -> Detail -> Html msg
runbook ctx d =
    let
        l =
            Settings.locale ctx.settings

        one rb =
            Layout.stack [ Layout.gap 1 ]
                ((if String.isEmpty rb.markdown then
                    []

                  else
                    [ Text.caption rb.title, Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] rb.markdown ]
                 )
                    ++ (if String.isEmpty rb.url then
                            []

                        else
                            [ Text.caption (Copy.runbookOf l rb.title), Text.text rb.url ]
                       )
                )
    in
    card ctx
        (Copy.runbookHeading l)
        [ if List.isEmpty d.runbooks then
            Text.muted (Copy.noRunbook l)

          else
            Layout.stack [ Layout.gap 3 ] (List.map one d.runbooks)
        ]


similar : Context -> Detail -> Html msg
similar ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    card ctx
        (Copy.similarHeading l)
        [ if List.isEmpty d.similar then
            Text.muted (Copy.noSimilar l)

          else
            Layout.stack [ Layout.gap 2 ] (List.map (similarLine ctx) d.similar)
        ]


similarLine : Context -> Similar -> Html msg
similarLine ctx s =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 0 ]
        [ link ctx (Route.href (Route.Incident s.number)) (Copy.label s.number ++ " " ++ s.title)
        , Text.caption
            (case s.resolvedAt of
                Just resolved ->
                    Copy.similarResolved l (Format.duration l (Time.posixToMillis resolved - Time.posixToMillis s.openedAt))

                Nothing ->
                    Copy.statusName l s.status
            )
        ]


{-| "Logs in this window" and "Metrics in this window": 30 minutes before the incident opened to 30 minutes after it
resolved (or after now, while it is open).
-}
windowLinks : Context -> Row -> Html msg
windowLinks ctx row =
    let
        l =
            Settings.locale ctx.settings

        halfHour =
            30 * 60 * 1000

        since =
            Time.posixToMillis row.openedAt - halfHour

        until =
            (Maybe.map Time.posixToMillis row.resolvedAt |> Maybe.withDefault (Time.posixToMillis (Signals.nowOf ctx.settings))) + halfHour

        window =
            [ Url.Builder.int "since" since, Url.Builder.int "until" until ]
    in
    card ctx
        (Copy.windowHeading l)
        [ Layout.stack [ Layout.gap 1 ]
            [ if ctx.can "logs.read" then
                Html.a [ Html.Attributes.id "window-logs", Html.Attributes.href ("/logs" ++ Url.Builder.toQuery window) ] [ Text.text (Copy.logsInWindow l) ]

              else
                Html.text ""
            , Html.a [ Html.Attributes.id "window-metrics", Html.Attributes.href ("/services/" ++ row.service.key ++ Url.Builder.toQuery window) ] [ Text.text (Copy.metricsInWindow l) ]
            ]
        ]


{-| The error rate of the primary service from one hour before the incident opened. Metrics are kept 90 days: an
older incident says so instead of drawing an empty chart.
-}
chart : Context -> Detail -> Remote Query -> msg -> Html msg
chart ctx d remote retry =
    let
        l =
            Settings.locale ctx.settings

        title =
            Copy.chartHeading l d.row.service.name
    in
    card ctx
        title
        [ if Time.posixToMillis (Signals.nowOf ctx.settings) - Time.posixToMillis d.row.openedAt > 90 * 86400000 then
            Text.muted (Copy.metricsGone l)

          else
            Signals.lineView ctx.settings { id = "incident-chart", title = title, unit = "%", retry = retry, onPick = Nothing } "" remote
        ]
