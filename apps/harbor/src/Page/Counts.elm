module Page.Counts exposing (view)

{-| The cycle counts (H38): the list by state, with how far each has come. The model is `Listing`;
"New count" is the server's own form.
-}

import Api.Counts exposing (CountRow)
import Command
import Context exposing (Context)
import Copy.Counts as T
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
import Listing exposing (Msg(..))
import Route
import Ui


type alias Config a msg =
    { a | command : Command.Msg -> msg, editor : Html msg, blocked : Bool }


view : Context -> (Msg CountRow -> msg) -> Config a msg -> Listing.Model CountRow -> Html msg
view ctx toMsg config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.counts locale)
            , PageHeader.subtitle (T.intro locale)
            , PageHeader.actions
                (model.create
                    |> Maybe.map (\action -> [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "count-new", Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings settings ] action.label ])
                    |> Maybe.withDefault []
                )
            ]
        , config.editor
        , SegmentedControl.view
            [ SegmentedControl.id "counts-status"
            , SegmentedControl.label (T.state locale)
            , SegmentedControl.options (SegmentedControl.option "" (T.anyState locale) :: List.map (\s -> SegmentedControl.option s (T.stateName locale s)) [ "open", "counted", "approved", "cancelled" ])
            , SegmentedControl.selected (Listing.param "status" model)
            , SegmentedControl.onChange (SetParam "status" >> toMsg)
            , SegmentedControl.settings settings
            ]
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.counts locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 125 ]
                , Table.link (Table.columnId "title") (T.place locale) { text = \r -> String.replace (r.number ++ " · ") "" r.title, target = \r -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "counts" r.id)) } [ Table.minWidth 180 ]
                , Table.text (Table.columnId "date") (T.due locale) (.date >> Date.Text.short locale) [ Table.width 115 ]
                , Table.text (Table.columnId "by") (T.by locale) .by [ Table.unsortable, Table.width 120 ]
                , Table.text (Table.columnId "progress") (T.progress locale) (\r -> T.ofLines locale r.counted r.size) [ Table.unsortable, Table.alignRight, Table.width 125 ]
                , Table.int (Table.columnId "differences") (T.differences locale) .differences [ Table.unsortable, Table.width 180 ]
                , Table.status (Table.columnId "status") (T.state locale) (\r -> ( Ui.statusTone r.status, T.stateName locale r.status )) [ Table.width 130 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchCounts locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noCounts locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "counts-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
