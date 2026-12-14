module RowModuleButtonDialog exposing (update, view)

import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.Modal as Modal
import Klar.Table as Table


update msg model =
    case msg of
        OpenOrder id ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, open = Just id }, cmd )

        OpenExport ->
            let
                ( modal, cmd ) =
                    Modal.open "" model.export
            in
            ( { model | export = modal }, cmd )


view model =
    [ Button.view [ Button.onClick OpenExport ] "Export"
    , Table.view TableMsg [ Table.ariaLabel "Orders", Table.onRowClick (\order -> OpenOrder order.id) ] model.table
    ]
