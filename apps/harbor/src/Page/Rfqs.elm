module Page.Rfqs exposing (view)

{-| Screen 46, Requests for offers (H30): the list with the need date, the last day to answer and
how many of the invited suppliers have answered. The model is `Listing`.
-}

import Api.Sourcing exposing (RfqRow)
import Context exposing (Context)
import Copy.Sourcing as T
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


view : Context -> (Msg RfqRow -> msg) -> Listing.Model RfqRow -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        day read =
            read >> Date.Text.short locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.rfqs locale)
            , PageHeader.subtitle (T.rfqsIntro locale)
            , PageHeader.actions
                (if model.create == Nothing then
                    []

                 else
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "rfq-new", Button.href (Link.internal (Route.href (Route.Route org (Route.Item "rfqs" "new")))), Button.settings settings ] (T.newRfq locale) ]
                )
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "rfqs-status"
            , SegmentedControl.label (T.state locale)
            , SegmentedControl.options (SegmentedControl.option "" (T.anyState locale) :: List.map (\s -> SegmentedControl.option s (T.stateName locale s)) [ "open", "answered", "awarded", "closed" ])
            , SegmentedControl.selected (Listing.param "status" model)
            , SegmentedControl.onChange (SetParam "status" >> toMsg)
            , SegmentedControl.settings settings
            ]
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.rfqList locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (T.number locale) .number [ Table.width 120 ]
                , Table.link (Table.columnId "title") (T.product locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org "rfqs" r.id)) } [ Table.minWidth 240 ]
                , Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.unsortable, Table.alignRight, Table.width 100 ]
                , Table.text (Table.columnId "needBy") (T.needBy locale) (day .needBy) [ Table.unsortable, Table.width 140 ]
                , Table.text (Table.columnId "date") (T.answerBy locale) (day .answerBy) [ Table.width 140 ]
                , Table.text (Table.columnId "answers") (T.answers locale) (\r -> T.answeredOf r.offers r.invited) [ Table.unsortable, Table.alignRight, Table.width 100 ]
                , Table.status (Table.columnId "status") (T.state locale) (\r -> ( Ui.statusTone r.status, T.stateName locale r.status )) [ Table.width 190 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchRfqs locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noRfqs locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "rfqs-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]
