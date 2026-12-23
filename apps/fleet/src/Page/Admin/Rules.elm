module Page.Admin.Rules exposing (Rules, view)

{-| The planning rules with where each legal limit comes from, and the depots (plan screen 29).
Read-only by decision.
-}

import Api.Admin exposing (Depot)
import Clock
import Context exposing (Context)
import Copy.Admin as Words
import Copy.Rules as RuleWords
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Ui


type alias Rules =
    Dict String Int


view : Context -> msg -> Remote Rules -> Remote (List Depot) -> Html msg
view ctx onRetry rules depots =
    let
        word =
            Words.word ctx.locale

        group title keys values =
            Card.view [ Card.title (word title), Card.headingLevel 2 ]
                [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                    (List.filterMap (\key -> Dict.get key values |> Maybe.map (rule ctx key)) keys)
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (word "rulesTitle") ]
        , Text.muted (word "rulesNote")
        , Layout.stack [] <|
            RemoteView.view [ RemoteView.id "rules-load", RemoteView.onRetry onRetry, RemoteView.settings ctx.settings ]
                rules
                (\values ->
                    [ Layout.grid [ Layout.gap 4, Layout.minColumn 320 ]
                        [ group "drivingRules" [ "maxContinuousDriveMin", "breakMin", "maxDailyDriveMin", "maxWeeklyDriveMin", "maxFortnightDriveMin", "minRestMin", "maxShiftMin", "maxWeekWorkMin" ] values
                        , group "planningRules" [ "loadingMin", "serviceBaseMin", "servicePer50kgMin", "longWaitMin", "speedNearKmh", "speedMidKmh", "speedFarKmh", "detourPercent", "rangePercent" ] values
                        , group "serviceRules" [ "onTimeTargetPercent", "onTimeToleranceMin", "lateReasonMin", "maxAttempts", "exceptionUrgentMin", "exceptionFailedMin" ] values
                        ]
                    ]
                )
        , Text.heading (word "depotsTitle")
        , Layout.stack [] <|
            RemoteView.view [ RemoteView.id "depots-load", RemoteView.onRetry onRetry, RemoteView.settings ctx.settings ]
                depots
                (\rows -> [ Layout.grid [ Layout.gap 4, Layout.minColumn 280 ] (List.map (depot ctx) rows) ])
        ]


rule : Context -> String -> Int -> DescriptionList.Item msg
rule ctx key value =
    DescriptionList.values (RuleWords.ruleName ctx.locale key)
        (Html.text (amount ctx key value) :: (RuleWords.ruleHint ctx.locale key |> Maybe.map (Text.caption >> List.singleton) |> Maybe.withDefault []))


{-| The unit is in the key's ending: minutes, km/h, percent, or a count.
-}
amount : Context -> String -> Int -> String
amount ctx key value =
    let
        number =
            Format.int ctx.locale value
    in
    if String.endsWith "Percent" key then
        number ++ " %"

    else if String.endsWith "Kmh" key then
        number ++ " km/h"

    else if String.endsWith "Min" key then
        if value >= 120 then
            hours (Words.word ctx.locale "hour") value

        else
            number ++ " " ++ Words.word ctx.locale "minutes"

    else
        number


hours : String -> Int -> String
hours hour minutes =
    String.fromInt (minutes // 60)
        ++ " "
        ++ hour
        ++ (if modBy 60 minutes == 0 then
                ""

            else
                " " ++ String.fromInt (modBy 60 minutes) ++ " min"
           )


depot : Context -> Depot -> Html msg
depot ctx d =
    let
        word =
            Words.word ctx.locale
    in
    Card.view [ Card.title (d.name ++ " (" ++ d.code ++ ")"), Card.headingLevel 3 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.labelBeside, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (word "city") d.city
            , DescriptionList.text (word "opening") (Ui.windowMinutes d.opensMin d.closesMin)
            , DescriptionList.text (word "cutoff") (Clock.minutes d.cutoffMin)
            , DescriptionList.text (word "bays") (String.fromInt d.loadingBays)
            ]
        ]
