module Page.Vehicles exposing (Config, view)

{-| The vehicles list on `ServerList` (plan screen 20): search, sort, a status filter, the kind
and "service due" as quick buttons, the query in the address and the CSV of everything that
matches.
-}

import Api
import Api.Vehicles exposing (Row)
import Context exposing (Context)
import Copy
import Copy.Vehicles as Words
import Html exposing (Html)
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
import Lists
import Ui


type alias Config msg =
    { context : Context
    , page : Lists.Page Row
    , toMsg : Lists.Msg Row -> msg
    , canWrite : Bool
    , canExport : Bool
    }


quickNames : List String
quickNames =
    [ "all", "serviceDue", "van", "electric_van", "box_truck", "truck", "reefer_van", "reefer_truck", "cargo_bike" ]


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
                    [ Button.view [ Button.primary, Button.id "vehicles-new", Button.icon Icon.plus, Button.href (Link.internal "/vehicles/new"), Button.settings settings ] (word "new") ]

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
            , Select.options (Ui.statusOptions locale [ "in_service", "workshop", "retired" ])
            , Select.settings settings
            ]
            config.page.status
        , Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            (List.map
                (\name ->
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("vehicle-kind-" ++ name)
                        , Button.onClick (config.toMsg (Lists.Quick name))
                        , Button.settings settings
                        ]
                        (case name of
                            "all" ->
                                word "allKinds"

                            "serviceDue" ->
                                word "serviceDue"

                            _ ->
                                Words.kindName locale name
                        )
                )
                quickNames
            )
        , if config.canExport then
            Ui.exportLink config.context (Api.exportUrl "vehicles" (ServerList.query config.page.list) (ServerList.params config.page.list))

          else
            Html.text ""
        , ServerList.viewTable (config.toMsg << Lists.Table)
            [ Table.rowId Ids.int .id
            , Table.rowLabel .plate
            , Table.columns
                [ Table.link (Table.columnId "plate")
                    (word "plate")
                    { text = .plate, target = \v -> Link.internal ("/vehicles/" ++ String.fromInt v.id) }
                    [ Table.width 115 ]
                , Table.text (Table.columnId "depot") (word "depot") .depotName []
                , Table.text (Table.columnId "kind") (word "kind") (\v -> Words.kindName locale v.kind) []
                , Table.int (Table.columnId "capacity") (word "capacity") (.capacityG >> Ui.kilos) [ Table.alignRight ]
                , Table.int (Table.columnId "odometer") (word "odometer") .odometerKm [ Table.alignRight ]
                , Table.text (Table.columnId "service") (word "nextService") (\v -> v.nextDueOn |> Maybe.map (Ui.dateText settings) |> Maybe.withDefault "") [ Table.width 130 ]
                , Table.status (Table.columnId "status") (word "status") (\v -> ( Ui.vehicleTone v.status, Words.statusName locale v.status )) []
                ]
            , Table.sortableColumns (List.map Table.columnId [ "plate", "depot", "kind", "capacity", "odometer", "status" ])
            , Table.searchable
            , Table.searchPlaceholder (word "search")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "title")
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (word "noVehicles"), EmptyState.description (word "tryAnother") ]
            ]
            config.page.list
        ]
