module Page.PrintEquality exposing (view)

{-| The equality statement on paper (screen 36): the company, the year, the table and the
definitions, always light, with a Print button that is not printed.
-}

import Context exposing (Context)
import Copy.Leave as L
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Page.ReportEquality as Report exposing (Msg(..))
import Ui
import Ui.Equality as Statement


view : Context -> Report.Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Html.main_ [ Attributes.id "print-equality", Attributes.style "max-width" "1040px", Attributes.style "margin" "0 auto", Attributes.style "padding" "24px" ]
        [ Layout.stack [ Layout.gap 6 ]
            (Html.div [ Attributes.class "print-hide" ]
                [ Button.view [ Button.primary, Button.icon Icon.print, Button.id "print-page", Button.onClick PrintClicked, Button.settings ctx.settings ] (t "Skriv ut" "Print") ]
                :: RemoteView.view [ RemoteView.id "print-equality-data", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                    model.report
                    (\report ->
                        [ Text.title report.company
                        , Text.heading (t "Likestillingsredegjørelse " "Equality statement " ++ String.fromInt report.year)
                        , Text.muted (t "Tall per " "Figures as of " ++ L.date (Ui.lang ctx) report.asOf)
                        , Statement.table ctx TableMsg model.table report
                        , Html.div [ Attributes.class "print-row" ]
                            [ Layout.stack [ Layout.gap 2 ] [ Text.heading (t "Definisjoner" "Definitions"), Statement.definitions ctx report ] ]
                        ]
                    )
            )
        ]
