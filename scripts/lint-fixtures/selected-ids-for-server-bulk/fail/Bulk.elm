module Bulk exposing (selected)

import Klar.Table as Table


attributes =
    [ Table.server { total = Just 10 } ]


selected ids state =
    Table.selectedIds ids state
