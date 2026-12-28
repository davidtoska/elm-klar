module App exposing (Mark, Model, Msg(..), authenticationFailure, commandEnv, context, createAction, currentActor, currentUser, customersDid, get, isOfPage, isOfSession, listDid, marked, orderMsg, ordersDid, ordersMsg, persistPreferences, quotationMsg, quotationsDid, recordRoute, scoped, screen, searchBox, settleReply, shortcuts, signedOut, viewsEnv, visit)

{-| Main's model, its messages and the small helpers every part of Main uses. `Pages` holds the screens' state.
-}

import Api exposing (Actor, DemoUser, User)
import Api.Print
import Api.Records exposing (Detail, Outcome, Page, Workspace)
import Api.Stock
import Api.Supply
import Browser
import Browser.Navigation as Nav
import Command
import Context exposing (Context)
import Copy
import Copy.Quotation as T
import Desk
import Dict
import File exposing (File)
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Live
import Page.Customer
import Page.CustomerForm
import Page.Customers as Customers
import Page.Invoices
import Page.Ledger
import Page.Order
import Page.Orders as Orders
import Page.Portal
import Page.PortalOffer
import Page.PortalOrder
import Page.PurchaseLines
import Page.Purchases
import Page.Quotation
import Page.Quotations as Quotations
import Page.Receiving
import Page.Replenishment
import Page.Request
import Page.Requests
import Page.Shipment
import Page.ShipmentBoard
import Page.Shipments
import Page.SignIn as SignIn
import Page.StockLevels
import Pages exposing (Pages, PagesMsg(..))
import Palette
import Route exposing (Route)
import Screen exposing (Screen(..))
import Task
import Time
import Views


type alias Model =
    { key : Nav.Key
    , nonce : String
    , route : Route
    , shell : AppShell.State String
    , guard : LeaveGuard.Guard String Route
    , settings : Settings.Settings
    , browserLocale : Locale.Locale
    , session : Remote User
    , previousActor : Maybe Actor
    , signIn : SignIn.Model
    , userMenu : Menu.State
    , workspace : Remote Workspace
    , page : Remote Page
    , detail : Remote Detail
    , table : Table.State String
    , command : Command.State
    , generation : Int
    , notice : Maybe ( Theme.Tone, String )
    , noticeFor : Maybe Route
    , uploading : Bool
    , customers : Customers.Model
    , query : String
    , customer : Page.Customer.Model
    , customerForm : Maybe Page.CustomerForm.Model
    , orders : Orders.Model
    , order : Page.Order.Model
    , quotation : Page.Quotation.Model
    , quotations : Quotations.Model
    , shortcuts : Shortcut.State
    , pages : Pages
    , live : Live.Model
    , palette : Palette.Model
    , wanted : Maybe String
    , leaving : Bool
    , mark : Mark
    }


{-| When a command was sent: `person` counts the people who have used this window, `signIns` every sign-in, also
the same person's, and `page` the times what was typed on a page was given up (`Unsaved.giveUp`).
-}
type alias Mark =
    { person : Int, signIns : Int, page : Int }


type Msg
    = From Mark Msg
    | ShellMsg AppShell.Msg
    | LiveMsg Live.Msg
    | GuardMsg LeaveGuard.Msg
    | LinkClicked Browser.UrlRequest
    | SessionReply Int (Result Remote.Problem User)
    | WorkspaceReply Int (Result Remote.Problem Workspace)
    | PageReply Int (Result Remote.Problem Page)
    | DetailReply Int (Result Remote.Problem Detail)
    | SignInMsg SignIn.Msg
    | UserMenuMsg Menu.Msg
    | SwitchDemoUser DemoUser
    | DemoSwitched (Result Remote.Problem User)
    | Logout
    | LoggedOut (Result Remote.Problem Bool)
    | TableMsg Table.Msg
    | CommandMsg Command.Msg
    | Refresh
    | LanguageSaved
    | Tick Time.Posix
    | ToggleLocale
    | SetLocale Locale.Locale
    | SetMode Theme.Mode
    | SetDensity Theme.Density
    | DismissNotice
    | ChooseFile
    | FileChosen File
    | FileUploaded Int (Result Remote.Problem Outcome)
    | CustomersMsg Customers.Msg
    | CustomerMsg Page.Customer.Msg
    | CustomerFormMsg Page.CustomerForm.Msg
    | OrdersMsg Orders.Msg
    | OrderMsg Page.Order.Msg
    | QuotationMsg Page.Quotation.Msg
    | QuotationsMsg Quotations.Msg
    | ShortcutMsg Shortcut.Msg
    | PaletteMsg Palette.Msg
    | PagesMsg PagesMsg
    | FocusOn (List String)
    | NoOp


currentUser : Model -> Maybe User
currentUser model =
    Remote.toMaybe model.session


currentActor : Model -> Maybe Actor
currentActor model =
    currentUser model |> Maybe.map .actor


context : Model -> User -> Context
context model user =
    Context.init model.settings user model.nonce


{-| What a list with saved views needs (`Views`).
-}
viewsEnv : Model -> Views.Env
viewsEnv model =
    { scope = scoped model, locale = Settings.locale model.settings, seed = model.nonce }


scoped : Model -> String -> String
scoped model =
    Api.scoped (currentActor model)


get : Model -> String -> D.Decoder a -> (Result Remote.Problem a -> Msg) -> Cmd Msg
get model path decoder toMsg =
    Api.get (scoped model path) decoder toMsg


{-| Tells the guard whether the lines of the document on this page have something that is not saved: of an
order, a quotation or a draft purchase, one page at a time. Without a person the mark stays as it was.
-}
marked : (Context -> Model -> Bool) -> Model -> Model
marked isDirty model =
    case currentUser model of
        Just user ->
            { model | guard = LeaveGuard.setDirty "lines" (isDirty (context model user) model) model.guard }

        Nothing ->
            model


{-| A step of the customer list: its commands, and the address it says the list is at now.
-}
customersDid : Model -> ( Customers.Model, Cmd Customers.Msg, Customers.Out ) -> ( Model, Cmd Msg )
customersDid model ( customers, cmd, out ) =
    listDid { model | customers = customers } (Cmd.map CustomersMsg cmd) out


{-| A step of the order list (H12), as `customersDid`.
-}
ordersMsg : Orders.Msg -> Model -> ( Model, Cmd Msg )
ordersMsg inner model =
    case currentUser model of
        Just user ->
            Orders.update (context model user) (viewsEnv model) inner model.orders |> ordersDid model

        Nothing ->
            ( model, Cmd.none )


ordersDid : Model -> ( Orders.Model, Cmd Orders.Msg, Orders.Out ) -> ( Model, Cmd Msg )
ordersDid model ( orders, cmd, out ) =
    listDid { model | orders = orders } (Cmd.map OrdersMsg cmd) out


quotationsDid : Model -> ( Quotations.Model, Cmd Quotations.Msg, Quotations.Out ) -> ( Model, Cmd Msg )
quotationsDid model ( quotations, cmd, out ) =
    listDid { model | quotations = quotations } (Cmd.map QuotationsMsg cmd) out


listDid : Model -> Cmd Msg -> Result () (Maybe String) -> ( Model, Cmd Msg )
listDid next cmd out =
    case out of
        Err () ->
            ( authenticationFailure (Api.problem Remote.unauthorized { code = "unauthenticated", message = "", fields = Dict.empty }) next, cmd )

        Ok (Just query) ->
            ( { next | query = query }
            , Cmd.batch
                [ cmd
                , if query == next.query then
                    Cmd.none

                  else
                    Nav.replaceUrl next.key (Route.href next.route ++ Route.withQuery query)
                ]
            )

        Ok Nothing ->
            ( next, cmd )


{-| A step of the order workspace: a 401 ends the session.
-}
orderDid : Model -> ( Page.Order.Model, Cmd Page.Order.Msg, Page.Order.Out ) -> ( Model, Cmd Msg )
orderDid model ( order, cmd, out ) =
    let
        next =
            marked (\ctx -> .order >> Page.Order.isDirty ctx) { model | order = order }
    in
    case out of
        Page.Order.SignedOut failure ->
            ( authenticationFailure failure next, Cmd.map OrderMsg cmd )

        Page.Order.Stay ->
            ( next, Cmd.map OrderMsg cmd )


{-| A step of the quotation workspace: a 401 ends the session.
-}
quotationDid : Model -> ( Page.Quotation.Model, Cmd Page.Quotation.Msg, Page.Quotation.Out ) -> ( Model, Cmd Msg )
quotationDid model ( quotation, cmd, out ) =
    let
        next =
            marked (\ctx -> .quotation >> Page.Quotation.isDirty ctx) { model | quotation = quotation }
    in
    case out of
        Page.Quotation.SignedOut failure ->
            ( authenticationFailure failure next, Cmd.map QuotationMsg cmd )

        Page.Quotation.Stay ->
            ( next, Cmd.map QuotationMsg cmd )

        Page.Quotation.Review submit ->
            -- "Save and request review": the saved revision's own `submit` form opens.
            ( next, Cmd.batch [ Cmd.map QuotationMsg cmd, Task.perform (\_ -> CommandMsg (Command.OpenAction submit)) (Task.succeed ()) ] )


{-| The root list of keyboard shortcuts (Klar.Shortcut: one list at the root, built from the
route): the palette's own, and `Mod+S` for the lines of the quotation workspace, also from inside a
grid cell.
-}
shortcuts : Model -> List (Shortcut.Shortcut Msg)
shortcuts model =
    case currentUser model of
        Just user ->
            List.map (Shortcut.map PaletteMsg)
                (Palette.shortcuts (context model user) { search = searchBox model /= Nothing, create = createAction model /= Nothing, edit = editHref model })
                ++ (if screen model == Just Screen.ShowQuotation then
                        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) (Copy.kind (Settings.locale model.settings) "quotations") (T.save (Settings.locale model.settings)) (QuotationMsg Page.Quotation.save) |> Shortcut.inInputs ]

                    else if screen model == Just Screen.ShowOrder then
                        [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 's')) (Copy.kind (Settings.locale model.settings) "orders") (T.save (Settings.locale model.settings)) (OrderMsg Page.Order.save) |> Shortcut.inInputs ]

                    else
                        []
                   )

        Nothing ->
            []


screen : Model -> Maybe Screen.Screen
screen model =
    currentUser model |> Maybe.map (\user -> Screen.screenOf user model.route)


{-| The DOM id of the search box of the list on this page.
-}
searchBox : Model -> Maybe String
searchBox model =
    case screen model of
        Just Screen.ShowRecords ->
            if Route.record model.route == "" then
                Just "records-search"

            else
                Nothing

        Just Screen.ShowCustomers ->
            Just "customers-search"

        Just Screen.ShowOrders ->
            Just "orders-search"

        Just Screen.ShowQuotations ->
            Just "quotations-search"

        Just Screen.ShowRequests ->
            Just "requests-search"

        Just Screen.ShowStockLevels ->
            Just "stock-levels-search"

        Just Screen.ShowPurchases ->
            Just "purchases-search"

        Just Screen.ShowShipments ->
            Just "shipments-search"

        Just Screen.ShowInvoices ->
            Just "invoices-search"

        Just Screen.ShowSuppliers ->
            Just "suppliers-search"

        Just Screen.ShowRfqs ->
            Just "rfqs-search"

        Just Screen.ShowReturns ->
            Just "returns-search"

        Just Screen.ShowCounts ->
            Just "counts-search"

        Just Screen.ShowIncidents ->
            Just "incidents-search"

        Just Screen.ShowProducts ->
            Just "products-search"

        Just Screen.ShowIntegrations ->
            Just "outbox-search"

        Just Screen.ShowSearch ->
            Just "search-all"

        Just Screen.ShowAudit ->
            Just "audit-search"

        Just Screen.ShowPeople ->
            Just "people-search"

        _ ->
            Nothing


{-| The server's own form for a new record in the list on this page.
-}
createAction : Model -> Maybe Api.Records.Action
createAction model =
    case screen model of
        Just Screen.ShowRecords ->
            if Route.record model.route == "" then
                Remote.toMaybe model.page |> Maybe.andThen .create

            else
                Nothing

        Just Screen.ShowCustomers ->
            model.customers.create

        Just Screen.ShowQuotations ->
            model.quotations.create

        Just Screen.ShowOrders ->
            model.orders.create

        Just Screen.ShowRequests ->
            model.pages.requests.create

        Just Screen.ShowInvoices ->
            model.pages.invoices.create

        Just other ->
            Desk.created other model.pages.desk

        Nothing ->
            Nothing


{-| The edit form of the record on this page, when the server offers the change.
-}
editHref : Model -> Maybe String
editHref model =
    let
        edit actions =
            if List.any (\action -> action.id == "edit") actions then
                Just (Route.href { org = model.route.org, page = Route.Edit (Route.kind model.route) (Route.record model.route) })

            else
                Nothing
    in
    case screen model of
        Just Screen.ShowCustomer ->
            Remote.toMaybe model.detail |> Maybe.andThen (.actions >> edit)

        Just Screen.ShowProduct ->
            Remote.toMaybe model.pages.desk.catalogue.product |> Maybe.andThen (.actions >> edit)

        Just Screen.ShowSupplier ->
            Remote.toMaybe model.pages.desk.sourcing.supplier |> Maybe.andThen (.actions >> edit)

        _ ->
            Nothing


{-| Another page is entered: the messages of the last one go, and the record of this address goes on
top of the palette's recent ones.
-}
visit : Model -> ( Model, Cmd Msg )
visit before =
    let
        model =
            { before | pages = Pages.withoutToasts before.pages }
    in
    if List.member (Route.record model.route) [ "", "new", "prices" ] || currentUser model == Nothing then
        ( model, Cmd.none )

    else
        Palette.visited (scoped model) (Route.kind model.route) (Route.record model.route) model.palette
            |> Tuple.mapBoth (\palette -> { model | palette = palette }) (Cmd.map PaletteMsg)


commandEnv : Model -> Command.Env
commandEnv model =
    let
        desk =
            currentUser model |> Maybe.andThen (\user -> Desk.target (Screen.screenOf user model.route) model.pages.desk)
    in
    { nonce = model.nonce
    , scope = scoped model
    , locale = Settings.locale model.settings
    , kind = desk |> Maybe.map .kind |> Maybe.withDefault (Route.kind model.route)
    , record = desk |> Maybe.map .record |> Maybe.withDefault (Route.record model.route)
    , revision =
        -- The record page, the order or the quotation workspace, the delivery, the portal offer or the request page: whichever holds the record of the address.
        [ Remote.toMaybe model.detail, Remote.toMaybe model.quotation.quote |> Maybe.map Tuple.first, Remote.toMaybe model.order.order |> Maybe.map Tuple.first, Remote.toMaybe model.pages.shipment.detail ]
            |> List.filterMap identity
            |> List.filter (\d -> d.record.id == Route.record model.route)
            |> List.head
            |> Maybe.map (.record >> .revision)
            |> orElse (Maybe.map .revision desk)
            |> orElse (Remote.toMaybe model.pages.offer |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.request |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.batch |> Maybe.andThen (onRecord model .id .revision))
            |> orElse (Remote.toMaybe model.pages.purchase |> Maybe.andThen (onRecord model .id .revision))
            |> Maybe.withDefault 0
    , zone = Settings.zone model.settings
    }


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback first =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


onRecord : Model -> (a -> String) -> (a -> Int) -> a -> Maybe Int
onRecord model id revision page =
    if id page == Route.record model.route then
        Just (revision page)

    else
        Nothing


{-| A message of the quotation workspace, which needs the context (its grid reads the locale).
-}
orderMsg : Page.Order.Msg -> Model -> ( Model, Cmd Msg )
orderMsg inner model =
    case currentUser model of
        Just user ->
            Page.Order.update (context model user) (scoped model) inner model.order |> orderDid model

        Nothing ->
            ( model, Cmd.none )


quotationMsg : Page.Quotation.Msg -> Model -> ( Model, Cmd Msg )
quotationMsg inner model =
    case currentUser model of
        Just user ->
            Page.Quotation.update (context model user) (scoped model) inner model.quotation |> quotationDid model

        Nothing ->
            ( model, Cmd.none )


{-| Only the first failure of a session ends it. A page that asked for several things hears it several times, and
then the person may already be signing in. While a sign-out is on its way it says that the sign-out is done.
-}
authenticationFailure : Remote.Problem -> Model -> Model
authenticationFailure failure model =
    if not (Api.endsSession failure) || currentUser model == Nothing then
        model

    else if model.leaving then
        signedOut model

    else
        ended (Remote.Failed failure) model


{-| The person has signed out: the command they were writing goes too.
-}
signedOut : Model -> Model
signedOut model =
    let
        next =
            ended Remote.NotAsked model
    in
    { next | command = Command.discard model.command, notice = Nothing }


ended : Remote User -> Model -> Model
ended session model =
    { model
        | session = session
        , previousActor = currentActor model |> Maybe.map Just |> Maybe.withDefault model.previousActor
        , workspace = Remote.NotAsked
        , page = Remote.NotAsked
        , detail = Remote.NotAsked
        , generation = model.generation + 1
        , leaving = False
    }


{-| Whether a message is about what the person who is signed in sees. After somebody else has signed in it is dropped.
-}
isOfSession : Msg -> Bool
isOfSession msg =
    case msg of
        WorkspaceReply _ _ ->
            True

        PageReply _ _ ->
            True

        DetailReply _ _ ->
            True

        CommandMsg _ ->
            True

        FileUploaded _ _ ->
            True

        LanguageSaved ->
            True

        LiveMsg _ ->
            True

        PaletteMsg _ ->
            True

        CustomersMsg _ ->
            True

        CustomerMsg _ ->
            True

        CustomerFormMsg _ ->
            True

        OrdersMsg _ ->
            True

        OrderMsg _ ->
            True

        QuotationsMsg _ ->
            True

        QuotationMsg _ ->
            True

        PagesMsg _ ->
            True

        _ ->
            False


{-| Whether a message belongs to the record or the form of one page, which starts anew when the page is left. An answer
that comes after that is about another record than the one on screen, and is dropped.
-}
isOfPage : Msg -> Bool
isOfPage msg =
    case msg of
        CustomerFormMsg _ ->
            True

        OrderMsg _ ->
            True

        QuotationMsg _ ->
            True

        PagesMsg (PurchaseLinesMsg _) ->
            True

        PagesMsg (ShipmentMsg _) ->
            True

        PagesMsg (DeskMsg inner) ->
            Desk.isOfPage inner

        _ ->
            False


{-| A reply for the current generation: `Api.endsSession` decides whether the person is signed out, and
the data is settled unless the session ended.
-}
settleReply : Int -> Result Remote.Problem a -> Model -> (Remote a -> Model -> Model) -> (Result Remote.Problem a -> Remote a) -> ( Model, Cmd Msg )
settleReply generation result model set settled =
    if generation /= model.generation then
        ( model, Cmd.none )

    else
        let
            next =
                case result of
                    Err failure ->
                        authenticationFailure failure model

                    Ok _ ->
                        model
        in
        if currentActor next == Nothing then
            ( set Remote.NotAsked next, Cmd.none )

        else
            ( set (settled result) next, Cmd.none )


{-| The person's choices go to the browser (the port Main gives) and, signed in, to the server.
-}
persistPreferences : (String -> Cmd Msg) -> Model -> ( Model, Cmd Msg )
persistPreferences savePreferences model =
    let
        encoded =
            Settings.encodePreferences model.settings

        ( sequence, command ) =
            Command.takeSequence model.command
    in
    ( { model | command = command }
    , Cmd.batch
        [ savePreferences (E.encode 0 encoded)
        , case currentActor model of
            Just _ ->
                Api.change (model.nonce ++ "-preferences-" ++ String.fromInt sequence) "PUT" (scoped model "preferences") (Just encoded) (D.field "locale" D.string) (\_ -> LanguageSaved)

            Nothing ->
                Cmd.none
        ]
    )


{-| Where a command's outcome goes: a customer's accepted offer is an order in the portal, and an
offer sent back for a change leaves the portal home; staff open the record's own page.
-}
recordRoute : Model -> String -> String -> Route
recordRoute model kind record =
    case ( Maybe.map .role (currentActor model), kind ) of
        ( Just "customer", "orders" ) ->
            Route model.route.org (Route.PortalOrder record)

        ( Just "customer", "quotations" ) ->
            Route model.route.org Route.Portal

        _ ->
            Route.forRecord model.route.org kind record
