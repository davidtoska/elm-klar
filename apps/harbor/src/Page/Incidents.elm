module Page.Incidents exposing (severityTone, view)

{-| Screen 49, Incidents (H31): the list by state and severity, with how many batches each holds. The
model is `Listing`; "Report incident" is the server's own form.
-}

import Api.Quality exposing (IncidentRow)
import Command
import Context exposing (Context)
import Copy.Quality as T
import Date.Text
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Listing exposing (Msg(..))
import Route
import Ui


type alias Config a msg =
    { a | command : Command.Msg -> msg, editor : Html msg, blocked : Bool }


view : Context -> (Msg IncidentRow -> msg) -> Config a msg -> Listing.Model IncidentRow -> Html msg
view ctx toMsg config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        segmented name label options =
            SegmentedControl.view
                [ SegmentedControl.id ("incidents-" ++ name)
                , SegmentedControl.label label
                , SegmentedControl.options options
                , SegmentedControl.selected (Listing.param name model)
                , SegmentedControl.onChange (SetParam name >> toMsg)
                , SegmentedControl.settings settings
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.incidents locale)
            , PageHeader.subtitle (T.incidentsIntro locale)
            , PageHeader.actions
                (model.create
                    |> Maybe.map (\action -> [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "incident-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] action.label ])
                    |> Maybe.withDefault []
                )
            ]
        , config.editor
        , segmented "status" (T.state locale) (SegmentedControl.option "" (T.anyState locale) :: List.map (\s -> SegmentedControl.option s (T.stateName locale s)) [ "open", "investigating", "resolved" ])
        , segmented "severity" (T.severity locale) (SegmentedControl.option "" (T.anySeverity locale) :: List.map (\s -> SegmentedControl.option s (T.severityName locale s)) [ "high", "medium", "low" ])
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.incidentList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 100 ]
                , Table.link (Table.columnId "title") (T.title locale) { text = \r -> String.replace (r.number ++ " · ") "" r.title, target = \r -> Link.internal (Route.href (Route.forRecord org "incidents" r.id)) } [ Table.minWidth 200 ]
                , Table.status (Table.columnId "severity") (T.severity locale) (\r -> ( severityTone r.severity, T.severityName locale r.severity )) [ Table.unsortable, Table.width 105 ]
                , Table.text (Table.columnId "party") (T.customer locale) .party [ Table.unsortable, Table.minWidth 130 ]
                , Table.int (Table.columnId "held") (T.heldBatches locale) .held [ Table.unsortable, Table.alignRight, Table.width 130 ]
                , Table.text (Table.columnId "date") (T.reported locale) (.date >> Date.Text.short locale) [ Table.width 115 ]
                , Table.status (Table.columnId "status") (T.state locale) (\r -> ( Ui.statusTone r.status, T.stateName locale r.status )) [ Table.width 150 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchIncidents locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noIncidents locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "incidents-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


severityTone : String -> Theme.Tone
severityTone severity =
    case severity of
        "high" ->
            Theme.Danger

        "medium" ->
            Theme.Warning

        _ ->
            Theme.Neutral
