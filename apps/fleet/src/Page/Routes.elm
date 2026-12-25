module Page.Routes exposing (Config, view)

{-| The routes list (plan screen 12) on `ServerList`: the query is in the address (Main writes
it), the status is a parameter of the page, the window line says how the list was cut, quick
filters narrow it and the CSV link downloads the whole answer.
-}

import Api
import Api.Routes exposing (Row)
import Context exposing (Context)
import Copy
import Copy.Bulk as BulkWords
import Copy.Orders as OrderWords
import Copy.Routes as Words
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Lists
import RouteState
import StatusRule
import Ui


type alias Config msg =
    { context : Context
    , page : Lists.Page Row
    , toMsg : Lists.Msg Row -> msg
    , canExport : Bool
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Words.routes locale)
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick (config.toMsg Lists.Refresh), Button.settings settings ] (Copy.refresh locale) ]
            ]
        , ServerList.viewSavedViews (config.toMsg << Lists.Table)
            [ SavedViews.label (BulkWords.viewsLabel locale)
            , SavedViews.remote (Remote.map (\_ -> []) config.page.views)
            , SavedViews.onRetry (config.toMsg Lists.RetryViews)
            , SavedViews.settings settings
            ]
            config.page.list
        , Select.view (config.toMsg << Lists.Status)
            [ Select.label (OrderWords.statusFilter locale)
            , Select.placeholder (OrderWords.allStatuses locale)
            , Select.clearable
            , Select.options (List.map (\value -> Select.option value (Words.statusName locale value)) RouteState.statuses)
            , Select.settings settings
            ]
            config.page.status
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\name ->
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("quick-" ++ name)
                        , Button.onClick (config.toMsg (Lists.Quick name))
                        , Button.settings settings
                        ]
                        (Words.quickFilter locale name)
                )
                [ "violations", "today", "out", "all" ]
            )
        , windowLine config
        , if config.canExport then
            Ui.exportLink config.context (Api.exportUrl "routes" (ServerList.query config.page.list) (ServerList.params config.page.list ++ StatusRule.params (ServerList.rule config.page.list)))

          else
            Layout.stack [] []
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .code
            , Table.columns
                [ Table.link (Table.columnId "code")
                    (Words.word locale "code")
                    { text = .code, target = \r -> Link.internal ("/routes/" ++ String.fromInt r.id) }
                    [ Table.width 150 ]
                , Table.text (Table.columnId "day") (Words.word locale "day") (\r -> Ui.dateText settings r.plannedOn) [ Table.width 115 ]
                , Table.status (Table.columnId "status") (Copy.statusLabel locale) (\r -> ( Ui.routeTone r.status, Words.statusName locale r.status )) []
                , Table.text (Table.columnId "driver") (Words.word locale "driver") (\r -> Maybe.withDefault (Words.unassigned locale) r.driverName) [ Table.minWidth 130 ]
                , Table.text (Table.columnId "vehicle") (Words.word locale "vehicle") (\r -> Maybe.withDefault (Words.unassigned locale) r.plate) [ Table.width 115 ]
                , Table.text (Table.columnId "stops") (Words.word locale "stops") (\r -> String.fromInt r.stopsDone ++ " / " ++ String.fromInt r.stopsTotal) [ Table.width 90, Table.alignRight ]
                , Table.text (Table.columnId "km") (Words.word locale "kilometres") (\r -> Format.decimal locale 1 (toFloat r.plannedKmX10 / 10)) [ Table.width 115, Table.alignRight ]
                , Table.custom (Table.columnId "violations") (Words.word locale "violations") (violationCell config.context) []
                , Table.int (Table.columnId "late") (Words.word locale "lateStops") .lateStops [ Table.width 110, Table.alignRight ]
                , Table.text (Table.columnId "depot") (OrderWords.depot locale) .depotName []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "code", "day", "status", "stops", "km" ])
            , Table.searchable
            , Table.searchPlaceholder (Words.searchRoutes locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (Words.routes locale)
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Words.noRoutes locale) ]
            , Table.noMatchState [ EmptyState.title (Words.noRoutes locale), EmptyState.description (OrderWords.tryAnotherSearch locale) ]
            ]
            config.page.list
        ]


{-| A badge with the number of hard rules the plan breaks, nothing for a route that breaks none.
-}
violationCell : Context -> Row -> Html msg
violationCell ctx row =
    if row.hardViolations > 0 then
        Badge.status Theme.Danger (Words.violationBadge ctx.locale row.hardViolations)

    else
        Text.muted "-"


{-| The list says how it was cut (plan 6.2), with the link that takes the cut away.
-}
windowLine : Config msg -> Html msg
windowLine config =
    case config.page.window of
        ( days, Just from ) ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Text.caption (Words.windowLine config.context.locale days (Ui.dateText config.context.settings from))
                , Button.view [ Button.ghost, Button.small, Button.onClick (config.toMsg (Lists.Quick "allDates")), Button.settings config.context.settings ] (OrderWords.allDatesLink config.context.locale)
                ]

        _ ->
            Layout.stack [] []
