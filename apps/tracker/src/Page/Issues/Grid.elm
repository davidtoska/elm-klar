module Page.Issues.Grid exposing (issueTable)

{-| The issue list's table: columns, row actions, bulk actions and the empty state.
-}

import Api
import Context exposing (Context)
import Copy
import Copy.Bulk as TextB
import Copy.Issues as Text
import Copy.Views as CopyViews
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.Issues.Types exposing (Kind(..), Model, Msg(..))
import Route
import Ui


issueTable : Context -> Model -> Html Msg
issueTable ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ServerList.viewTable ListMsg
        ([ Table.rowId Ids.int .id
         , Table.rowLabel .key
         , Table.ariaLabel (Context.issuesTitle ctx)
         , Table.columns
            [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 110, Table.cell (\i -> Link.view [ Link.settings ctx.settings ] (Link.internal ("/issues/" ++ i.key)) i.key) ]
            , Table.text (Table.columnId "title") (Copy.title l) .title [ Table.minWidth 280, Table.wrap ]
            , Table.text (Table.columnId "type") "Type" (\i -> Copy.issueType l i.issueType) [ Table.width 110, Table.unsortable ]
            , Table.status (Table.columnId "status") (Copy.status l) (\i -> ( Ui.categoryTone i.statusCategory, i.statusName )) [ Table.width 140 ]
            , Table.status (Table.columnId "priority") (Copy.priority l) (\i -> ( Ui.priorityTone i.priority, Copy.priorityName l i.priority )) [ Table.width 120 ]
            , Table.maybeInt (Table.columnId "estimate") (Copy.estimate l) Api.pointsOf [ Table.width 90, Table.alignRight ]
            , Table.text (Table.columnId "assignee") (Copy.assignee l) (\i -> Ui.assigneeText l i.assigneeName) [ Table.width 170 ]
            , Table.text (Table.columnId "updated") (Copy.updated l) (.updatedAt >> Ui.timeText ctx.settings) [ Table.width 120 ]
            ]
         , Table.searchable
         , Table.searchPlaceholder (Copy.searchIssues l)
         , Table.pageSizes [ 25, 50, 100 ]
         , Table.settings ctx.settings
         , Table.onRowClick OpenIssue
         , Table.rowActions
            (\issue ->
                -- A real link: Ctrl+click or the middle button opens the issue in a new tab.
                Menu.link (Text.openIssue l) (Link.internal ("/issues/" ++ issue.key))
                    :: (if ctx.can "issue.edit" && not issue.archived then
                            [ Menu.item (Text.assignToMe l) (AssignMe issue) ]

                        else
                            []
                       )
                    ++ (if ctx.can "issue.delete" && not issue.archived then
                            [ Menu.item (TextB.rowDelete l) (DeleteIssue issue) ]

                        else
                            []
                       )
            )
         , Table.emptyState [ EmptyState.title (emptyTitle l model.kind), EmptyState.settings ctx.settings ]
         ]
            ++ (if ctx.can "issue.bulk" then
                    [ Table.selectable
                    , Table.bulkActions
                        (Button.view [ Button.small, Button.id "bulk-open", Button.onClick (OpenBulk "status"), Button.settings ctx.settings ] (Copy.editSelected l)
                            :: (if ctx.can "issue.delete" then
                                    [ Button.view [ Button.small, Button.danger, Button.id "bulk-delete-open", Button.onClick (OpenBulk "delete"), Button.settings ctx.settings ] (TextB.rowDelete l) ]

                                else
                                    []
                               )
                        )
                    ]

                else
                    []
               )
        )
        model.list


emptyTitle : Locale -> Kind -> String
emptyTitle l kind =
    case kind of
        AllIssues ->
            Copy.noIssues l

        MineIssues tab ->
            CopyViews.myEmpty l (Route.myCode tab)
