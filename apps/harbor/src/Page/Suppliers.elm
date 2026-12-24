module Page.Suppliers exposing (view)

{-| Screen 44, Suppliers (H30): the list with the lead time, the share on time in the last twelve
months and the open purchases of each. The model is `Listing`.
-}

import Api.Sourcing exposing (SupplierRow)
import Context exposing (Context)
import Copy.Sourcing as T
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


view : Context -> (Msg SupplierRow -> msg) -> Listing.Model SupplierRow -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.suppliers locale)
            , PageHeader.subtitle (T.suppliersIntro locale)
            , PageHeader.actions
                (if model.create == Nothing then
                    []

                 else
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "supplier-new", Button.href (Link.internal (Route.href (Route.Route org (Route.Item "suppliers" "new")))), Button.settings settings ] (T.newSupplier locale) ]
                )
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "suppliers-currency"
            , SegmentedControl.label (T.currency locale)
            , SegmentedControl.options (SegmentedControl.option "" (T.anyCurrency locale) :: List.map (\c -> SegmentedControl.option c c) [ "NOK", "EUR" ])
            , SegmentedControl.selected (Listing.param "currency" model)
            , SegmentedControl.onChange (SetParam "currency" >> toMsg)
            , SegmentedControl.settings settings
            ]
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.supplierList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 110 ]
                , Table.link (Table.columnId "title") (T.name locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "suppliers" r.id)) } [ Table.minWidth 220 ]
                , Table.text (Table.columnId "currency") (T.currency locale) .currency [ Table.unsortable, Table.width 100 ]
                , Table.int (Table.columnId "leadDays") (T.leadDays locale) .leadDays [ Table.unsortable, Table.alignRight, Table.width 170 ]
                , Table.text (Table.columnId "onTime") (T.onTime locale) (\r -> T.onTimeText locale r.onTime r.due) [ Table.unsortable, Table.alignRight, Table.width 200 ]
                , Table.int (Table.columnId "openPurchases") (T.openPurchases locale) .openPurchases [ Table.unsortable, Table.alignRight, Table.width 140 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchSuppliers locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title" ])
            , Table.emptyState
                [ EmptyState.title (T.noSuppliers locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "suppliers-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
