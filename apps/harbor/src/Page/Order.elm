module Page.Order exposing (Config, Model, Msg, OrderView, Out(..), init, load, overlays, save, update, view)

{-| Screen 9, Order workspace (H12), copied from `Page.Customer`. The header carries three
state badges (fulfilment, financial, exception; never one merged state) and the actions of
the role; the document chain is a `Stepper` whose steps select the tab that lists those
documents; the lines are a client-mode `Table` grouped by site with sums and the availability
of each line (signature A, `Availability`); the Money tab compares the quoted margin with the
margin at today's cost.

Unlike the customer page this page asks for its own detail, because it reads the typed `view`
block of the answer next to the generic record.

-}

import Api exposing (Failure)
import Api.Records exposing (Action, Detail)
import Availability
import Command
import Context exposing (Context)
import Copy
import Copy.Order as O
import Copy.Portal
import Copy.Quotation as Q
import Copy.Recovery
import Copy.Sales as T
import Copy.Sourcing as S
import Copy.Status as Status
import Copy.Work as W
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.StateMachine as Machine
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customer
import Page.Lines as Lines
import Route
import Ui


type alias Line =
    { id : String
    , position : Int
    , product : String
    , productTitle : String
    , site : String
    , quantity : Int
    , reserved : Int
    , delivered : Int
    , net : Int
    , cost : Int
    , currentCost : Int
    , due : String
    , availability : Availability.Line
    , siteName : String
    , lateQuantity : Int
    , revisedDue : String
    }


type alias Document =
    { id : String, kind : String, title : String, status : String }


type alias OrderView =
    { lines : List Line
    , chain : { quotation : Int, purchases : Int, shipments : Int, invoices : Int }
    , documents : List Document
    , reserved : Int
    , short : Int
    , fulfilment : String
    , financial : String
    , exception : String
    , net : Int
    , vat : Int
    , gross : Int
    , quotedCost : Int
    , currentCost : Int
    , edit : Maybe Edit
    }


{-| What the line editor needs, while the state of the order allows a change.
-}
type alias Edit =
    { lines : List Lines.Row, sites : List { id : String, name : String }, currency : String }


type alias Model =
    { tabs : Tabs.State String
    , lines : Table.State String
    , order : Remote ( Detail, OrderView )
    , drawer : Drawer.State
    , why : Maybe String
    , editor : Lines.Model
    , amending : Bool
    }


type Msg
    = TabsMsg (Tabs.Msg String)
    | LinesMsg Table.Msg
    | DocumentsMsg Table.Msg
    | Loaded (Result Failure ( Detail, OrderView ))
    | SelectStep Int
    | WhyLate Line
    | DrawerMsg Drawer.Msg
    | EditorMsg Lines.Msg
    | Amend Bool
    | NoOp


{-| What the page tells Main: nothing, or that the session ended.
-}
type Out
    = Stay
    | SignedOut Failure


init : Model
init =
    { tabs = Tabs.init "order-tabs" "lines", lines = Table.init "order-lines", order = Remote.NotAsked, drawer = Drawer.init "order-why", why = Nothing, editor = Lines.init "order-line-editor", amending = False }


{-| Ask for the order (on entering the address and after every command).
-}
load : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
load scope id model =
    ( { model | order = Remote.refresh model.order }
    , Api.get (scope ("orders/" ++ id)) (D.map2 Tuple.pair Api.Records.detailDecoder (D.field "view" viewDecoder)) Loaded
    )


