module Page.Blocks.KpiGrid exposing (view)

{-| A grid of key figures for the top of a dashboard: four tiles with the change
since last month and a trend line, and a goal shown as a ring.
-}

import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))


view : Settings -> Html msg
view settings =
    Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
        [ Stat.view
            [ Stat.label "Revenue"
            , Stat.abbreviated 1240000
            , Stat.unit "USD"
            , Stat.delta 12.4
            , Stat.deltaLabel "vs. last month"
            , Stat.trend [ 0.82, 0.91, 0.88, 1.02, 1.1, 1.08, 1.24 ]
            , Stat.settings settings
            ]
        , Stat.view
            [ Stat.label "Active customers"
            , Stat.int 3208
            , Stat.delta 4.1
            , Stat.deltaLabel "vs. last month"
            , Stat.trend [ 2890, 2950, 3010, 3005, 3120, 3150, 3208 ]
            , Stat.settings settings
            ]
        , Stat.view
            [ Stat.label "Churn rate"
            , Stat.decimal 1 2.3
            , Stat.unit "%"
            , Stat.deltaPoints -0.4
            , Stat.lowerIsBetter
            , Stat.deltaLabel "vs. last month"
            , Stat.trend [ 3.1, 2.9, 3.0, 2.8, 2.7, 2.7, 2.3 ]
            , Stat.settings settings
            ]
        , Stat.view
            [ Stat.label "First response"
            , Stat.decimal 1 1.8
            , Stat.unit "hours"
            , Stat.delta 9.5
            , Stat.lowerIsBetter
            , Stat.deltaLabel "vs. last month"
            , Stat.trend [ 1.4, 1.5, 1.3, 1.6, 1.7, 1.6, 1.8 ]
            , Stat.settings settings
            ]
        , Card.view []
            [ Layout.row [ Layout.gap 4, Layout.alignCenter ]
                [ Progress.ring [ Progress.value 77.5, Progress.ariaLabel "Quarterly revenue goal", Progress.tone Success, Progress.settings settings ]
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.secondary "Quarterly goal"
                    , Text.strong "1.24M of 1.6M USD"
                    , Text.muted "23 days left"
                    ]
                ]
            ]
        ]
