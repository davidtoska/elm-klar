module Page.Board.Card exposing (view)

{-| The face of one card: type, priority, points, a Blocked mark and the assignee.
-}

import Api exposing (Issue)
import Copy
import Copy.Board as T
import Copy.Count as Count
import Copy.Sprint as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Layout as Layout
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as KText
import Klar.Theme as Theme


priorityTone : String -> Theme.Tone
priorityTone priority =
    case priority of
        "urgent" ->
            Theme.Danger

        "high" ->
            Theme.Warning

        "medium" ->
            Theme.Info

        _ ->
            Theme.Neutral


view : Settings -> List Int -> Issue -> Html msg
view settings blocked issue =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Badge.status Theme.Neutral (Copy.issueType l issue.issueType)
            , Badge.status (priorityTone issue.priority) (Copy.priorityName l issue.priority)
            , case Api.pointsOf issue of
                Just points ->
                    Badge.view [ Badge.outline, Badge.settings settings ] (Count.points l points)

                Nothing ->
                    Html.text ""
            , if List.member issue.id blocked then
                Badge.status Theme.Danger (T.blocked l)

              else
                Html.text ""
            ]
        , KText.caption
            (if issue.assigneeName == "" then
                Copy.unassigned l

             else
                issue.assigneeName
            )
        ]
