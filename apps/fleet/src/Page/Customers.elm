module Page.Customers exposing (Config, view)

{-| The customers list on `ServerList` (plan screen 7): search, sort, a status filter, a segment
filter as quick buttons, the query in the address and the CSV of everything that matches.
-}

import Api
import Api.Customers exposing (Row)
import Context exposing (Context)
import Copy
import Copy.Customers as Words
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
                    [ Button.view [ Button.primary, Button.id "customers-new", Button.icon Icon.plus, Button.href (Link.internal "/customers/new"), Button.settings settings ] (word "new") ]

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
                        , Button.id ("segment-" ++ name)
                        , Button.onClick (config.toMsg (Lists.Quick name))
                        , Button.settings settings
                        ]
                        (if name == "all" then
                            word "allSegments"

                         else
                            Words.segmentName locale name
                        )
                )
                [ "all", "pharmacy", "building", "grocery", "retail", "webshop", "public" ]
            )
        , Ui.exportLink config.context (Api.exportUrl "customers" (ServerList.query config.page.list) (ServerList.params config.page.list))
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.columns
                [ Table.link (Table.columnId "number")
                    (word "number")
                    { text = .number, target = \c -> Link.internal ("/customers/" ++ String.fromInt c.id) }
                    [ Table.width 115 ]
                , Table.text (Table.columnId "name") (word "name") .name [ Table.minWidth 220 ]
                , Table.text (Table.columnId "segment") (word "segment") (\c -> Words.segmentName locale c.segment) [ Table.width 135 ]
                , Table.text (Table.columnId "serviceClass") (word "serviceClass") (\c -> word c.serviceClass) [ Table.width 130 ]
                , Table.int (Table.columnId "orders") (word "orders") .orders [ Table.alignRight ]
                , Table.badge (Table.columnId "status")
                    (word "status")
                    (\c ->
                        if c.active then
                            ( Theme.Success, word "active" )

                        else
                            ( Theme.Neutral, word "inactive" )
                    )
                    []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "name", "segment", "serviceClass" ])
            , Table.searchable
            , Table.searchPlaceholder (word "search")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "title")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (word "noCustomers"), EmptyState.description (word "tryAnother") ]
            ]
            config.page.list
        ]
