module Page.Print.RunSheets exposing (view)

{-| Every run sheet of a day and depot on one document (the day plan's "Print all run sheets"):
the sheets of `RunSheet`, one page each, with one print button on top.
-}

import Api.Routes exposing (Detail)
import Context exposing (Context)
import Copy.Plan as Words
import Copy.Routes as RouteWords
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Page.Print.RunSheet as RunSheet
import Ui.Detail as Detail


view : Context -> { sheets : Remote (List Detail), onPrint : msg, onRetry : msg } -> Html msg
view ctx config =
    Html.div [ Attr.id "run-sheets" ]
        (Detail.headingUntil config.sheets (RouteWords.word ctx.locale "runSheet")
            ++ RemoteView.view [ RemoteView.id "run-sheets-load", RemoteView.onRetry config.onRetry, RemoteView.settings ctx.settings ]
                config.sheets
                (\sheets ->
                    if List.isEmpty sheets then
                        [ EmptyState.view [ EmptyState.title (Words.word ctx.locale "noRoutes"), EmptyState.settings ctx.settings ] ]

                    else
                        Html.div [ Attr.class "print-hide" ]
                            [ Button.view [ Button.primary, Button.id "print-now", Button.icon Icon.print, Button.onClick config.onPrint, Button.settings ctx.settings ]
                                (RouteWords.word ctx.locale "printNow")
                            ]
                            :: List.map (\detail -> Html.div [ Attr.class "print-page" ] (RunSheet.sheet ctx Nothing detail)) sheets
                )
        )
