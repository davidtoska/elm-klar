module Page.Customer exposing (Model, Msg, dirty, failure, goTo, open, overlays, reload, update, view)

{-| One customer (plan screen 8): four tiles for the last 90 days, orders per week for 26 weeks,
the site addresses with how many orders use each, the recipient addresses, the customer's orders
a page at a time and the record's history. The header holds edit and deactivate by permission.

Each part asks the server on its own and fails alone, with its own retry.

-}

import Api exposing (Failure, Order, Paged)
import Api.Customers as Customers exposing (Detail, Site, Stats)
import Context exposing (Context)
import Copy
import Copy.Customers as Words
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Customer.History as History
import Page.Customer.Standing as Standing
import Ui
import Ui.Detail as Detail


type alias Model =
    { id : Int
    , detail : Remote Detail
    , stats : Remote Stats
    , orders : Remote (Paged Order)
    , ordersPage : Int
    , recipients : Remote (List Customers.AddressRow)
    , sites : Table.State Int
    , recipientTable : Table.State Int
    , orderTable : Table.State Int
    , dialog : ConfirmDialog.State
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    , flash : Maybe String
    , standing : Standing.Model
    }


type Msg
    = GotDetail (Result Failure Detail)
    | GotStats (Result Failure Stats)
    | GotOrders Int (Result Failure (Paged Order))
    | GotRecipients (Result Failure (List Customers.AddressRow))
    | RetryDetail
    | RetryStats
    | RetryOrders
    | RetryRecipients
    | ToPage Int
    | Ask
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Deactivated (Result Failure Detail)
    | TableMsg Which Table.Msg
    | WeekSelected Int
    | Reload
    | StandingMsg Standing.Msg


type Which
    = Sites
    | Recipients
    | OrdersTable


{-| A drawer or a dialog of the page holds unsaved changes.
-}
dirty : Model -> Bool
dirty model =
    Standing.dirty model.standing


open : String -> Maybe String -> Int -> ( Model, Cmd Msg )
open seed flash id =
    let
        ( standing, standingCmd ) =
            Standing.open (seed ++ "-standing") id
    in
    ( { id = id
      , detail = Remote.Loading
      , stats = Remote.Loading
      , orders = Remote.Loading
      , ordersPage = 1
      , recipients = Remote.Loading
      , sites = Table.init "customer-sites"
      , recipientTable = Table.init "customer-recipients"
      , orderTable = Table.init "customer-orders"
      , dialog = ConfirmDialog.init "customer-dialog"
      , attempt = Nothing
      , seed = seed
      , counter = 0
      , flash = flash
      , standing = standing
      }
    , Cmd.batch [ loadDetail id, loadStats id, loadOrders id 1, loadRecipients id, Cmd.map StandingMsg standingCmd ]
    )


loadDetail : Int -> Cmd Msg
loadDetail id =
    Api.get ("/api/customers/" ++ String.fromInt id) Customers.detailDecoder GotDetail


loadStats : Int -> Cmd Msg
loadStats id =
    Api.get ("/api/customers/" ++ String.fromInt id ++ "/stats") Customers.statsDecoder GotStats


ordersPageSize : Int
ordersPageSize =
    25


loadOrders : Int -> Int -> Cmd Msg
loadOrders id page =
    Api.get ("/api/orders?window=all&sort=dueOn&dir=desc&customer=" ++ String.fromInt id ++ "&pageSize=" ++ String.fromInt ordersPageSize ++ "&page=" ++ String.fromInt page)
        (Api.pagedDecoder Api.orderDecoder)
        (GotOrders page)


loadRecipients : Int -> Cmd Msg
loadRecipients id =
    Api.get ("/api/addresses?kind=recipient&customer=" ++ String.fromInt id) Customers.addressesDecoder GotRecipients


{-| What Main sends when the live feed names this customer or its orders: every part is asked again
and keeps its old rows on screen until the answer arrives.
-}
reload : Msg
reload =
    Reload


