module Page.Print.DeliveryNote exposing (view)

{-| The delivery note of one order, drawn alone (COMMON 1.19): no shell, light mode, the
order's numbers and the outcome of each attempt. The delivery code never prints, only that
the order needs one. `print.css` hides the print button and keeps rows together.
-}

import Api.Orders exposing (Detail)
import Context exposing (Context)
import Copy
import Copy.OrderPage as Words
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Ui
import Ui.Detail as Detail


view : Context -> { detail : Remote Detail, onPrint : msg, onRetry : msg } -> Html msg
view ctx config =
    Html.div [ Attr.class "print-page", Attr.id "delivery-note" ]
        (Detail.headingUntil config.detail (Words.noteTitle ctx.locale)
            ++ RemoteView.view [ RemoteView.id "delivery-note-load", RemoteView.onRetry config.onRetry, RemoteView.settings ctx.settings ]
                config.detail
                (\detail -> note ctx config.onPrint detail)
        )


note : Context -> msg -> Detail -> List (Html msg)
note ctx onPrint detail =
    let
        fact name =
            Words.fact ctx.locale name

        settings =
            ctx.settings
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.alignCenter ]
            [ Text.title (Words.noteTitle ctx.locale ++ " " ++ detail.number)
            , Html.div [ Attr.class "print-hide" ]
                [ Button.view [ Button.primary, Button.id "print-now", Button.icon Icon.print, Button.onClick onPrint, Button.settings settings ] (Words.printNow ctx.locale) ]
            ]
        , Html.div [ Attr.class "print-row" ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                [ DescriptionList.text (fact "customer") detail.customer
                , DescriptionList.text (fact "recipient") detail.recipientName
                , DescriptionList.text (fact "phone") detail.recipientPhone
                , DescriptionList.text (fact "address") (detail.address.street ++ ", " ++ detail.address.postalCode ++ " " ++ detail.address.city)
                , DescriptionList.text (fact "due") (Ui.dateText settings detail.dueOn)
                , DescriptionList.text (fact "window") (Ui.windowMinutes detail.windowFromMin detail.windowToMin)
                , DescriptionList.text (fact "depot") detail.depotName
                , DescriptionList.text (fact "parcels") (String.fromInt detail.parcels)
                , DescriptionList.text (fact "weight") (Format.decimal ctx.locale 1 (toFloat detail.weightG / 1000) ++ " kg")
                , DescriptionList.text (fact "cod")
                    (if detail.codMinor > 0 then
                        Detail.money ctx detail.codMinor

                     else
                        Detail.none ctx
                    )
                , DescriptionList.text (Words.deliveryCodeRequired ctx.locale) (Detail.yesNo ctx detail.codeRequired)
                , DescriptionList.text (fact "pod") (Detail.yesNo ctx detail.podRequired)
                , DescriptionList.text (Copy.statusLabel ctx.locale) (Copy.status ctx.locale detail.status)
                , DescriptionList.maybe (fact "delivered") (Maybe.map (Settings.dateTime settings) detail.deliveredAt)
                ]
            ]
        , Layout.stack [ Layout.gap 2 ] (Text.heading (Words.attemptsTitle ctx.locale) :: List.map (attemptRow ctx) detail.attemptList)
        , Layout.stack [ Layout.gap 2 ]
            (Text.heading (Words.proofTitle ctx.locale)
                :: (if List.isEmpty detail.files then
                        [ Text.muted (Words.noProof ctx.locale) ]

                    else
                        List.map (\f -> Html.div [ Attr.class "print-row" ] [ Text.text (f.filename ++ " · " ++ Format.bytes ctx.locale f.size ++ " · " ++ f.uploadedBy) ]) detail.files
                   )
            )
        ]
    ]


attemptRow : Context -> Api.Orders.Attempt -> Html msg
attemptRow ctx a =
    Html.div [ Attr.class "print-row" ]
        [ Text.text
            (String.join " · "
                (List.filter (not << String.isEmpty)
                    [ Words.fact ctx.locale "attempt" ++ " " ++ String.fromInt a.attempt
                    , a.routeCode
                    , Copy.status ctx.locale a.status
                    , a.failureReason
                    , a.recipient
                    , a.completedAt |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault ""
                    ]
                )
            )
        ]
