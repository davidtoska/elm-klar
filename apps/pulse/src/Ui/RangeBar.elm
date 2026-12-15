module Ui.RangeBar exposing (view)

{-| The one time range of a page (plan 5.1): the span, the comparison, the refresh period and a pause
button. The range lives in the address; the page gives the messages that change it.
-}

import Copy.Observe as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import TimeRange exposing (Compare(..), Range, Refresh(..))


view : Settings -> { range : Range, paused : Bool, onRange : Range -> msg, onPause : msg } -> Html msg
view settings config =
    let
        l =
            Settings.locale settings

        range =
            config.range
    in
    Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
        [ SegmentedControl.view
            [ SegmentedControl.id "range-preset"
            , SegmentedControl.label (Copy.rangeLabel l)
            , SegmentedControl.options (List.map (\p -> SegmentedControl.option p (Copy.presetName l p)) TimeRange.presets)
            , SegmentedControl.selected range.preset
            , SegmentedControl.onChange (\p -> config.onRange { range | preset = p })
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "range-compare"
            , SegmentedControl.label (Copy.compareLabel l)
            , SegmentedControl.options (List.map (\c -> SegmentedControl.option c (Copy.compareName l c)) [ NoCompare, PreviousDay, PreviousWeek ])
            , SegmentedControl.selected range.compare
            , SegmentedControl.onChange (\c -> config.onRange { range | compare = c })
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "range-refresh"
            , SegmentedControl.label (Copy.refreshLabel l)
            , SegmentedControl.options (List.map (\r -> SegmentedControl.option r (Copy.refreshName l r)) [ RefreshOff, Every10, Every30, Every60 ])
            , SegmentedControl.selected range.refresh
            , SegmentedControl.onChange (\r -> config.onRange { range | refresh = r })
            ]
        , Button.view
            [ Button.id "range-pause"
            , Button.secondary
            , Button.icon
                (if config.paused then
                    Icon.play

                 else
                    Icon.pause
                )
            , Button.onClick config.onPause
            , Button.settings settings
            ]
            (if config.paused then
                Copy.resume l

             else
                Copy.pause l
            )
        ]
