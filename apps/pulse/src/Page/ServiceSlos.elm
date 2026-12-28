module Page.ServiceSlos exposing (load, tabName, view)

{-| The SLO tab of the service page (X12): the service's SLOs from `GET /slos?service=KEY`, each with its
budget left and burn rates, linking to the SLO's own page.
-}

import Api
import Api.Slos as Slos exposing (Slo)
import Context exposing (Context)
import Copy.Slos as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Route


tabName : Locale -> String
tabName l =
    Copy.slosTitle l


load : Context -> String -> (Result Remote.Problem (List Slo) -> msg) -> Cmd msg
load ctx key toMsg =
    Api.get (Settings.locale ctx.settings)
        ("/slos?pageSize=100&sort=name&dir=asc&service=" ++ key)
        (KlarApi.pageDecoder Slos.decoder |> Slos.rowsOf)
        toMsg


tone : String -> Theme.Tone
tone status =
    case status of
        "outOfBudget" ->
            Theme.Danger

        "burning" ->
            Theme.Warning

        "noData" ->
            Theme.Neutral

        _ ->
            Theme.Success


burn : Locale -> Maybe Float -> String
burn l value =
    value |> Maybe.map (\b -> Format.decimal l 2 b ++ "x") |> Maybe.withDefault "-"


view : Context -> msg -> Remote (List Slo) -> Html msg
view ctx retry slos =
    let
        l =
            Settings.locale ctx.settings

        row slo =
            Layout.stack [ Layout.gap 1 ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                    [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Slo slo.id))) slo.name
                    , Badge.view [ Badge.tone (tone slo.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l slo.status)
                    , Text.caption (Copy.targetText l slo.targetPpm ++ ", " ++ Copy.windowDays l slo.windowDays)
                    , Text.caption (Copy.burnRate l "1 h" ++ " " ++ burn l slo.burn1h ++ ", 6 h " ++ burn l slo.burn6h)
                    ]
                , Progress.view
                    [ Progress.ariaLabel (Copy.budgetLeft l ++ ": " ++ slo.name)
                    , Progress.value (clamp 0 100 ((1 - slo.consumedShare) * 100))
                    , Progress.tone (tone slo.status)
                    , Progress.size Theme.Small
                    , Progress.label (Copy.budgetLeft l ++ " " ++ Copy.budgetValue l slo.unit slo.remaining)
                    , Progress.settings ctx.settings
                    ]
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        (RemoteView.view [ RemoteView.id "service-slos", RemoteView.onRetry retry, RemoteView.settings ctx.settings ]
            slos
            (\list ->
                if List.isEmpty list then
                    [ Text.muted (Copy.noSlos l) ]

                else
                    List.map row list
            )
        )
