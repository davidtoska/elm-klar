module Page.ScheduleForm.Preview exposing (Layer, nameOf, view)

{-| The handoffs the rotation editor describes: a calendar with a dot on every day a new shift starts, and the next ones
in words with the person who takes over. Nothing is asked of the server: `Rotation` counts as it does.
-}

import Api.OnCall exposing (Person)
import Context exposing (Context)
import Copy.OnCall as Copy
import Html exposing (Html)
import Klar.Calendar as Calendar
import Klar.Date as Date
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Rotation
import Ui.Signals as Signals


type alias Layer =
    { rotation : Rotation.Layer, handoff : TimePicker.Time }


nameOf : List Person -> Int -> String
nameOf people id =
    List.filter (\p -> p.id == id) people |> List.head |> Maybe.map .name |> Maybe.withDefault "—"


toneOf : Int -> Theme.Tone
toneOf index =
    case modBy 5 index of
        0 ->
            Theme.Primary

        1 ->
            Theme.Success

        2 ->
            Theme.Warning

        3 ->
            Theme.Info

        _ ->
            Theme.Danger


view : Context -> (Calendar.Msg -> msg) -> Calendar.State -> List Person -> List Layer -> Html msg
view ctx toMsg calendar people layers =
    let
        l =
            Settings.locale ctx.settings

        words layer h =
            layer.rotation.name ++ ": " ++ nameOf people h.member

        markers =
            List.indexedMap
                (\i layer -> Rotation.handoffs (Calendar.visibleRange calendar) layer.rotation |> List.map (\h -> Calendar.dot h.date (toneOf i) (words layer h)))
                layers
                |> List.concat

        now =
            Date.fromPosix (Settings.zone ctx.settings) (Signals.nowOf ctx.settings)

        upcoming =
            List.concatMap
                (\layer ->
                    Rotation.handoffs { from = now, to = Date.addDays 370 now } layer.rotation
                        |> List.take 5
                        |> List.map (\h -> ( Date.toIso h.date ++ TimePicker.toString layer.handoff, layer, h ))
                )
                layers
                |> List.sortBy (\( key, _, _ ) -> key)
                |> List.take 5
    in
    if List.isEmpty upcoming && List.isEmpty markers then
        Text.text (Copy.noHandoffs l)

    else
        Layout.grid [ Layout.gap 4, Layout.minColumn 280 ]
            [ Calendar.view toMsg [ Calendar.ariaLabel (Copy.preview l), Calendar.markers markers, Calendar.settings ctx.settings ] calendar
            , Layout.stack [ Layout.gap 1 ]
                [ Text.text (Copy.nextHandoffs l)
                , ListItem.list [ ListItem.ariaLabel (Copy.nextHandoffs l) ]
                    (List.map
                        (\( _, layer, h ) ->
                            ListItem.view [ ListItem.secondary (layer.rotation.name ++ " · " ++ Format.dateLong l h.date ++ " " ++ TimePicker.toString layer.handoff) ] (nameOf people h.member)
                        )
                        upcoming
                    )
                ]
            ]
