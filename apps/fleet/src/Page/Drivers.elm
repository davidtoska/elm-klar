module Page.Drivers exposing (Config, view)

{-| The drivers list on `ServerList` (plan screen 17): search, sort, a status filter, the licence
as quick buttons, the query in the address and the CSV of everything that matches.
-}

import Api
import Api.Drivers exposing (Row)
import Context exposing (Context)
import Copy
import Copy.Drivers as Words
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Lists
import Ui


type alias Config msg =
    { context : Context
    , page : Lists.Page Row
    , toMsg : Lists.Msg Row -> msg
    , canWrite : Bool
    , canExport : Bool
    }


view : Config msg -> Html msg
view config =
    let
        settings =
            config.context.settings

        locale =
            config.context.locale

        word =
            Words.word locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (word "title")
            , PageHeader.actions
                ((if config.canWrite then
                    [ Button.view [ Button.primary, Button.id "drivers-new", Button.icon Icon.plus, Button.href (Link.internal "/drivers/new"), Button.settings settings ] (word "new") ]

                  else
                    []
                 )
                    ++ [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick (config.toMsg Lists.Refresh), Button.settings settings ] (Copy.refresh locale) ]
                )
            ]
        , Select.view (config.toMsg << Lists.Status)
            [ Select.label (word "statusFilter")
            , Select.placeholder (word "allStatuses")
            , Select.clearable
            , Select.options [ Select.option "active" (word "active"), Select.option "inactive" (word "inactive") ]
            , Select.settings settings
            ]
            config.page.status
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\name ->
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("licence-" ++ name)
                        , Button.onClick (config.toMsg (Lists.Quick name))
                        , Button.settings settings
                        ]
                        (if name == "all" then
                            word "allLicences"

                         else
                            name
                        )
                )
                [ "all", "B", "C1", "C", "CE" ]
            )
        , if config.canExport then
            Ui.exportLink config.context (Api.exportUrl "drivers" (ServerList.query config.page.list) (ServerList.params config.page.list))

          else
            Html.text ""
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.columns
                [ Table.link (Table.columnId "employeeNo")
                    (word "employeeNo")
                    { text = .employeeNo, target = \d -> Link.internal ("/drivers/" ++ String.fromInt d.id) }
                    [ Table.width 125 ]
                , Table.text (Table.columnId "name") (word "name") .name [ Table.minWidth 165 ]
                , Table.text (Table.columnId "depot") (word "depot") .depotName []
                , Table.text (Table.columnId "licence") (word "licence") .licence [ Table.width 100 ]
                , Table.text (Table.columnId "licenceExpiresOn") (word "licenceExpires") (\d -> Ui.dateText settings d.licenceExpiresOn) [ Table.width 145 ]
                , Table.text (Table.columnId "phone") (word "phone") .phone [ Table.width 130 ]
                , Table.badge (Table.columnId "status")
                    (word "status")
                    (\d ->
                        if not d.active then
                            ( Theme.Neutral, word "inactive" )

                        else if d.absent then
                            ( Theme.Warning, word "absentToday" )

                        else
                            ( Theme.Success, word "active" )
                    )
                    []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "employeeNo", "name", "depot", "licence", "licenceExpiresOn" ])
            , Table.searchable
            , Table.searchPlaceholder (word "search")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "title")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (word "noDrivers"), EmptyState.description (word "tryAnother") ]
            ]
            config.page.list
        ]
