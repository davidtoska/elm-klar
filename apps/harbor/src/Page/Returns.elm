module Page.Returns exposing (view)

{-| Screen 47, Returns (H31): the list by state and reason. A customer sees its own. The model is
`Listing`.
-}

import Api.Quality exposing (ReturnRow)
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
import Listing exposing (Msg(..))
import Narrowed
import Route
import Ui


view : Context -> (Msg ReturnRow -> msg) -> Listing.Model ReturnRow -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        org =
            ctx.user.actor.org

        customer =
            ctx.user.actor.role == "customer"

        segmented name label options =
            SegmentedControl.view
                [ SegmentedControl.id ("returns-" ++ name)
                , SegmentedControl.label label
                , SegmentedControl.options options
                , SegmentedControl.selected (Listing.param name model)
                , SegmentedControl.onChange (SetParam name >> toMsg)
                , SegmentedControl.settings settings
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (T.returns locale)
            , PageHeader.subtitle
                (if customer then
                    T.yourReturnsIntro locale

                 else
                    T.returnsIntro locale
                )
            , PageHeader.actions
                (if ctx.can "returns.create" then
                    [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "return-new", Button.href (Link.internal (Route.href (Route.Route org (Route.Item "returns" "new")))), Button.settings settings ] (T.newReturn locale) ]

                 else
                    []
                )
            ]
        , segmented "status" (T.state locale) (SegmentedControl.option "" (T.anyState locale) :: List.map (\s -> SegmentedControl.option s (T.stateName locale s)) [ "requested", "authorized", "received", "inspected", "resolved", "rejected" ])
        , segmented "cause" (T.reason locale) (SegmentedControl.option "" (T.anyReason locale) :: List.map (\c -> SegmentedControl.option c (T.cause locale c)) T.causes)
        , Narrowed.note ctx "returns" (Route.listHref org "returns" "") (List.filter (\( name, _ ) -> List.member name [ "quick", "from", "to" ]) (ServerList.params model.list))
        , ServerList.viewTable (ListMsg >> toMsg)
            [ Table.ariaLabel (T.returnList locale)
            , Table.settings settings
            , Table.columns
                (List.filterMap identity
                    [ Just (Table.link (Table.columnId "number") (T.number locale) { text = .number, target = \r -> Link.internal (Route.href (Route.forRecord org "returns" r.id)) } [ Table.width 115 ])
                    , Just (Table.text (Table.columnId "title") (T.product locale) (\r -> String.replace (r.number ++ " · ") "" r.title) [ Table.minWidth 160 ])
                    , if customer then
                        Nothing

                      else
                        Just (Table.text (Table.columnId "party") (T.customer locale) .party [ Table.unsortable, Table.minWidth 140 ])
                    , Just (Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.unsortable, Table.alignRight, Table.width 85 ])
                    , Just (Table.text (Table.columnId "cause") (T.reason locale) (.cause >> T.cause locale) [ Table.unsortable, Table.width 110 ])
                    , Just (Table.text (Table.columnId "date") (T.requested locale) (.date >> Date.Text.short locale) [ Table.width 115 ])
                    , Just (Table.status (Table.columnId "status") (T.state locale) (\r -> ( Ui.statusTone r.status, T.stateName locale r.status )) [ Table.width 125 ])
                    , Just (Table.text (Table.columnId "age") (T.age locale) (openFor ctx) [ Table.unsortable, Table.alignRight, Table.width 90 ])
                    ]
                )
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.searchable
            , Table.searchPlaceholder (T.searchReturns locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "number", "title", "date", "status" ])
            , Table.emptyState
                [ EmptyState.title (T.noReturns locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "returns-clear", Button.onClick (toMsg ClearFilters), Button.settings settings ] (T.clearFilters locale) ]
                ]
            ]
            model.list
        ]


openFor : Context -> ReturnRow -> String
openFor ctx row =
    if List.member row.status [ "resolved", "rejected" ] then
        ""

    else
        T.days ctx.locale row.age