steps : List String
steps =
    [ "quotation", "lines", "purchases", "shipments", "invoices" ]


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        TabsMsg inner ->
            Tabs.update inner model.tabs |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, Stay ))

        LinesMsg inner ->
            Table.update inner model.lines |> (\( lines, cmd ) -> ( { model | lines = lines }, Cmd.map LinesMsg cmd, Stay ))

        DocumentsMsg _ ->
            ( model, Cmd.none, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )

        Loaded (Ok (( detail, order ) as answer)) ->
            let
                same =
                    Remote.toMaybe model.order |> Maybe.map (\( d, _ ) -> d.record.id == detail.record.id && d.record.revision == detail.record.revision) |> Maybe.withDefault False
            in
            ( { model
                | order = Remote.settle model.order (Ok answer)
                , editor =
                    order.edit
                        |> Maybe.map (\edit -> Lines.received ctx edit.sites (currencyOf edit) same edit.lines model.editor)
                        |> Maybe.withDefault model.editor
              }
            , Cmd.none
            , Stay
            )

        Amend on ->
            -- "Cancel" forgets what was typed: the editor starts from the saved lines again.
            case Remote.toMaybe model.order |> Maybe.andThen (Tuple.second >> .edit) of
                Just edit ->
                    ( { model | amending = on, editor = Lines.received ctx edit.sites (currencyOf edit) False edit.lines (Lines.init "order-line-editor") }
                    , Klar.focus
                        (if on then
                            "order-amend-cancel"

                         else
                            "order-amend"
                        )
                        NoOp
                    , Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        EditorMsg inner ->
            case Remote.toMaybe model.order |> Maybe.andThen (\( detail, order ) -> Maybe.map (Tuple.pair detail) order.edit) of
                Just ( detail, edit ) ->
                    let
                        ( editor, cmd, out ) =
                            Lines.update ctx edit.sites (currencyOf edit) { scope = scope, keySeed = ctx.keySeed, path = "orders/" ++ detail.record.id ++ "/commands", action = "amend-lines", revision = detail.record.revision } inner model.editor

                        reload next =
                            load scope detail.record.id next |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map EditorMsg cmd, c ], Stay ))
                    in
                    case out of
                        Lines.Saved ->
                            reload { model | editor = editor, amending = False } |> onAmend model

                        Lines.SavedForReview ->
                            reload { model | editor = editor, amending = False } |> onAmend model

                        Lines.Stale ->
                            reload { model | editor = editor }

                        Lines.Unauthorized failure ->
                            ( { model | editor = editor }, Cmd.map EditorMsg cmd, SignedOut failure )

                        Lines.Idle ->
                            ( { model | editor = editor }, Cmd.map EditorMsg cmd, Stay )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Loaded (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | order = Remote.settle model.order (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        WhyLate line ->
            Drawer.open "" model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer, why = Just line.id }, Cmd.map DrawerMsg cmd, Stay ))

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay ))

        SelectStep index ->
            case List.drop index steps |> List.head of
                Just "quotation" ->
                    ( model, Cmd.none, Stay )

                Just tab ->
                    ( { model | tabs = Tabs.setActive tab model.tabs }, Cmd.none, Stay )

                Nothing ->
                    ( model, Cmd.none, Stay )


{-| The editor of a confirmed order closes when it is saved; the focus goes to the button that opened it.
-}
onAmend : Model -> ( Model, Cmd Msg, Out ) -> ( Model, Cmd Msg, Out )
onAmend before ( model, cmd, out ) =
    if before.amending then
        ( model, Cmd.batch [ cmd, Klar.focus "order-amend" NoOp ], out )

    else
        ( model, cmd, out )


{-| The `Mod+S` of the workspace: Save of the line editor.
-}
save : Msg
save =
    EditorMsg Lines.save


currencyOf : Edit -> Money.Currency
currencyOf edit =
    Money.currency edit.currency |> Maybe.withDefault Money.nok


viewDecoder : Decoder OrderView
viewDecoder =
    D.succeed OrderView
        |> field "lines" (D.list lineDecoder)
        |> field "chain" (D.map4 (\q p s i -> { quotation = q, purchases = p, shipments = s, invoices = i }) (D.field "quotation" D.int) (D.field "purchases" D.int) (D.field "shipments" D.int) (D.field "invoices" D.int))
        |> field "documents" (D.list (D.map4 Document (D.field "id" D.string) (D.field "kind" D.string) (D.field "title" D.string) (D.field "status" D.string)))
        |> field "reserved" D.int
        |> field "short" D.int
        |> field "fulfilment" D.string
        |> field "financial" D.string
        |> field "exception" D.string
        |> field "net" D.int
        |> field "vat" D.int
        |> field "gross" D.int
        |> orZero "quotedCost"
        |> orZero "currentCost"
        |> field "edit" (D.nullable (D.map3 Edit (D.field "lines" (D.list Lines.rowDecoder)) (D.field "sites" (D.list (D.map2 (\i n -> { id = i, name = n }) (D.field "id" D.string) (D.field "name" D.string)))) (D.field "currency" D.string)))


lineDecoder : Decoder Line
lineDecoder =
    D.succeed Line
        |> field "id" D.string
        |> field "position" D.int
        |> field "product" D.string
        |> field "productTitle" D.string
        |> field "site" D.string
        |> field "quantity" D.int
        |> field "reserved" D.int
        |> field "delivered" D.int
        |> field "net" D.int
        |> orZero "cost"
        |> orZero "currentCost"
        |> field "due" D.string
        |> field "availability" Availability.decoder
        |> field "siteName" D.string
        |> field "lateQuantity" D.int
        |> field "revisedDue" D.string


