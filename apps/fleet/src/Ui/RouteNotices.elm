module Ui.RouteNotices exposing (short, view)

{-| What dispatch must know at the top of a route: a problem that was reported on it, and changes
that the driver has not seen yet (D2). Above its stops: where parcels were missing.
-}

import Api.Routes exposing (Detail, Stop)
import Context exposing (Context)
import Copy.Driver as DriverWords
import Copy.Problem as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


{-| The recorded stops where fewer parcels were counted than ordered. The table says it too, but in a
column that a narrow window hides.
-}
short : Context -> List Stop -> Html msg
short ctx stops =
    let
        line stop =
            DriverWords.stopTitle ctx.locale stop.seq ++ ", " ++ stop.orderNumber ++ ": " ++ DriverWords.countedParcels ctx.locale stop
    in
    case List.filter (\stop -> stop.parcelsDone < stop.parcels && DriverWords.countedParcels ctx.locale stop /= "") stops of
        [] ->
            Html.text ""

        some ->
            Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.compact, Alert.id "route-short", Alert.settings ctx.settings ] (List.map line some |> String.join ". ")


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
