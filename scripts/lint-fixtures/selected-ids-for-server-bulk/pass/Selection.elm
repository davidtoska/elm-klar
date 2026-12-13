module Selection exposing (selected)

import Klar.Table as Table


attributes =
    [ Table.server { total = Just 10 } ]


selected ids state =
    Table.selection ids state


page ids state =
    Table.selectedIds ids state
