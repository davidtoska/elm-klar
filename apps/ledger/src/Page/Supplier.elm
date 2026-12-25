module Page.Supplier exposing (Model, Msg, init, update, view)

{-| One supplier (screen 32): the facts, the figures from the journal (postings and the last one)
and Edit for whoever may manage suppliers. Bills and payments arrive with the bill slices.
-}

import Api
import Api.Bills
import Api.Suppliers exposing (Supplier)
import Copy
import Copy.Bills as B
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Suppliers as S
import Html exposing (Html)
import Json.Decode as Decode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Time
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , supplier : Remote Supplier
    , bills : Remote (List Api.Bills.Bill)
    , table : Table.State Int
    }


type Msg
    = Got (Result Api.Failure Supplier)
    | Reload
    | GotBills (Result Api.Failure (List Api.Bills.Bill))
    | ReloadBills
    | TableMsg Table.Msg


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id, supplier = Remote.NotAsked |> Remote.refresh, bills = Remote.NotAsked |> Remote.refresh, table = Table.init "supplier-bills-table" }
    , Cmd.batch [ load id, loadBills id ]
    )


load : Int -> Cmd Msg
load id =
    Ui.get ("/api/suppliers/" ++ String.fromInt id) Api.Suppliers.supplierDecoder Got


loadBills : Int -> Cmd Msg
loadBills id =
    Ui.get ("/api/bills?pageSize=10&sort=billDate&dir=desc&supplierId=" ++ String.fromInt id)
        (Decode.field "items" (Decode.list Api.Bills.billDecoder))
        GotBills


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got result ->
            let
                ( supplier, effect ) =
                    Ui.settle model.supplier result
            in
            ( { model | supplier = supplier }, Cmd.none, effect )

        GotBills result ->
            let
                ( bills, effect ) =
                    Ui.settle model.bills result
            in
            ( { model | bills = bills }, Cmd.none, effect )

        ReloadBills ->
            ( { model | bills = Remote.refresh model.bills }, loadBills model.id, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Reload ->
            ( { model | supplier = Remote.refresh model.supplier }, load model.id, NoEffect )


view : Settings -> List String -> Model -> Html Msg
view settings permissions model =
    let
        locale =
            Settings.locale settings

        title =
            Remote.toMaybe model.supplier |> Maybe.map .name |> Maybe.withDefault (S.suppliers locale)

        edit =
            if Ui.roleOf permissions "supplier.manage" then
                [ Button.view
                    [ Button.settings settings
                    , Button.id "supplier-edit"
                    , Button.icon Icon.edit
                    , Button.href (Link.internal (Route.href (Route.SupplierEdit model.id)))
                    ]
                    (Words.edit locale)
                ]

            else
                []

        badges =
            case Remote.toMaybe model.supplier of
                Just s ->
                    [ Badge.status
                        (if s.active then
                            Theme.Success

                         else
                            Theme.Neutral
                        )
                        s.number
                    ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (Ui.pageHeader settings { title = title, subtitle = "", back = Just ( Route.href Route.Suppliers, S.suppliers locale ), actions = edit, badges = badges }
            :: RemoteView.view [ RemoteView.onRetry Reload, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                model.supplier
                (\s -> [ stats settings model s, facts settings s, billsCard settings model, historyCard settings model ])
        )


stats : Settings -> Model -> Supplier -> Html Msg
stats settings model s =
    let
        locale =
            Settings.locale settings
    in
    Stat.row
        [ Stat.view [ Stat.label (S.postings locale), Stat.id "supplier-postings", Stat.int s.postings, Stat.settings settings ]
        , Stat.view
            [ Stat.label (B.awaiting locale)
            , Stat.id "supplier-open-bills"
            , Stat.int (Remote.toMaybe model.bills |> Maybe.map (List.filter (\b -> b.status == "submitted") >> List.length) |> Maybe.withDefault 0)
            , Stat.settings settings
            ]
        , Stat.view [ Stat.label (S.lastPosting locale), Stat.id "supplier-last", Stat.value (Ui.date settings s.lastPosting |> orDash), Stat.settings settings ]
        ]


orDash : String -> String
orDash text =
    if String.isEmpty text then
        "-"

    else
        text


facts : Settings -> Supplier -> Html Msg
facts settings s =
    let
        locale =
            Settings.locale settings

        nonEmpty text =
            if String.isEmpty text then
                Nothing

            else
                Just text
    in
    Card.view [ Card.title (S.suppliers locale), Card.headingLevel 2, Card.id "supplier-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
            [ DescriptionList.text (Lists.name locale) s.name
            , DescriptionList.maybe (Words.email locale) (nonEmpty s.email)
            , DescriptionList.text (Lists.country locale) s.country
            , DescriptionList.text (Lists.currency locale) s.currency
            , DescriptionList.maybe (Words.orgNo locale) (nonEmpty s.orgNo)
            , DescriptionList.maybe (Words.address locale) (nonEmpty (String.join ", " (List.filter (not << String.isEmpty) [ s.address, String.trim (s.postalCode ++ " " ++ s.city) ])))
            , DescriptionList.maybe (S.bankAccount locale) (nonEmpty s.bankAccountNo)
            , DescriptionList.maybe (S.iban locale) (nonEmpty s.iban)
            , DescriptionList.text (Words.paymentDays locale) (Words.days locale s.paymentDays)
            , DescriptionList.maybe (S.defaultAccount locale) (nonEmpty (Locale.pick locale { nb = s.defaultAccountNb, en = s.defaultAccount }))
            , DescriptionList.maybe (S.vatCode locale) (nonEmpty s.defaultVatCode)
            ]
        ]


billsCard : Settings -> Model -> Html Msg
billsCard settings model =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (B.bills locale), Card.headingLevel 2, Card.id "supplier-bills" ]
        [ Table.view TableMsg
            [ Table.ariaLabel (B.label locale)
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 120, Table.unsortable, Table.cell (\b -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.BillDetail b.id))) b.number) ]
                , Table.text (Table.columnId "billDate") (B.billDate locale) (\b -> Ui.date settings b.billDate) [ Table.width 130, Table.unsortable ]
                , Table.text (Table.columnId "dueDate") (B.dueDate locale) (\b -> Ui.date settings b.dueDate) [ Table.width 130, Table.unsortable ]
                , Table.money (Table.columnId "gross") (Lists.gross locale) .gross [ Table.unsortable ]
                , Table.text (Table.columnId "status") (Lists.status locale) (\b -> B.statusName locale b.status) [ Table.unsortable ]
                ]
            , Table.rowId Ids.int .id
            , Table.remote model.bills
            , Table.onRetry ReloadBills
            ]
            model.table
        ]


{-| The supplier's bills as a timeline, newest first.
-}
historyCard : Settings -> Model -> Html Msg
historyCard settings model =
    let
        locale =
            Settings.locale settings

        event b =
            Date.posixFromIso b.billDate
                |> Maybe.map
                    (\at ->
                        ( Time.posixToMillis at
                        , Timeline.event (b.number ++ " " ++ B.statusName locale b.status) at (Ui.money settings b.gross)
                            |> Timeline.withHref (Route.href (Route.BillDetail b.id))
                        )
                    )
    in
    Card.view [ Card.title (B.history locale), Card.headingLevel 2, Card.id "supplier-history" ]
        [ Timeline.view
            [ Timeline.settings settings
            , Timeline.ariaLabel (B.history locale)
            , Timeline.headingLevel 3
            , Timeline.emptyTitle (B.noHistory locale)
            ]
            (Remote.toMaybe model.bills
                |> Maybe.withDefault []
                |> List.filterMap event
                |> List.sortBy (Tuple.first >> negate)
                |> List.map Tuple.second
            )
        ]