{-| A cost: absent for a role that may not see it.
-}
orZero : String -> Decoder (Int -> b) -> Decoder b
orZero name =
    D.map2 (|>) (D.oneOf [ D.field name D.int, D.succeed 0 ])


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , discussion : { view : Html msg, count : Int }
    }


view : Context -> Config msg -> Model -> Html msg
view ctx config model =
    let
        org =
            ctx.user.actor.org

        title =
            Remote.toMaybe model.order |> Maybe.map (Tuple.first >> .record >> .title) |> Maybe.withDefault (Copy.kind ctx.locale "orders")
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href (Route.forKind org "orders"), label = Copy.kind ctx.locale "orders" }
            , PageHeader.actions (Remote.toMaybe model.order |> Maybe.map (\( detail, order ) -> recoveryLink ctx detail order ++ requestOffers ctx detail order ++ List.map (actionButton ctx config) (List.filter (\a -> not (List.member a.id [ "amend-lines", "rfq", "release-reservation", "move-reservation", "review-recovery" ])) detail.actions)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "order-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] model.order (body ctx config model))
        ]


{-| An open order with something missing has a recovery plan (H41).
-}
recoveryLink : Context -> Detail -> OrderView -> List (Html msg)
recoveryLink ctx detail order =
    if order.short > 0 && List.member detail.record.status [ "confirmed", "fulfilling", "on hold" ] then
        [ Button.view
            [ Button.secondary
            , Button.id "order-recovery"
            , Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Recovery detail.record.id))))
            , Button.settings ctx.settings
            ]
            (Copy.Recovery.title ctx.locale)
        ]

    else
        []


{-| The first line that is short leads to a request for offers with what is missing.
-}
requestOffers : Context -> Detail -> OrderView -> List (Html msg)
requestOffers ctx detail order =
    case ( List.any (\a -> a.id == "rfq") detail.actions, List.filter (\l -> l.availability.short > 0) order.lines ) of
        ( True, line :: _ ) ->
            [ Button.view
                [ Button.secondary
                , Button.id "order-request-offers"
                , Button.href (Link.internal (Route.newRfq ctx.user.actor.org { product = line.product, quantity = line.availability.short, warehouse = "", needBy = line.due, order = detail.record.id }))
                , Button.settings ctx.settings
                ]
                (S.requestOffers ctx.locale)
            ]

        _ ->
            []


actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view [ Button.secondary, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label


body : Context -> Config msg -> Model -> ( Detail, OrderView ) -> List (Html msg)
body ctx config model ( detail, order ) =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        quotationStep =
            case List.filter (\d -> d.kind == "quotations") order.documents of
                quotation :: _ ->
                    Stepper.step (Copy.kind locale "quotations") |> Stepper.withHref (Link.internal (Route.href (Route.forRecord org "quotations" quotation.id))) |> Stepper.withCount order.chain.quotation

                [] ->
                    Stepper.step (Copy.kind locale "quotations") |> Stepper.withCount 0 |> Stepper.disabledStep

        availability =
            List.map .availability order.lines
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone order.fulfilment) (T.fulfilment locale ++ ": " ++ Status.name locale order.fulfilment)
        , Badge.status Theme.Neutral (T.financial locale ++ ": " ++ Status.name locale order.financial)
        , Badge.status
            (if order.exception == "none" then
                Theme.Neutral

             else
                Theme.Warning
            )
            (T.exception locale ++ ": " ++ Status.name locale order.exception)
        ]
    , creditHold ctx detail order
    , if List.member order.fulfilment [ "cancelled", "closed" ] then
        Html.text ""

      else
        Alert.view
            [ Alert.tone
                (if order.short > 0 then
                    Theme.Warning

                 else
                    Theme.Success
                )
            , Alert.id "order-availability"
            , Alert.title (T.reservedShort locale order.reserved order.short)
            , Alert.settings ctx.settings
            ]
            (Availability.summary locale availability)
    , Stepper.view [ Stepper.current 1, Stepper.nonLinear, Stepper.onSelect (SelectStep >> config.toMsg), Stepper.ariaLabel (T.documentChain locale), Stepper.settings ctx.settings ]
        [ quotationStep
        , Stepper.step (Copy.kind locale "orders") |> Stepper.withCount 1
        , Stepper.step (Copy.kind locale "purchases") |> Stepper.withCount order.chain.purchases
        , Stepper.step (Copy.kind locale "shipments") |> Stepper.withCount order.chain.shipments
        , Stepper.step (Copy.kind locale "invoices") |> Stepper.withCount order.chain.invoices
        ]
    , tabsView ctx config model detail order
    , lifecyclePanel ctx config detail order
    , Html.text (T.revision locale detail.record.revision)
    ]


