module Named exposing (view)

import Klar.Table as Table


view model =
    Table.view TableMsg [ Table.columns columns, Table.rowId .id, Table.ariaLabel "Orders" ] model.table
