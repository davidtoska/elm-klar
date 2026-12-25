module Page.Ticket.Review exposing (view)

{-| The warning over the reply box when others wrote on the ticket since it was opened: what
they wrote, and the choice between reading it first and sending the reply anyway.
-}

import Api.Tickets as Api
import Copy
import Copy.Collision
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme


view : Settings -> { onReview : msg, onSendAnyway : msg } -> List Api.Message -> Html msg
view settings events messages =
    let
        l =
            Settings.locale settings

        one message =
            Layout.stack [ Layout.gap 1 ]
                [ Text.strong
                    (Copy.Collision.activityBy l message.authorName (Format.time (Settings.zone settings) message.createdAt)
                        ++ (if message.internal then
                                " (" ++ Copy.Collision.internalNote l ++ ")"

                            else
                                ""
                           )
                    )
                , Text.paragraph (Copy.excerpt 400 message.body)
                ]
    in
    Alert.viewWith
        [ Alert.tone Theme.Warning
        , Alert.title (Copy.Collision.activityTitle l)
        , Alert.id "activity-review"
        , Alert.actions
            [ Button.view [ Button.primary, Button.id "review-activity", Button.onClick events.onReview, Button.settings settings ] (Copy.Collision.review l)
            , Button.view [ Button.secondary, Button.id "send-anyway", Button.onClick events.onSendAnyway, Button.settings settings ] (Copy.Collision.sendAnyway l)
            ]
        , Alert.settings settings
        ]
        [ Layout.stack [ Layout.gap 2 ] (List.map one messages) ]