{-| The order waits for finance: the person who can release it is told where, the others who does.
-}
creditHold : Context -> Detail -> OrderView -> Html msg
creditHold ctx detail order =
    if detail.record.status == "on hold" && order.exception == "credit" then
        Alert.view [ Alert.tone Theme.Danger, Alert.id "order-credit-hold", Alert.title (O.creditHold ctx.locale), Alert.settings ctx.settings ]
            (if List.any (\a -> a.id == "release-credit") detail.actions then
                O.creditYouRelease ctx.locale

             else
                O.creditFinanceReleases ctx.locale
            )

    else
        Html.text ""


{-| The lines of the order: the table, or the editor for a draft and while a confirmed order is amended.
-}
linesPart : Context -> Config msg -> Model -> Detail -> OrderView -> Html msg
linesPart ctx config model detail order =
    let
        locale =
            ctx.locale

        toggle on id label =
            Button.view [ Button.secondary, Button.small, Button.id id, Button.disabled config.blocked, Button.onClick (config.toMsg (Amend on)), Button.settings ctx.settings ] label
    in
    case ( order.edit, List.any (\a -> a.id == "amend-lines") detail.actions ) of
        ( Just edit, True ) ->
            if detail.record.status == "draft" || model.amending then
                Layout.stack [ Layout.gap 3 ]
                    [ if model.amending then
                        Layout.row [ Layout.gap 3, Layout.wrap ] [ toggle False "order-amend-cancel" (O.stopAmending locale), Text.caption (O.amendHint locale) ]

                      else
                        Text.caption (O.draftHint locale)
                    , Lines.view ctx
                        { toMsg = EditorMsg >> config.toMsg
                        , sites = edit.sites
                        , currency = currencyOf edit
                        , editable = not config.blocked
                        , canReview = False
                        , saveLabel = Q.save locale
                        }
                        model.editor
                    ]

            else
                Layout.stack [ Layout.gap 3 ]
                    [ Layout.row [] [ toggle True "order-amend" (O.amend locale) ]
                    , linesPanel ctx config model order
                    ]

        _ ->
            linesPanel ctx config model order


tabsView : Context -> Config msg -> Model -> Detail -> OrderView -> Html msg
tabsView ctx config model detail order =
    let
        locale =
            ctx.locale
    in
    Tabs.view (TabsMsg >> config.toMsg)
        [ Tabs.ariaLabel (T.orderTabs locale)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab "lines" (T.lines locale) |> Tabs.withCount (List.length order.lines) |> Tabs.withPanel (\_ -> linesPart ctx config model detail order)
            , Tabs.tab "purchases" (Copy.kind locale "purchases") |> Tabs.withCount order.chain.purchases |> Tabs.withPanel (\_ -> documentsPanel ctx config "purchases" order)
            , Tabs.tab "shipments" (Copy.kind locale "shipments") |> Tabs.withCount order.chain.shipments |> Tabs.withPanel (\_ -> documentsPanel ctx config "shipments" order)
            , Tabs.tab "invoices" (Copy.kind locale "invoices") |> Tabs.withCount order.chain.invoices |> Tabs.withPanel (\_ -> documentsPanel ctx config "invoices" order)
            , Tabs.tab "money" (T.money locale) |> Tabs.withPanel (\_ -> moneyPanel ctx order)
            , Tabs.tab "discussion" (W.discussion locale) |> Tabs.withCount config.discussion.count |> Tabs.withPanel (\_ -> config.discussion.view)
            , Tabs.tab "history" (T.history locale) |> Tabs.withCount (List.length detail.history) |> Tabs.withPanel (\_ -> Page.Customer.historyPanel ctx (O.historyLabel locale) detail.history)
            ]
        ]
        model.tabs


