module Ui.RangeBar exposing (Msg, State, init, update, view, viewWithout)

{-| The one time range of a page (plan 5.1): the span, a custom span, the comparison, the refresh period and
a pause button. The range lives in the address; the page gives the messages that change it. The custom span
is two date-time pickers under the bar, kept here, so both pages that draw the bar share them.
-}

import Copy.Observe as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DateTimePicker as DateTimePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Time
import TimeRange exposing (Compare(..), Range, Refresh(..), SpanProblem)
import Ui


type Problem
    = Incomplete
    | Refused SpanProblem


type alias State =
    { open : Bool
    , from : DateTimePicker.State
    , to : DateTimePicker.State
    , problem : Maybe Problem
    }


type Msg
    = ToggleCustom
    | FromMsg DateTimePicker.Msg
    | ToMsg DateTimePicker.Msg
    | Apply


init : State
init =
    { open = False
    , from = DateTimePicker.init "range-from"
    , to = DateTimePicker.init "range-to"
    , problem = Nothing
    }


{-| The new range when "Show range" was pressed with two good moments.
-}
update : Settings -> Range -> Msg -> State -> ( State, Cmd Msg, Maybe Range )
update settings range msg state =
    case msg of
        ToggleCustom ->
            if state.open then
                ( { state | open = False, problem = Nothing }, Cmd.none, Nothing )

            else
                let
                    span =
                        TimeRange.bounds (Settings.now settings |> Maybe.withDefault (Time.millisToPosix 0)) range

                    at ms =
                        DateTimePicker.fromPosix (Settings.zone settings) (Time.millisToPosix ms)
                in
                ( { state
                    | open = True
                    , problem = Nothing
                    , from = DateTimePicker.setValue (Just (at span.since)) state.from
                    , to = DateTimePicker.setValue (Just (at span.until)) state.to
                  }
                , Cmd.none
                , Nothing
                )

        FromMsg inner ->
            DateTimePicker.update inner state.from |> (\( from, cmd ) -> ( { state | from = from }, Cmd.map FromMsg cmd, Nothing ))

        ToMsg inner ->
            DateTimePicker.update inner state.to |> (\( to, cmd ) -> ( { state | to = to }, Cmd.map ToMsg cmd, Nothing ))

        Apply ->
            case ( DateTimePicker.value state.from, DateTimePicker.value state.to ) of
                ( Just from, Just to ) ->
                    let
                        millis value =
                            Time.posixToMillis (DateTimePicker.toPosix (Settings.zone settings) value)
                    in
                    case TimeRange.custom { since = millis from, until = millis to } range of
                        Ok next ->
                            ( { state | open = False, problem = Nothing }, Cmd.none, Just next )

                        Err problem ->
                            ( { state | problem = Just (Refused problem) }, Cmd.none, Nothing )

                _ ->
                    ( { state | problem = Just Incomplete }, Cmd.none, Nothing )


view :
    Settings
    -> { range : Range, paused : Bool, state : State, onRange : Range -> msg, onPause : msg, onBar : Msg -> msg }
    -> Html msg
view =
    viewWith True


{-| The same bar for a page that has nothing to compare with (the log explorer): no Compare control.
-}
viewWithout :
    Settings
    -> { range : Range, paused : Bool, state : State, onRange : Range -> msg, onPause : msg, onBar : Msg -> msg }
    -> Html msg
viewWithout =
    viewWith False


viewWith :
    Bool
    -> Settings
    -> { range : Range, paused : Bool, state : State, onRange : Range -> msg, onPause : msg, onBar : Msg -> msg }
    -> Html msg
viewWith withCompare settings config =
    let
        l =
            Settings.locale settings

        range =
            config.range
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ SegmentedControl.view
                [ SegmentedControl.id "range-preset"
                , SegmentedControl.label (Copy.rangeLabel l)
                , SegmentedControl.options (List.map (\p -> SegmentedControl.option (Just p) (Copy.presetName l p)) TimeRange.presets)
                , SegmentedControl.selected
                    (if range.span == Nothing then
                        Just range.preset

                     else
                        Nothing
                    )
                , SegmentedControl.onChange (\p -> config.onRange { range | preset = Maybe.withDefault range.preset p, span = Nothing })
                , SegmentedControl.settings settings
                ]
            , Button.view
                [ Button.id "range-custom"
                , Button.secondary
                , Button.icon Icon.calendar
                , Button.onClick (config.onBar ToggleCustom)
                , Button.settings settings
                ]
                (Copy.customRange l)
            , if withCompare then
                SegmentedControl.view
                    [ SegmentedControl.id "range-compare"
                    , SegmentedControl.label (Copy.compareLabel l)
                    , SegmentedControl.options (List.map (\c -> SegmentedControl.option c (Copy.compareName l c)) [ NoCompare, PreviousDay, PreviousWeek ])
                    , SegmentedControl.selected range.compare
                    , SegmentedControl.onChange (\c -> config.onRange { range | compare = c })
                    , SegmentedControl.settings settings
                    ]

              else
                Html.text ""
            , SegmentedControl.view
                [ SegmentedControl.id "range-refresh"
                , SegmentedControl.label (Copy.refreshLabel l)
                , SegmentedControl.options (List.map (\r -> SegmentedControl.option r (Copy.refreshName l r)) [ RefreshOff, Every10, Every30, Every60 ])
                , SegmentedControl.selected range.refresh
                , SegmentedControl.onChange (\r -> config.onRange { range | refresh = r })
                , SegmentedControl.settings settings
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
        , if config.state.open then
            custom settings l config

          else
            Html.text ""
        , case range.span of
            Just span ->
                Text.caption (Copy.customActive l (Ui.timeText settings (Time.millisToPosix span.since)) (Ui.timeText settings (Time.millisToPosix span.until)))

            Nothing ->
                Html.text ""
        ]


custom :
    Settings
    -> Locale
    -> { a | state : State, onBar : Msg -> msg }
    -> Html msg
custom settings l config =
    let
        picker label toMsg state =
            Html.map config.onBar
                (DateTimePicker.view toMsg
                    [ DateTimePicker.label label
                    , DateTimePicker.step 1
                    , DateTimePicker.settings settings
                    ]
                    state
                )
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 4, Layout.alignEnd, Layout.wrap ]
            [ picker (Copy.fromLabel l) FromMsg config.state.from
            , picker (Copy.toLabel l) ToMsg config.state.to
            , Button.view
                [ Button.id "range-apply"
                , Button.onClick (config.onBar Apply)
                , Button.settings settings
                ]
                (Copy.applyRange l)
            ]
        , case config.state.problem of
            Just Incomplete ->
                Alert.view [ Alert.id "range-problem", Alert.tone Theme.Danger, Alert.compact, Alert.settings settings ] (Copy.incompleteRange l)

            Just (Refused problem) ->
                Alert.view [ Alert.id "range-problem", Alert.tone Theme.Danger, Alert.compact, Alert.settings settings ] (Copy.spanProblem l problem)

            Nothing ->
                Html.text ""
        ]
