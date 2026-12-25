module Page.Sprints.Print exposing (view)

{-| The sprint report as a document (screen 26): header, the numbers as a description list, the
burndown with its data table, the grouped table. No shell; light mode; `public/print.css` hides the
button and keeps rows whole.
-}

import Api.Sprint exposing (Report)
import Context exposing (Context)
import Copy
import Copy.Count as Count
import Copy.Sprint as CopySprint
import Copy.SprintReport as T
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Sprints.Report as Report exposing (Model, Msg(..))
import Ui


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    Html.main_ [ Attr.id "print-sprint", Attr.class "print-page" ]
        [ Layout.stack [ Layout.gap 4 ]
            (Html.div [ Attr.class "print-hide" ]
                [ Button.view [ Button.id "print-now", Button.primary, Button.onClick PrintNow, Button.settings settings ] (T.printNow l) ]
                :: heading l model
                :: RemoteView.view [ RemoteView.id "sprint-print-remote", RemoteView.onRetry Retry, RemoteView.settings settings ] model.report (document ctx model)
            )
        ]


{-| The heading is there before the report is, and also when it cannot be read.
-}
heading : Locale -> Model -> Html Msg
heading l model =
    let
        name =
            Remote.toMaybe model.report |> Maybe.map (\report -> report.sprint.name ++ " - ") |> Maybe.withDefault ""
    in
    Html.h1 [] [ Html.text (name ++ T.printDocument l) ]


document : Context -> Model -> Report -> List (Html Msg)
document ctx model report =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        sprint =
            report.sprint

        line label value =
            DescriptionList.text label value
    in
    [ Text.text (report.projectName ++ " (" ++ sprint.projectKey ++ ") · " ++ Ui.periodText settings sprint ++ " · " ++ CopySprint.sprintState l sprint.state)
    , if sprint.goal == "" then
        Html.text ""

      else
        Text.paragraph sprint.goal
    , DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ]
        ([ line (Report.committedLabel l report) (T.points l report.committedPoints ++ ", " ++ Count.issues l report.committedIssues)
         , line (T.completedTile l) (T.points l report.completedPoints ++ ", " ++ Count.issues l report.completedIssues)
         , line (T.addedAfterStart l) (T.points l report.addedPoints ++ ", " ++ Count.issues l report.addedIssues)
         , line (T.removedTile l) (T.points l report.removedPoints ++ ", " ++ Count.issues l report.removedIssues)
         , line (T.remainingTile l) (T.points l report.remainingPoints)
         ]
            ++ (if Report.showsDaysLeft report then
                    [ line (T.daysLeftTile l) (String.fromInt report.daysLeft) ]

                else
                    []
               )
            ++ [ line (T.capacityTitle l) (T.capacityOf l report.committedPoints report.capacityTotal)
               , line (Copy.sprints l) (T.velocityHint l report.velocity)
               ]
        )
    , Html.div [ Attr.class "print-row" ] [ Report.burndown settings True (Remote.Loaded report) ]
    , Report.groupedTable settings TableMsg model.table False report
    , Text.text (T.generatedOn l (Ui.dayText settings report.today))
    , if report.sprint.state == "planned" then
        Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (T.noCommitment l)

      else
        Html.text ""
    ]