linesPanel : Context -> Config msg -> Model -> OrderView -> Html msg
linesPanel ctx config model order =
    let
        locale =
            ctx.locale

        money read =
            read >> nokOf
    in
    Table.view (LinesMsg >> config.toMsg)
        ([ Table.ariaLabel (T.lines locale)
         , Table.rowId Ids.string .id
         , Table.rowLabel .productTitle
         , Table.remote (Remote.Loaded order.lines)
         , Table.columns
            [ Table.int (Table.columnId "position") "#" .position [ Table.width 45 ]
            , Table.text (Table.columnId "product") (T.product locale) .productTitle [ Table.minWidth 150 ]
            , Table.text (Table.columnId "site") (T.site locale) (\l -> firstOf l.siteName l.site) [ Table.width 160 ]
            , Table.int (Table.columnId "quantity") (T.ordered locale) .quantity [ Table.footerSum, Table.width 90 ]
            , Table.int (Table.columnId "reserved") (T.reserved locale) .reserved [ Table.footerSum, Table.width 90 ]
            , Table.int (Table.columnId "delivered") (T.delivered locale) .delivered [ Table.footerSum, Table.width 90 ]
            , Table.text (Table.columnId "availability") (T.availability locale) (.availability >> Availability.label locale) [ Table.minWidth 150, Table.wrap ]
            , Table.text (Table.columnId "due") (Copy.Portal.due locale) (deliveryDay locale) [ Table.width 120, Table.wrap ]
            , Table.money (Table.columnId "net") (T.net locale) (money .net) [ Table.footerSum, Table.width 140 ]
            ]
         , Table.groupBy (Table.columnId "site")
         , Table.rowTone
            (\l ->
                if l.availability.short > 0 then
                    Just Theme.Warning

                else
                    Nothing
            )
         , Table.onRowClick (WhyLate >> config.toMsg)
         , Table.settings ctx.settings
         ]
            ++ (if List.length order.lines > 100 then
                    [ Table.virtual ]

                else
                    [ Table.unpaged ]
               )
        )
        model.lines


{-| The day the line is promised for, and the later day the customer accepted for a part of it.
-}
deliveryDay : Locale -> Line -> String
deliveryDay locale line =
    if line.lateQuantity == 0 || line.revisedDue == "" then
        Date.Text.short locale line.due

    else if line.lateQuantity >= line.quantity - line.delivered then
        Date.Text.short locale line.revisedDue

    else
        Date.Text.short locale line.due ++ ", " ++ T.unitsOn locale line.lateQuantity (Date.Text.short locale line.revisedDue)


firstOf : String -> String -> String
firstOf a b =
    if a == "" then
        b

    else
        a


documentsPanel : Context -> Config msg -> String -> OrderView -> Html msg
documentsPanel ctx config kind order =
    let
        org =
            ctx.user.actor.org
    in
    Table.view (DocumentsMsg >> config.toMsg)
        [ Table.ariaLabel (Copy.kind ctx.locale kind)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded (List.filter (\d -> d.kind == kind) order.documents))
        , Table.columns
            [ Table.link (Table.columnId "title") (T.name ctx.locale) { text = .title, target = \d -> Link.internal (Route.href (Route.forRecord org d.kind d.id)) } [ Table.unsortable, Table.minWidth 240 ]
            , Table.status (Table.columnId "status") (Copy.state ctx.locale) (\d -> ( Ui.statusTone d.status, Status.name ctx.locale d.status )) [ Table.unsortable ]
            ]
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (T.noDocuments ctx.locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init ("order-" ++ kind))


nokOf : Int -> Money.Money
nokOf minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


moneyPanel : Context -> OrderView -> Html msg
moneyPanel ctx order =
    let
        locale =
            ctx.locale

        nok =
            nokOf

        quoted =
            Availability.marginBasisPoints { net = order.net, cost = order.quotedCost }

        current =
            Availability.marginBasisPoints { net = order.net, cost = order.currentCost }

        percent bp =
            toFloat bp / 100

        changed =
            List.filter (\l -> l.cost /= l.currentCost) order.lines
    in
    Layout.stack [ Layout.gap 4 ]
        [ Stat.row
            [ Stat.view [ Stat.label (T.net locale), Stat.money (nok order.net), Stat.settings ctx.settings ]
            , Stat.view [ Stat.label (T.vat locale), Stat.money (nok order.vat), Stat.settings ctx.settings ]
            , Stat.view [ Stat.label (T.gross locale), Stat.money (nok order.gross), Stat.settings ctx.settings ]
            ]
        , if ctx.can "margin.read" then
            Layout.stack [ Layout.gap 4 ]
                [ Stat.row
                    [ Stat.view [ Stat.label (T.quotedMargin locale), Stat.decimal 1 (percent quoted), Stat.unit "%", Stat.settings ctx.settings ]
                    , Stat.view [ Stat.id "order-current-margin", Stat.label (T.currentMargin locale), Stat.decimal 1 (percent current), Stat.unit "%", Stat.deltaPoints (percent (current - quoted)), Stat.settings ctx.settings ]
                    ]
                , Html.text (T.costChanged locale (List.length changed))
                ]

          else
            Html.text ""
        ]


