module Page.Dashboard exposing (view)

{-| The dashboard: counts, compliance and the queues. The retry message is Main's.
-}

import Api
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme


view : Context -> Remote Api.Dashboard -> msg -> Html msg
view context dashboard retry =
    let
        settings =
            context.settings

        user =
            context.user

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title (Copy.dashboardTitle l), PageHeader.subtitle (Copy.welcome l user.name) ]
        , Layout.stack [ Layout.gap 16, Layout.id "dashboard-body" ]
            (RemoteView.view
                [ RemoteView.onRetry retry, RemoteView.id "dashboard-region", RemoteView.loadingLabel (Locale.pick l { nb = "Laster oversikt", en = "Loading dashboard" }), RemoteView.settings settings ]
                dashboard
                (body settings)
            )
        ]


body : Settings -> Api.Dashboard -> List (Html msg)
body settings d =
    let
        l =
            Settings.locale settings

        percent value =
            String.fromInt (round value) ++ " %"
    in
    [ Layout.grid [ Layout.minColumn 200, Layout.gap 16 ]
        [ Stat.view [ Stat.label (Copy.openTickets l), Stat.int d.open, Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.breachedTickets l), Stat.int d.breached, Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.atRiskTickets l), Stat.int d.atRisk, Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.unassignedTickets l), Stat.int d.unassigned, Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.firstResponseRate l), Stat.value (percent d.firstResponseCompliance), Stat.settings settings ]
        , Stat.view [ Stat.label (Copy.resolutionRate l), Stat.value (percent d.resolutionCompliance), Stat.settings settings ]
        ]
    , Card.view [ Card.title (Copy.queuesTitle l) ]
        [ DescriptionList.view [ DescriptionList.settings settings, DescriptionList.bordered ]
            (List.map
                (\q ->
                    DescriptionList.html q.name
                        (Layout.row [ Layout.gap 8 ]
                            [ Text.text (String.fromInt q.open ++ " " ++ String.toLower (Copy.openTickets l))
                            , if q.breached > 0 then
                                Badge.status Theme.Danger (String.fromInt q.breached ++ " " ++ String.toLower (Copy.breachedTickets l))

                              else
                                Html.text ""
                            ]
                        )
                )
                d.queues
            )
        ]
    ]
