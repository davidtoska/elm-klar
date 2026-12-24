module Ui.RouteNotices exposing (view)

{-| What dispatch must know at the top of a route: a problem that was reported on it, and changes
that the driver has not seen yet (D2).
-}

import Api.Routes exposing (Detail)
import Context exposing (Context)
import Copy.Problem as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


view : Context -> Detail -> Html msg
view ctx detail =
    let
        word =
            Words.word ctx.locale
    in
    if String.isEmpty detail.problem && List.isEmpty detail.unseen then
        Html.text ""

    else
        Layout.stack [ Layout.gap 3 ]
            [ if String.isEmpty detail.problem then
                Html.text ""

              else
                Alert.view
                    [ Alert.tone Theme.Danger
                    , Alert.id "route-problem"
                    , Alert.title (word "problemTitle")
                    , Alert.actions [ Ui.link ctx.settings "/exceptions" (word "openQueue") ]
                    , Alert.settings ctx.settings
                    ]
                    (Words.reported ctx.locale detail.problem)
            , if List.isEmpty detail.unseen then
                Html.text ""

              else
                Card.view [ Card.title (word "unseen"), Card.headingLevel 2, Card.accent Theme.Warning, Card.id "route-unseen" ]
                    (List.map (Words.change ctx.locale >> Text.paragraph) detail.unseen)
            ]
