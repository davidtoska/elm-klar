module Page.List exposing (Config, recordHref, view)

{-| The generic list of one record kind: a server table with search, sort and pages, the
create action and the export of every matching row.
-}

import Api.Records exposing (Action, Page, Record)
import Context exposing (Context)
import Copy
import Copy.Record as T
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Narrowed
import Route exposing (Route)
import Ui
import Url


type alias Config msg =
    { table : Table.Msg -> msg
    , openAction : Action -> msg
    , refresh : msg
    , exportPath : String
    , blocked : Bool
    , query : String
    }


view : Context -> Config msg -> Route -> Remote Page -> Table.State String -> Html msg
view ctx config route page table =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        filters =
            Narrowed.hidden config.query
    in
    Layout.stack [ Layout.gap 4 ]
        [ Narrowed.note ctx (Route.kind route) (Route.href route) filters
        , Table.view config.table
            [ Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.ariaLabel (Route.title locale route)
            , Table.remote (Remote.map .rows page)
            , Table.server { total = Just (Remote.toMaybe page |> Maybe.map .total |> Maybe.withDefault 0) }
            , Table.columns
                [ Table.text (Table.columnId "title") (Copy.record locale) .title [ Table.cell (\r -> Link.view [ Link.settings settings ] (Link.internal (recordHref route r)) r.title), Table.minWidth 240, Table.wrap ]
                , Table.status (Table.columnId "status") (Copy.state locale) (\r -> ( Ui.statusTone r.status, Status.name locale r.status )) []
                , Table.int (Table.columnId "revision") (Copy.revision locale) .revision [ Table.unsortable ]
                , Table.text (Table.columnId "updated") (Copy.lastSaved locale) (.updated >> Date.Text.moment settings) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchRecords locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings settings
            , Table.onRetry config.refresh
            , Table.onRefresh config.refresh
            , Table.emptyState [ EmptyState.title (Copy.noMatching locale), EmptyState.description (T.tryAnother locale ((Remote.toMaybe page |> Maybe.andThen .create) /= Nothing)) ]
            , Table.toolbarActions
                ((Remote.toMaybe page
                    |> Maybe.andThen .create
                    |> Maybe.map
                        (\action ->
                            [ Button.view
                                [ Button.primary
                                , Button.icon Icon.plus
                                , if Route.kind route == "imports" then
                                    Button.href (Link.internal (Route.href (Route.forRecord route.org "imports" "prices")))

                                  else
                                    Button.onClick (config.openAction action)
                                , Button.disabled config.blocked
                                , Button.settings settings
                                ]
                                action.label
                            ]
                        )
                    |> Maybe.withDefault []
                 )
                    ++ [ if not (List.isEmpty filters) || not (ctx.can "export.csv") then
                            Html.text ""

                         else
                            Button.view [ Button.secondary, Button.icon Icon.download, Button.newTab, Button.settings settings, Button.href (Link.internal ("/api/v1/" ++ config.exportPath ++ "?kind=" ++ Route.kind route ++ "&search=" ++ Url.percentEncode (Table.search table))) ] (Copy.exportMatching locale)
                       ]
                )
            ]
            table
        ]


{-| A record's address in the organisation of the current route.
-}
recordHref : Route -> Record -> String
recordHref route record =
    Route.href (Route.forRecord route.org record.kind record.id)
