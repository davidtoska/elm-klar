module Page.PostmortemParts exposing (dueText, itemColumns, markdown, priorityBadge, statusBadge, tiles)

{-| The parts the postmortem, its printed version, its editor and the list of action items share.
-}

import Api.Postmortems exposing (ActionItem, Detail)
import Context exposing (Context)
import Copy.Postmortems as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme


{-| How the document is drawn: its `##` headings stand under a card's h2. The same attributes give the contents
their ids.
-}
markdown : Context -> List (Markdown.Attribute msg)
markdown ctx =
    [ Markdown.headingOffset 1, Markdown.idPrefix "postmortem-", Markdown.settings ctx.settings ]


tiles : Context -> Detail -> Html msg
tiles ctx d =
    let
        l =
            Settings.locale ctx.settings

        spell =
            Maybe.map (\s -> Format.duration l (s * 1000)) >> Maybe.withDefault "-"

        tile id label value =
            Stat.view [ Stat.id id, Stat.label label, Stat.value value, Stat.settings ctx.settings ]
    in
    Stat.row
        [ tile "tile-duration" (Copy.duration l) (spell (Just d.durationSeconds))
        , tile "tile-mtta" (Copy.mtta l) (spell d.ackSeconds)
        , tile "tile-ttm" (Copy.ttm l) (spell d.mitigateSeconds)
        , tile "tile-services" (Copy.services l) (String.fromInt d.serviceCount)
        ]


priorityBadge : Context -> String -> Html msg
priorityBadge ctx priority =
    Badge.view
        [ Badge.tone
            (case priority of
                "high" ->
                    Theme.Danger

                "medium" ->
                    Theme.Warning

                _ ->
                    Theme.Neutral
            )
        , Badge.settings ctx.settings
        ]
        (Copy.priorityName (Settings.locale ctx.settings) priority)


statusBadge : Context -> String -> Html msg
statusBadge ctx status =
    Badge.view
        [ Badge.tone
            (case status of
                "open" ->
                    Theme.Info

                "done" ->
                    Theme.Success

                _ ->
                    Theme.Neutral
            )
        , Badge.dot
        , Badge.settings ctx.settings
        ]
        (Copy.itemStatusName (Settings.locale ctx.settings) status)


{-| The day an action item is due, written for the language.
-}
dueText : Locale -> { item | due : String } -> String
dueText l item =
    Date.fromIso item.due |> Maybe.map (Format.date l) |> Maybe.withDefault item.due


{-| The columns of action items, with ids the server sorts by.
-}
itemColumns : Context -> List (Table.Column ActionItem msg)
itemColumns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId

        overdueText item =
            Maybe.map2 (\day due -> Copy.overdueBy l (Date.diffDays due day)) (Settings.today ctx.settings) (Date.fromIso item.due)
                |> Maybe.withDefault (Copy.overdue l)
    in
    [ Table.custom (id "title")
        (Copy.itemColumn l)
        (\item ->
            if String.isEmpty item.reason then
                Html.text item.title

            else
                Layout.stack [ Layout.gap 0 ] [ Html.text item.title, Text.muted item.reason ]
        )
        [ Table.minWidth 160, Table.sortText .title ]
    , Table.text (id "owner") (Copy.ownerColumn l) (.owner >> .name) [ Table.width 125 ]
    , Table.custom (id "due")
        (Copy.dueColumn l)
        (\item ->
            -- the badge under the date, so that the title and the status both fit beside it
            Layout.stack [ Layout.gap 1, Layout.alignStart ]
                (Html.text (dueText l item)
                    :: (if item.overdue then
                            [ Badge.view [ Badge.tone Theme.Danger, Badge.settings ctx.settings ] (overdueText item) ]

                        else
                            []
                       )
                )
        )
        [ Table.width 150, Table.sortText .due ]
    , Table.custom (id "priority") (Copy.priorityColumn l) (.priority >> priorityBadge ctx) [ Table.width 95, Table.sortNumber (.priority >> rank [ "high", "medium", "low" ]) ]
    , Table.custom (id "status") (Copy.statusColumn l) (.status >> statusBadge ctx) [ Table.width 95, Table.sortNumber (.status >> rank [ "open", "done", "wontfix" ]) ]
    ]


rank : List String -> String -> Float
rank order value =
    List.indexedMap Tuple.pair order
        |> List.filter (Tuple.second >> (==) value)
        |> List.head
        |> Maybe.map (Tuple.first >> toFloat)
        |> Maybe.withDefault 9
