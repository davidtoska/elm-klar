module Page.AlertRuleForm.Panel exposing (view)

{-| The preview beside the rule editor (screen 13): how many services the scope covers, which of
them meet the condition now, and the firings of the last 24 hours, per hour and in total. It
draws whatever the editor last asked; while a newer answer is on its way the old one stays, dimmed.
-}

import Api.Alerts exposing (Preview)
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Tag as Tag
import Klar.Text as Text
import Time


view : Settings -> { preview : Remote Preview, asked : Bool, total : Remote Int, onRetry : msg } -> Html msg
view settings p =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (pick l "Preview" "Forhåndsvisning"), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 3, Layout.id "rule-preview", Layout.ariaLabel (pick l "Preview of the rule" "Forhåndsvisning av regelen") ]
            (if not p.asked then
                [ Text.muted (pick l "Fill in the services and the condition, and the preview shows what the rule would have done over the last 24 hours." "Fyll ut tjenestene og vilkåret, så viser forhåndsvisningen hva regelen ville ha gjort de siste 24 timene.") ]

             else
                [ Layout.stack [ Layout.gap 2 ]
                    (RemoteView.view [ RemoteView.id "rule-preview-numbers", RemoteView.onRetry p.onRetry, RemoteView.settings settings ]
                        p.preview
                        (\answer -> numbers settings p.total answer)
                    )
                , Chart.barRemote
                    [ Chart.id "rule-preview-chart"
                    , Chart.title (pick l "Firings per hour, last 24 hours" "Utløsninger per time, siste 24 timer")
                    , Chart.ariaLabel (pick l "Firings per hour over the last 24 hours" "Utløsninger per time de siste 24 timene")
                    , Chart.height 180
                    , Chart.hideLegend
                    , Chart.includeZero
                    , Chart.onRetry p.onRetry
                    , Chart.settings settings
                    ]
                    (Remote.map (chartData l) p.preview)
                ]
            )
        ]


numbers : Settings -> Remote Int -> Preview -> List (Html msg)
numbers settings total answer =
    let
        l =
            Settings.locale settings

        ofAll =
            case Remote.toMaybe total of
                Just n ->
                    pick l (" of " ++ String.fromInt n) (" av " ++ String.fromInt n)

                Nothing ->
                    ""
    in
    [ Text.paragraph (pick l "In scope: " "I omfanget: " ++ String.fromInt answer.services ++ ofAll ++ pick l " services" " tjenester")
    , Text.paragraph (pick l "Meeting the condition now: " "Oppfyller vilkåret nå: " ++ String.fromInt (List.length answer.matchingNow))
    , if List.isEmpty answer.matchingNow then
        Text.muted (pick l "No service meets it right now." "Ingen tjeneste oppfyller det akkurat nå.")

      else
        Layout.row [ Layout.gap 2, Layout.wrap ] (List.map (\s -> Tag.view [ Tag.settings settings ] s.serviceName) answer.matchingNow)
    , Text.strong (firingsText l answer.total)
    ]


firingsText : Locale -> Int -> String
firingsText l n =
    case n of
        0 ->
            pick l "It would not have fired in the last 24 hours." "Den ville ikke ha blitt utløst de siste 24 timene."

        1 ->
            pick l "It would have fired once in the last 24 hours." "Den ville ha blitt utløst én gang de siste 24 timene."

        _ ->
            pick l ("It would have fired " ++ String.fromInt n ++ " times in the last 24 hours.") ("Den ville ha blitt utløst " ++ String.fromInt n ++ " ganger de siste 24 timene.")


chartData : Locale -> Preview -> Chart.Data
chartData l answer =
    let
        hours =
            List.indexedMap (\h _ -> Time.millisToPosix (Time.posixToMillis answer.since + h * 3600000)) answer.perHour
    in
    Chart.byTime hours [ Chart.series (pick l "Firings" "Utløsninger") (List.map toFloat answer.perHour) ]


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }
