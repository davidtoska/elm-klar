module Pages exposing (Pages, PagesMsg(..), initPages, withoutToasts)

{-| The state and the messages of the screens that live under `PagesMsg` (H15 to H20): split out of
`App` when it passed 800 lines.
-}

import Api exposing (Actor, DemoUser, User)
import Api.Print
import Api.Stock
import Api.Supply
import Desk
import Klar.Remote as Remote exposing (Remote)
import Klar.Tabs as Tabs
import Klar.Toast as Toast
import Page.Invoices
import Page.Ledger
import Page.Portal
import Page.PortalOffer
import Page.PortalOrder
import Page.PurchaseLines
import Page.Purchases
import Page.Receiving
import Page.Replenishment
import Page.Request
import Page.Requests
import Page.Shipment
import Page.ShipmentBoard
import Page.Shipments
import Page.StockLevels


{-| The state of the screens of H15 and H16: the portal (home, offer, order), the requests (list, page) and the stock (levels, ledger, batch).
-}
type alias Pages =
    { home : Remote Page.Portal.Home
    , offer : Remote Page.PortalOffer.Offer
    , order : Remote Page.PortalOrder.Order
    , request : Remote Page.Request.Request
    , requests : Page.Requests.Model
    , levels : Page.StockLevels.Model
    , ledger : Page.Ledger.Model
    , batch : Remote Api.Stock.Batch
    , replenishment : Page.Replenishment.Model
    , receiving : Page.Receiving.Model
    , deliveryBoard : Page.ShipmentBoard.Model
    , note : Remote Api.Print.Document
    , purchases : Page.Purchases.Model
    , shipments : Page.Shipments.Model
    , invoices : Page.Invoices.Model
    , shipment : Page.Shipment.Model
    , purchase : Remote Api.Supply.Purchase
    , purchaseLines : Page.PurchaseLines.Model
    , purchaseTabs : Tabs.State String
    , desk : Desk.Model
    }


type PagesMsg
    = HomeReply Int (Result Remote.Problem Page.Portal.Home)
    | OfferReply Int (Result Remote.Problem Page.PortalOffer.Offer)
    | OrderReply Int (Result Remote.Problem Page.PortalOrder.Order)
    | RequestReply Int (Result Remote.Problem Page.Request.Request)
    | RequestsMsg Page.Requests.Msg
    | LevelsMsg Page.StockLevels.Msg
    | LedgerMsg Page.Ledger.Msg
    | BatchReply Int (Result Remote.Problem Api.Stock.Batch)
    | ReplenishmentMsg Page.Replenishment.Msg
    | ReceivingMsg Page.Receiving.Msg
    | DeliveryBoardMsg Page.ShipmentBoard.Msg
    | NoteReply (Result Remote.Problem Api.Print.Document)
    | PurchasesMsg Page.Purchases.Msg
    | ShipmentsMsg Page.Shipments.Msg
    | InvoicesMsg Page.Invoices.Msg
    | ShipmentMsg Page.Shipment.Msg
    | PurchaseReply Int (Result Remote.Problem Api.Supply.Purchase)
    | PurchaseLinesMsg Page.PurchaseLines.Msg
    | PurchaseTabsMsg (Tabs.Msg String)
    | DeskMsg Desk.Msg


{-| A toast is about what was done on its page, and goes with it. (One that is left while the pointer is
on it would otherwise wait there: `Klar.Toast` hears of the pointer only while it is on the screen.)
-}
withoutToasts : Pages -> Pages
withoutToasts pages =
    let
        clear page =
            { page | toast = Toast.dismissAll page.toast }

        desk =
            pages.desk
    in
    { pages
        | receiving = clear pages.receiving
        , deliveryBoard = clear pages.deliveryBoard
        , desk = { desk | integrations = clear desk.integrations, policies = clear desk.policies, schedule = clear desk.schedule }
    }


initPages : Pages
initPages =
    { home = Remote.NotAsked, offer = Remote.NotAsked, order = Remote.NotAsked, request = Remote.NotAsked, requests = Page.Requests.init, levels = Page.StockLevels.init, ledger = Page.Ledger.init, batch = Remote.NotAsked, replenishment = Page.Replenishment.init, receiving = Page.Receiving.init, deliveryBoard = Page.ShipmentBoard.init, note = Remote.NotAsked, purchases = Page.Purchases.init, shipments = Page.Shipments.init, invoices = Page.Invoices.init, shipment = Page.Shipment.init, purchase = Remote.NotAsked, purchaseLines = Page.PurchaseLines.init "purchase-lines-grid", purchaseTabs = Tabs.init "purchase-tabs" "lines", desk = Desk.init }
