module Page.RolloutParts exposing (cardContent, drawerBody)

{-| The parts of the rollouts board that need no messages: the card, and the body of the drawer with
the health numbers of the tenants that have the rollout and those that do not.
-}

import Api.Rollouts exposing (Detail, Health, Rollout)
import Context exposing (Context)
import Copy.Rollouts as Texts
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Progress as Progress
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


cardContent : Context -> Rollout -> Html msg
cardContent context rollout =
    let
        locale =
            Settings.locale context.settings
    in
    Layout.stack [ Layout.gap 1 ]
        ([ Text.caption (rollout.flagKey ++ " / " ++ Texts.envName locale rollout.env) ]
            ++ (if rollout.status == "paused" then
                    [ Badge.status Theme.Warning
                        (if rollout.pausedByGuard then
                            Texts.pausedByGuardBadge locale

                         else
                            Texts.pausedBadge locale
                        )
                    ]

                else if rollout.status == "rolledBack" then
                    [ Badge.status Theme.Danger (Texts.statusName locale rollout.status) ]

                else if rollout.status == "completed" then
                    [ Badge.status Theme.Success (Texts.statusName locale rollout.status) ]

                else
                    []
               )
        )


healthRows : Context -> Health -> List (DescriptionList.Item msg)
healthRows context health =
    let
        locale =
            Settings.locale context.settings

        percent share =
            Format.percent locale 1 share
    in
    [ DescriptionList.text (Texts.tenantsLabel locale) (Format.int locale health.tenants)
    , DescriptionList.text (Texts.errorShare locale) (percent health.errorShare ++ " (" ++ Format.int locale health.errors ++ "/" ++ Format.int locale health.requests ++ ")")
    , DescriptionList.text (Texts.failureShare locale) (percent health.failureShare ++ " (" ++ Format.int locale health.failures ++ "/" ++ Format.int locale health.deliveries ++ ")")
    ]


drawerBody : Context -> Remote Detail -> Rollout -> List (Html msg)
drawerBody context remote rollout =
    let
        locale =
            Settings.locale context.settings
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ]
            ([ DescriptionList.text (Texts.flagHeading locale) (rollout.flagName ++ " (" ++ rollout.flagKey ++ ")")
             , DescriptionList.text (Texts.envLabel locale) (Texts.envName locale rollout.env)
             , DescriptionList.html (Texts.statusHeading locale) (Badge.status Theme.Neutral (Texts.statusName locale rollout.status))
             , DescriptionList.text (Texts.soakLabel locale) (Texts.soakHours locale rollout.minSoakHours)
             ]
                ++ (case rollout.availableAt of
                        Just at ->
                            [ DescriptionList.text (Texts.nextAt locale) (Settings.dateTime context.settings at) ]

                        Nothing ->
                            []
                   )
            )
        , Progress.view
            [ Progress.value (toFloat rollout.percent)
            , Progress.ariaLabel (Texts.percentLabel locale)
            , Progress.valueText (String.fromInt rollout.percent ++ " %")
            , Progress.showValue
            , Progress.settings context.settings
            ]
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings context.settings ]
                remote
                (\detail ->
                    [ Layout.stack [ Layout.gap 3 ]
                        ([ Text.headingAt 3 (Texts.healthTitle locale)
                         , Text.caption (Texts.guardNote locale)
                         , Text.headingAt 4 (Texts.exposedHeading locale)
                         , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ] (healthRows context detail.exposed)
                         , Text.headingAt 4 (Texts.unexposedHeading locale)
                         , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings context.settings ] (healthRows context detail.unexposed)
                         ]
                            ++ (if String.isEmpty detail.guardWouldPause then
                                    []

                                else
                                    [ Alert.view [ Alert.tone Theme.Warning, Alert.id "rollout-guard-would", Alert.settings context.settings ] (Texts.guardWould locale detail.guardWouldPause) ]
                               )
                        )
                    ]
                )
            )
        ]
    ]
