module Main exposing (open, view)

import Klar.Drawer as Drawer
import Klar.Modal as Modal
import Ui


open model =
    Modal.open "bill-pay" model.modal


edit order model =
    Drawer.open ("edit-" ++ order.id) model.drawer


view settings model =
    let
        button domId label =
            Ui.action settings { id = domId, label = label } model.busy
    in
    [ button "bill-pay" "Pay"
    , Ui.row model.order ("edit-" ++ model.order.id)
    ]