{-| A week of the bars was chosen: the address of that customer's orders of those seven days (the
orders list takes `customer`, `from` and `to` from its address).
-}
goTo : Msg -> Model -> Maybe String
goTo msg model =
    case msg of
        WeekSelected index ->
            Remote.toMaybe model.stats
                |> Maybe.andThen (\stats -> List.head (List.drop index stats.weeks))
                |> Maybe.andThen (\( day, _ ) -> Date.fromIso day)
                |> Maybe.map
                    (\monday ->
                        "/orders?customer=" ++ String.fromInt model.id ++ "&from=" ++ Date.toIso monday ++ "&to=" ++ Date.toIso (Date.addDays 6 monday)
                    )

        _ ->
            Nothing


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        GotStats (Err f) ->
            Just f

        GotOrders _ (Err f) ->
            Just f

        GotRecipients (Err f) ->
            Just f

        StandingMsg inner ->
            Standing.failure inner

        Deactivated (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        problem result =
            Result.mapError Api.failureProblem result
    in
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail (problem result) }, Cmd.none )

        GotStats result ->
            ( { model | stats = Remote.settle model.stats (problem result) }, Cmd.none )

        GotOrders page result ->
            if page /= model.ordersPage then
                ( model, Cmd.none )

            else
                ( { model | orders = Remote.settle model.orders (problem result) }, Cmd.none )

        GotRecipients result ->
            ( { model | recipients = Remote.settle model.recipients (problem result) }, Cmd.none )

        RetryDetail ->
            ( { model | detail = Remote.refresh model.detail }, loadDetail model.id )

        RetryStats ->
            ( { model | stats = Remote.refresh model.stats }, loadStats model.id )

        RetryOrders ->
            ( { model | orders = Remote.refresh model.orders }, loadOrders model.id model.ordersPage )

        RetryRecipients ->
            ( { model | recipients = Remote.refresh model.recipients }, loadRecipients model.id )

        ToPage page ->
            ( { model | ordersPage = page, orders = Remote.refresh model.orders }, loadOrders model.id page )

        Ask ->
            ConfirmDialog.open "customer-deactivate" model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                ConfirmDialog.close model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        Confirm ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        body =
                            E.object [ ( "version", E.int detail.row.version ) ]

                        ( key, attempt ) =
                            Ui.attemptKey (model.seed ++ "-deactivate-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
                    in
                    ( { model | counter = model.counter + 1, attempt = attempt, dialog = ConfirmDialog.setBusy model.dialog }
                    , Api.send "POST" ("/api/customers/" ++ String.fromInt model.id ++ "/deactivate") (Just key) (Just body) Customers.detailDecoder Deactivated
                    )

                Nothing ->
                    ( model, Cmd.none )

        Deactivated result ->
            let
                answered =
                    { model | attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close answered.dialog
                    in
                    ( { answered | detail = Remote.Loaded detail, dialog = dialog, flash = Just (Words.word ctx.locale "deactivated") }, Cmd.map DialogMsg cmd )

                Err f ->
                    ( { answered | dialog = ConfirmDialog.setFailed (Api.failureProblem f) answered.dialog }, Cmd.none )

        WeekSelected _ ->
            ( model, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, stats = Remote.refresh model.stats, orders = Remote.refresh model.orders, recipients = Remote.refresh model.recipients }
            , Cmd.batch [ loadDetail model.id, loadStats model.id, loadOrders model.id model.ordersPage, loadRecipients model.id, Cmd.map StandingMsg (Standing.load model.id) ]
            )

        StandingMsg inner ->
            let
                ( standing, cmd, made ) =
                    Standing.update ctx inner model.standing
            in
            ( { model | standing = standing }
            , Cmd.batch
                [ Cmd.map StandingMsg cmd
                , if made then
                    loadOrders model.id model.ordersPage

                  else
                    Cmd.none
                ]
            )

        TableMsg which inner ->
            case which of
                Sites ->
                    Table.update inner model.sites |> Tuple.mapBoth (\s -> { model | sites = s }) (Cmd.map (TableMsg Sites))

                Recipients ->
                    Table.update inner model.recipientTable |> Tuple.mapBoth (\s -> { model | recipientTable = s }) (Cmd.map (TableMsg Recipients))

                OrdersTable ->
                    Table.update inner model.orderTable |> Tuple.mapBoth (\s -> { model | orderTable = s }) (Cmd.map (TableMsg OrdersTable))


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        name =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.name) |> Maybe.withDefault ""
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message name
        , ConfirmDialog.consequences [ Words.word ctx.locale "deactivateBody" ]
        , ConfirmDialog.confirmLabel (Words.word ctx.locale "deactivate")
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel CancelDialog
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Words.word ctx.locale "deactivateTitle")
    ]
        ++ List.map (Overlay.map StandingMsg) (Standing.overlays ctx (Remote.toMaybe model.detail |> Maybe.map .sites |> Maybe.withDefault []) model.standing)



