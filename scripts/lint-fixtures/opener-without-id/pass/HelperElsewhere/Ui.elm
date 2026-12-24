module Ui exposing (action, row)

import Klar.Button as Button


action settings config busy =
    Button.view [ Button.id config.id, Button.settings settings, Button.loading busy ] config.label


row order domId =
    link order.name <| domId


link label domId =
    Button.view [ Button.id <| domId ] label
