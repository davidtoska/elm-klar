module Unsaved exposing (giveUp)

{-| What is typed and not saved, for the question "Leave without saving?" (`LeaveGuard`). A page tells the
guard with `setDirty` in the branch of its own messages, and `giveUp` is the one place where all of it is
dropped: a form that stayed typed after "Leave" would ask again on the next page.
-}

import App exposing (Model)
import Command
import DeskForms
import Klar.LeaveGuard as LeaveGuard
import Page.Customer
import Page.Order
import Page.PurchaseLines
import Page.Quotation
import Page.Shipment
import Page.StockLevels


{-| Another page is shown, or another person has signed in. Answers to what the page sent are late from now on
(`App.isOfPage`).
-}
giveUp : Model -> Model
giveUp model =
    let
        pages =
            model.pages

        mark =
            model.mark
    in
    { model
        | mark = { mark | page = mark.page + 1 }
        , command = Command.closeEditor model.command
        , customer = Page.Customer.init
        , customerForm = Nothing
        , order = Page.Order.init
        , quotation = Page.Quotation.init
        , pages =
            { pages
                | levels = Page.StockLevels.leave pages.levels
                , purchaseLines = Page.PurchaseLines.discard pages.purchaseLines
                , shipment = Page.Shipment.leave pages.shipment
                , desk = DeskForms.leave Nothing pages.desk
            }
        , guard = List.foldl (\source guard -> LeaveGuard.setDirty source False guard) model.guard (LeaveGuard.dirtySources model.guard)
    }