-- VIEW


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        locale =
            ctx.locale

        word =
            Words.word locale

        canWrite =
            List.member "customer.write" permissions

        title =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.name) |> Maybe.withDefault (word "title")

        actions =
            case Remote.toMaybe model.detail of
                Just d ->
                    if canWrite && d.row.active then
                        [ Button.view [ Button.secondary, Button.id "customer-edit", Button.icon Icon.edit, Button.href (Link.internal ("/customers/" ++ String.fromInt model.id ++ "/edit")), Button.settings ctx.settings ] (Words.word locale "edit")
                        , Button.view [ Button.danger, Button.id "customer-deactivate", Button.onClick Ask, Button.settings ctx.settings ] (word "deactivate")
                        ]

                    else
                        []

                Nothing ->
                    []

        badges =
            case Remote.toMaybe model.detail of
                Just d ->
                    [ Badge.view [ Badge.tone (statusTone d.row.active), Badge.settings ctx.settings ] (word (activeKey d.row.active)) ]

                Nothing ->
                    []
    in
    Detail.frame
        { back = { href = "/customers", label = word "back" }
        , title = title
        , badges = badges
        , actions = actions
        }
        (List.concat
            [ case model.flash of
                Just text ->
                    [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "customer-flash", Alert.settings ctx.settings ] text ]

                Nothing ->
                    [ Html.text "" ]
            , [ Stat.row (tiles ctx model)
              , chartCard ctx (word "weekly") (weeklyChart ctx model)
              ]
            , RemoteView.view [ RemoteView.id "customer-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ] model.detail (detailBody ctx permissions model)
            ]
        )


statusTone : Bool -> Theme.Tone
statusTone active =
    if active then
        Theme.Success

    else
        Theme.Neutral


activeKey : Bool -> String
activeKey active =
    if active then
        "active"

    else
        "inactive"


chartCard : Context -> String -> Html msg -> Html msg
chartCard ctx title body =
    Detail.card ctx title [ body ]


tiles : Context -> Model -> List (Html Msg)
tiles ctx model =
    let
        word =
            Words.word ctx.locale

        tile id label extra =
            Stat.view
                [ Stat.label (word label)
                , Stat.id id
                , Stat.settings ctx.settings
                , Stat.onRetry RetryStats
                , Stat.remote model.stats extra
                ]

        percent rate =
            case rate of
                Just r ->
                    [ Stat.decimal 1 (r * 100), Stat.unit "%" ]

                Nothing ->
                    []
    in
    [ tile "tile-orders90" "orders90" (\s -> [ Stat.int s.orders90 ])
    , tile "tile-on-time" "onTime" (\s -> percent s.onTimeRate)
    , tile "tile-failed" "failedRate" (\s -> percent s.failedRate)
    , tile "tile-revenue" "revenue" (\s -> Money.fromMinor Money.nok s.revenueMinor |> Maybe.map (\m -> [ Stat.money m ]) |> Maybe.withDefault [])
    ]


weeklyChart : Context -> Model -> Html Msg
weeklyChart ctx model =
    let
        data stats =
            let
                points =
                    List.filterMap (\( day, n ) -> Date.fromIso day |> Maybe.map (\d -> ( d, toFloat n ))) stats.weeks
            in
            Chart.byDate (List.map Tuple.first points) [ Chart.series (Words.word ctx.locale "weeklyLabel") (List.map Tuple.second points) ]
    in
    Chart.barRemote
        [ Chart.ariaLabel (Words.word ctx.locale "weekly")
        , Chart.id "chart-customer-weeks"
        , Chart.emptyText (Words.word ctx.locale "noData")
        , Chart.onSelect WeekSelected
        , Chart.onRetry RetryStats
        , Chart.settings ctx.settings
        ]
        (Remote.map data model.stats)


