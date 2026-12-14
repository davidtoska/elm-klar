module RowDrawer exposing (update, view)

import Klar.Drawer as Drawer
import Klar.Table as Table


update msg model =
    case msg of
        OpenOrder id ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, open = Just id }, cmd )


view model =
    Table.view TableMsg [ Table.ariaLabel "Orders", Table.onRowClick (\order -> OpenOrder order.id) ] model.table
