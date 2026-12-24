module Klar.ApprovalFlow.Helpers exposing (..)

{-| Small view helpers of `Klar.ApprovalFlow` that need no public type. Not exposed.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ApprovalFlow.Types exposing (Due(..), Env)
import Klar.Date as Date
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Settings as Settings
import Time


{-| Whether the due time or day has passed, by the time now of the settings. A step due on
a day is overdue from the day after, in the zone of the settings. Never without the time.
-}
isPast : Settings.Settings -> Due -> Bool
isPast settings due =
    case due of
        DueAt time ->
            case Settings.now settings of
                Just current ->
                    Time.posixToMillis current > Time.posixToMillis time

                Nothing ->
                    False

        DueOn day ->
            case Settings.today settings of
                Just today ->
                    Date.compare day today == LT

                Nothing ->
                    False


viewDue : Env approver msg -> Bool -> Due -> Html msg
viewDue env isOverdue due =
    Html.span
        [ Internal.cls
            [ "klar-approval__due"
            , if isOverdue then
                "klar-approval__due--overdue"

              else
                ""
            ]
        ]
        [ Html.text (env.t.due ++ " ")
        , case due of
            DueAt time ->
                timeElement env time

            DueOn day ->
                Html.time
                    [ Internal.cls [ "klar-approval__time", "klar-tabular" ]
                    , Attr.attribute "datetime" (Date.toIso day)
                    ]
                    [ Html.text (Format.date env.config.locale day) ]
        ]


timeElement : Env approver msg -> Time.Posix -> Html msg
timeElement env time =
    let
        config =
            env.config
    in
    Html.time
        ([ Internal.cls [ "klar-approval__time", "klar-tabular" ]
         , Attr.attribute "datetime" (Date.posixToIso time)
         ]
            ++ (case Settings.now config.settings of
                    Just current ->
                        [ Attr.title (Format.relative config.locale current time) ]

                    Nothing ->
                        []
               )
        )
        [ Html.text (Settings.dateTime (Settings.withLocale config.locale config.settings) time) ]