detailBody : Context -> List String -> Model -> Detail -> List (Html Msg)
detailBody ctx permissions model detail =
    let
        word =
            Words.word ctx.locale

        r =
            detail.row

        text key value =
            DescriptionList.text (word key)
                (if value == "" then
                    Detail.none ctx

                 else
                    value
                )

        facts =
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                [ text "number" r.number
                , text "segment" (Words.segmentName ctx.locale r.segment)
                , text "serviceClass" (word r.serviceClass)
                , text "orgNo" r.orgNo
                , text "contact" r.contact
                , text "phone" r.phone
                , text "email" r.email
                , text "invoiceRef" r.invoiceRef
                , text "note" r.note
                ]
    in
    [ Detail.card ctx (word "facts") [ facts ]
    , Detail.card ctx (word "sites") [ sitesTable ctx model detail.sites ]
    , Detail.card ctx (word "recipients" ++ " (" ++ String.fromInt detail.recipientCount ++ ")") [ recipientsTable ctx model ]
    , Standing.view ctx (List.member "order.write" permissions && r.active) detail.sites model.standing |> Html.map StandingMsg
    , Detail.card ctx (word "ordersSection") (ordersPart ctx model)
    , Detail.card ctx (word "trail") [ History.view ctx detail.trail ]
    ]


sitesTable : Context -> Model -> List Site -> Html Msg
sitesTable ctx model sites =
    let
        word =
            Words.word ctx.locale
    in
    Table.view (TableMsg Sites)
        [ Table.remote (Remote.Loaded sites)
        , Table.rowId Ids.int .id
        , Table.rowLabel .street
        , Table.columns
            [ Table.text (Table.columnId "label") (word "label") .label []
            , Table.text (Table.columnId "street") (word "street") .street [ Table.minWidth 160 ]
            , Table.text (Table.columnId "postalCode") (word "postalCode") (\s -> s.postalCode ++ " " ++ s.city) []
            , Table.text (Table.columnId "depot") (word "depot") .depotName []
            , Table.int (Table.columnId "uses") (word "uses") .uses [ Table.alignRight ]
            ]
        , Table.ariaLabel (word "sites")
        , Table.emptyState [ EmptyState.title (word "noSites") ]
        , Table.settings ctx.settings
        ]
        model.sites


recipientsTable : Context -> Model -> Html Msg
recipientsTable ctx model =
    let
        word =
            Words.word ctx.locale
    in
    Table.view (TableMsg Recipients)
        [ Table.remote model.recipients
        , Table.rowId Ids.int .id
        , Table.rowLabel .street
        , Table.columns
            [ Table.text (Table.columnId "label") (word "label") .label []
            , Table.text (Table.columnId "street") (word "street") .street [ Table.minWidth 160 ]
            , Table.text (Table.columnId "postalCode") (word "postalCode") (\a -> a.postalCode ++ " " ++ a.city) []
            ]
        , Table.ariaLabel (word "recipients")
        , Table.onRetry RetryRecipients
        , Table.emptyState [ EmptyState.title (word "recipients") ]
        , Table.settings ctx.settings
        ]
        model.recipientTable


ordersPart : Context -> Model -> List (Html Msg)
ordersPart ctx model =
    let
        word =
            Words.word ctx.locale

        settings =
            ctx.settings

        footer paged =
            Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ Button.view [ Button.secondary, Button.small, Button.id "customer-orders-previous", Button.disabled (paged.page <= 1), Button.onClick (ToPage (paged.page - 1)), Button.settings settings ] (word "previous")
                , Html.text (Words.ofTotal ctx.locale (min (paged.page * paged.pageSize) paged.total) paged.total)
                , Button.view [ Button.secondary, Button.small, Button.id "customer-orders-next", Button.disabled (paged.page * paged.pageSize >= paged.total), Button.onClick (ToPage (paged.page + 1)), Button.settings settings ] (word "next")
                ]
    in
    [ Table.view (TableMsg OrdersTable)
        [ Table.remote (Remote.map .items model.orders)
        , Table.rowId Ids.int .id
        , Table.rowLabel .number
        , Table.columns
            [ Table.link (Table.columnId "number") (word "number") { text = .number, target = \o -> Link.internal ("/orders/" ++ String.fromInt o.id) } [ Table.minWidth 110 ]
            , Table.text (Table.columnId "city") (word "city") .city []
            , Table.text (Table.columnId "dueOn") (word "dueOn") (\o -> Ui.dateText settings o.dueOn) []
            , Table.status (Table.columnId "status") (word "status") (\o -> ( Ui.orderTone o.status, Copy.status ctx.locale o.status )) []
            ]
        , Table.ariaLabel (word "ordersSection")
        , Table.onRetry RetryOrders
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (word "noOrders") ]
        , Table.settings settings
        ]
        model.orderTable
    , case Remote.toMaybe model.orders of
        Just paged ->
            footer paged

        Nothing ->
            Html.text ""
    ]
