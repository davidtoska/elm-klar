module Page.List exposing (Config, path, recordHref, view)

{-| The generic list of one record kind: a server table with search, sort and pages, the
create action and the export of every matching row.
-}

import Api.Records exposing (Action, Page, Record)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Route exposing (Route)
import Ui
import Url
import Url.Builder


type alias Config msg =
    { table : Table.Msg -> msg
    , openAction : Action -> msg
    , refresh : msg
    , exportPath : String
    , blocked : Bool
    }


view : Settings -> Config msg -> Route -> Remote Page -> Table.State String -> Html msg
view settings config route page table =
    let
        t =
            Copy.text (Settings.locale settings)
    in
    Table.view config.table
        [ Table.rowId Ids.string .id
        , Table.rowLabel .title
        , Table.remote (Remote.map .rows page)
        , Table.server { total = Just (Remote.toMaybe page |> Maybe.map .total |> Maybe.withDefault 0) }
        , Table.columns
            [ Table.text (Table.columnId "title") (t "Record") .title [ Table.cell (\r -> Link.view [] (Link.internal (recordHref route r)) r.title), Table.minWidth 240, Table.wrap ]
            , Table.status (Table.columnId "status") (t "State") (\r -> ( Ui.statusTone r.status, r.status )) []
            , Table.int (Table.columnId "revision") (t "Revision") .revision [ Table.unsortable ]
            , Table.text (Table.columnId "updated") (t "Last saved") (.updated >> String.left 19 >> String.replace "T" " ") []
            ]
        , Table.searchable
        , Table.searchPlaceholder (t "Search records")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.settings settings
        , Table.onRetry config.refresh
        , Table.onRefresh config.refresh
        , Table.emptyState [ EmptyState.title (t "No matching records"), EmptyState.description "Try another search, or create the first record when your role permits it." ]
        , Table.toolbarActions
            ((Remote.toMaybe page |> Maybe.andThen .create |> Maybe.map (\action -> [ Button.view [ Button.primary, Button.icon Icon.plus, Button.onClick (config.openAction action), Button.disabled config.blocked ] action.label ]) |> Maybe.withDefault [])
                ++ [ Button.view [ Button.secondary, Button.icon Icon.download, Button.newTab, Button.href (Link.internal ("/api/v1/" ++ config.exportPath ++ "?kind=" ++ route.kind ++ "&search=" ++ Url.percentEncode (Table.search table))) ] (t "Export all matching") ]
            )
        ]
        table


{-| The list request for a kind: search, sort, direction and page from the table.
-}
path : String -> Table.State String -> String
path kind table =
    let
        query =
            Table.query table

        ( sort, direction ) =
            List.head query.sort |> Maybe.withDefault ( Table.columnId "title", Table.Ascending )
    in
    Url.Builder.relative [ kind ]
        [ Url.Builder.string "search" query.search
        , Url.Builder.string "sort" (Table.columnName sort)
        , Url.Builder.string "direction"
            (if direction == Table.Ascending then
                "asc"

             else
                "desc"
            )
        , Url.Builder.int "page" query.page
        , Url.Builder.int "pageSize" query.pageSize
        ]


{-| A record's address in the organisation of the current route.
-}
recordHref : Route -> Record -> String
recordHref route record =
    Route.href (Route route.org record.kind record.id)
