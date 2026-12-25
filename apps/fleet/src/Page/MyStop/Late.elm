module Page.MyStop.Late exposing (view)

{-| Why the driver was late, asked for when the arrival was more than 15 minutes after the window closed.
-}

import Api.Driver exposing (Stop)
import Context exposing (Context)
import Copy.Driver as Words
import Html exposing (Html)
import Klar.Radio as Radio
import Klar.Settings as Settings
import Time


view : Context -> { chosen : Maybe String, onPick : String -> msg, error : Maybe String } -> Stop -> List (Html msg)
view ctx config s =
    if lateBy ctx s > 15 then
        [ Radio.view
            [ Radio.options (List.map (\r -> Radio.option r (Words.lateReason ctx.locale r)) [ "traffic", "previousStop", "loading", "weather", "other" ])
            , Radio.selected config.chosen
            , Radio.onChange config.onPick
            , Radio.label (Words.word ctx.locale "lateReason")
            , Radio.id "stop-late"
            , Radio.errorMaybe config.error
            ]
        ]

    else
        []


{-| Minutes after the window closed when the driver arrived (negative when early), in the zone of the page.
-}
lateBy : Context -> Stop -> Int
lateBy ctx s =
    case s.arrivedAt of
        Just at ->
            let
                zone =
                    Settings.zone ctx.settings
            in
            Time.toHour zone at * 60 + Time.toMinute zone at - s.windowToMin

        Nothing ->
            0
