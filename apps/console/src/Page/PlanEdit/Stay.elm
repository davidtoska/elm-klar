module Page.PlanEdit.Stay exposing (view)

{-| How many subscriptions are still on an older price version, and the button that moves them.
-}

import Api.Plans exposing (Plan)
import Copy.PlanEdit as Texts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text


stragglers : Plan -> List ( Int, Int )
stragglers plan =
    let
        newest =
            List.maximum (List.map .version plan.history) |> Maybe.withDefault 0
    in
    plan.history
        |> List.filter (\v -> v.version /= newest && Maybe.withDefault 0 v.subscriptions > 0)
        |> List.map (\v -> ( v.version, Maybe.withDefault 0 v.subscriptions ))


view : Settings -> msg -> Plan -> Html msg
view settings onMove plan =
    let
        locale =
            Settings.locale settings

        lines =
            stragglers plan
    in
    Card.view [ Card.title (Texts.moveButton locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.div [ Attr.id "planedit-stay" ]
                (if List.isEmpty lines then
                    [ Text.paragraph (Texts.noStragglers locale) ]

                 else
                    List.map (\( version, n ) -> Html.p [] [ Html.text (Texts.stayOn locale n version) ]) lines
                )
            , if List.isEmpty lines then
                Html.text ""

              else
                Button.view [ Button.secondary, Button.id "planedit-move", Button.onClick onMove, Button.settings settings ] (Texts.moveButton locale)
            ]
        ]
