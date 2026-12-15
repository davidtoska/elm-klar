module Klar.ApprovalFlow.Helpers exposing (..)

{-| Small view helpers of `Klar.ApprovalFlow` that need no public type. Not exposed.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ApprovalFlow.Types exposing (Env)
import Klar.Date as Date
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Settings as Settings
import Time


viewDue : Env approver msg -> Bool -> Time.Posix -> Html msg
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
        , timeElement env due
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
