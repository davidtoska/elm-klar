module Page.Customer exposing (Config, Model, Msg, creditCard, historyPanel, init, update, view)

{-| Screen 4, Customer (H10): the pattern later detail pages copy. The header names the
customer and carries Edit (the customer form) and the actions the role may take now (hold,
release, the site contact); three tabs: the account with its credit, the delivery sites, and
the history as an `AuditLog` whose entries open a field `Diff`.

The detail comes from Main's `detail` (the same `GET P/customers/{id}` the generic page used);
this module keeps only the tab that is open.

-}

import Api.Records exposing (Action, Credit, Detail, Event)
import Api.Sales as Sales
import Command
import Context exposing (Context)
import Copy
import Copy.Record
import Copy.Sales as T
import Copy.Status as Status
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time
import Ui


type alias Model =
    { tabs : Tabs.State String }


type Msg
    = TabsMsg (Tabs.Msg String)
    | SitesMsg Table.Msg


init : Model
init =
    { tabs = Tabs.init "customer-tabs" "account" }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TabsMsg inner ->
            Tabs.update inner model.tabs |> Tuple.mapBoth (\tabs -> { model | tabs = tabs }) (Cmd.map TabsMsg)

        SitesMsg _ ->
            ( model, Cmd.none )


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Model -> Remote Detail -> Html msg
view ctx config model detail =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        title =
            Remote.toMaybe detail |> Maybe.map (.record >> .title) |> Maybe.withDefault (Copy.kind locale "customers")
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href (Route.forKind org "customers"), label = T.customers locale }
            , PageHeader.actions (Remote.toMaybe detail |> Maybe.map (headerActions ctx config) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "record-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] detail (body ctx config model))
        ]


{-| Edit opens the form; the other actions of the role open the action editor above the tabs.
`edit` and `set-sites` are the form's, so they are not repeated here.
-}
headerActions : Context -> Config msg -> Detail -> List (Html msg)
headerActions ctx config detail =
    let
        own =
            List.filter (\action -> not (List.member action.id [ "edit", "set-sites" ])) detail.actions

        editable =
            List.any (\action -> action.id == "edit") detail.actions
    in
    (if editable then
        [ Button.view [ Button.primary, Button.icon Icon.edit, Button.id "customer-edit", Button.href (Link.internal (Route.href (Route.Route ctx.user.actor.org (Route.Edit "customers" detail.record.id)))), Button.settings ctx.settings ] (T.editCustomer ctx.locale) ]

     else
        []
    )
        ++ List.map (actionButton ctx config) own


actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view [ Button.secondary, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label


body : Context -> Config msg -> Model -> Detail -> List (Html msg)
body ctx config model detail =
    let
        locale =
            ctx.locale

        customer =
            Sales.customerOf detail
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone detail.record.status) (Status.name locale detail.record.status)
        , Text.mono customer.orgNumber
        , Text.caption (Copy.Record.revisionOf locale detail.record.revision)
        ]
    , Tabs.view (TabsMsg >> config.toMsg)
        [ Tabs.ariaLabel (T.customerTabs locale)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab "account" (T.account locale) |> Tabs.withPanel (\_ -> accountPanel ctx detail customer)
            , Tabs.tab "sites" (T.sites locale) |> Tabs.withCount (List.length customer.sites) |> Tabs.withPanel (\_ -> sitesPanel ctx config customer)
            , Tabs.tab "history" (T.history locale) |> Tabs.withCount (List.length detail.history) |> Tabs.withPanel (\_ -> historyPanel ctx (T.customerHistory locale) detail.history)
            ]
        ]
        model.tabs
    ]


accountPanel : Context -> Detail -> Sales.Customer -> Html msg
accountPanel ctx detail customer =
    let
        locale =
            ctx.locale
    in
    Layout.grid [ Layout.minColumn 300, Layout.gap 6 ]
        [ Card.view [ Card.title (T.account locale) ]
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                [ DescriptionList.text (T.orgNumber locale) customer.orgNumber
                , DescriptionList.text (T.segment locale) (T.segmentName locale customer.segment)
                , DescriptionList.text (T.email locale) customer.email
                , DescriptionList.text (T.paymentTerms locale) (String.fromInt customer.paymentTerms)
                , DescriptionList.text (T.manager locale) (detail.credit |> Maybe.map .accountManager |> Maybe.withDefault customer.accountManager)
                ]
            ]
        , detail.credit |> Maybe.map (creditCard ctx.settings locale) |> Maybe.withDefault (Html.text "")
        ]


sitesPanel : Context -> Config msg -> Sales.Customer -> Html msg
sitesPanel ctx config customer =
    let
        locale =
            ctx.locale

        column key label read =
            Table.text (Table.columnId key) label read [ Table.unsortable, Table.wrap ]
    in
    Table.view (SitesMsg >> config.toMsg)
        [ Table.ariaLabel (T.sites locale)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded customer.sites)
        , Table.columns
            [ column "name" (T.siteName locale) .name
            , column "address" (T.address locale) .address
            , column "postcode" (T.postcode locale) .postcode
            , column "contact" (T.contact locale) .contact
            , column "access" (T.access locale) .access
            ]
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (T.noSites locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "customer-sites")


historyPanel : Context -> String -> List Event -> Html msg
historyPanel ctx label events =
    AuditLog.view [ AuditLog.id "customer-history", AuditLog.settings ctx.settings ]
        { label = label
        , ids = Ids.int
        , entries = Remote.Loaded (List.indexedMap entry events)
        }


entry : Int -> Event -> AuditLog.Entry Int
entry index event =
    AuditLog.entry
        { id = index
        , actor =
            if event.actorName == "" then
                event.actor

            else
                event.actorName
        , action = event.action
        , at = Date.posixFromIso event.at |> Maybe.withDefault (Time.millisToPosix 0)
        }
        |> (if event.summary == "" then
                identity

            else
                AuditLog.withDetail event.summary
           )
        |> (if List.isEmpty event.changes then
                identity

            else
                AuditLog.withDiff (Diff.fields (List.map (\c -> { label = c.field, before = c.from, after = c.to }) event.changes))
           )


{-| A customer's credit (H10): exposure against the limit; a limit of 0 means none.
-}
creditCard : Settings -> Locale -> Credit -> Html msg
creditCard settings locale credit =
    let
        nok minor =
            Money.fromMinor Money.nok minor |> Maybe.map (Money.toString locale) |> Maybe.withDefault (String.fromInt minor)
    in
    Card.view [ Card.title (T.credit locale), Card.id "customer-credit" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (T.exposure locale) (nok credit.exposure)
            , DescriptionList.text (T.creditLimit locale)
                (if credit.creditLimit == 0 then
                    T.noLimit locale

                 else
                    nok credit.creditLimit
                )
            , DescriptionList.text (T.openOrders locale) (String.fromInt credit.openOrders)
            , DescriptionList.text (T.overdueInvoices locale) (String.fromInt credit.overdueInvoices)
            ]
        , if credit.creditLimit > 0 then
            Progress.view
                [ Progress.value (min 100 (toFloat credit.exposure * 100 / toFloat credit.creditLimit))
                , Progress.label (T.exposure locale)
                , Progress.showValue
                , Progress.tone
                    (if credit.overLimit then
                        Theme.Danger

                     else
                        Theme.Info
                    )
                , Progress.settings settings
                ]

          else
            Html.text ""
        ]