{-| The side panel: the fulfilment states of an order and the events that move it. An event is
the id of the order action that does it; pressing one opens that action, and an event the role
or the state does not offer is shown blocked with the reason.
-}
lifecyclePanel : Context -> Config msg -> Detail -> OrderView -> Html msg
lifecyclePanel ctx config detail order =
    let
        locale =
            ctx.locale

        state id =
            { id = id, label = Status.name locale id, terminal = List.member id [ "closed", "cancelled" ] }

        event from to id label =
            { from = from, to = to, event = id, label = label }

        offered id =
            List.any (\a -> a.id == id) detail.actions

        transitions =
            [ event "draft" "confirmed" "confirm" (O.event locale "confirm")
            , event "on hold" "confirmed" "release-credit" (O.event locale "release-credit")
            , event "confirmed" "fulfilling" "shipment" (O.event locale "shipment")
            , event "confirmed" "cancelled" "cancel-remainder" (O.event locale "cancel-remainder")
            , event "fulfilling" "cancelled" "cancel-remainder" (O.event locale "cancel-remainder")
            ]

        blocked =
            transitions |> List.map .event |> List.filter (offered >> not) |> List.map (\id -> Machine.notAllowed id (O.unavailable locale))

        press id =
            case List.filter (\a -> a.id == id) detail.actions of
                action :: _ ->
                    config.command (Command.OpenAction action)

                [] ->
                    config.refresh
    in
    Card.view [ Card.title (O.lifecycle locale), Card.id "order-lifecycle" ]
        [ Text.caption (O.lifecycleHint locale)
        , Machine.view (Machine.id "order-machine" :: Machine.settings ctx.settings :: Machine.onTransition press :: blocked)
            { states = List.map state [ "draft", "confirmed", "on hold", "fulfilling", "fulfilled", "closed", "cancelled" ]
            , transitions = transitions
            , current = order.fulfilment
            }
        ]


{-| The overlays of the page for `AppShell.overlays`: the drawer that says why a line is late.
-}
overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    let
        locale =
            ctx.locale

        line =
            model.why
                |> Maybe.andThen (\id -> Remote.toMaybe model.order |> Maybe.andThen (\( _, order ) -> List.filter (\l -> l.id == id) order.lines |> List.head))
    in
    [ Drawer.view DrawerMsg
        [ Drawer.settings ctx.settings, Drawer.subtitle (line |> Maybe.map .productTitle |> Maybe.withDefault "") ]
        model.drawer
        (O.whyLate locale)
        (line |> Maybe.map (whyBody ctx) |> Maybe.withDefault [])
        |> Overlay.map toMsg
    ]


whyBody : Context -> Line -> List (Html msg)
whyBody ctx line =
    let
        locale =
            ctx.locale

        a =
            line.availability

        incomingText =
            if List.isEmpty a.incoming then
                O.noIncoming locale

            else
                a.incoming |> List.map (\i -> String.fromInt i.quantity ++ " · " ++ Date.Text.short locale i.date) |> String.join "; "
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Text.paragraph
            (if a.short > 0 then
                O.shortBy locale a.short (Date.Text.short locale a.earliest) (Date.Text.short locale line.due)

             else
                O.covered locale
            )
        , DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (O.promisedFor locale) (Date.Text.short locale line.due)
            , DescriptionList.text (T.ordered locale) (String.fromInt line.quantity)
            , DescriptionList.text (T.reserved locale) (String.fromInt a.reserved)
            , DescriptionList.text (O.inStock locale) (String.fromInt a.inStock)
            , DescriptionList.text (O.incoming locale) incomingText
            , DescriptionList.text (O.transfer locale)
                (if a.transfer == "" then
                    "-"

                 else
                    a.transfer
                )
            , DescriptionList.text (T.availability locale) (Availability.label locale a)
            ]
        ]
    ]
