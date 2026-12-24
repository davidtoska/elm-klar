module Page.Rfq exposing (Config, Model, Msg, init, update, view)

{-| Screen 46, one request for offers (H30): what is asked for and whom, the offers with their landed
cost in one currency, the comparison, and the award. An offer that cannot be awarded keeps its button,
which says why; the server refuses it all the same.
-}

import Api.Records exposing (Action)
import Api.Sourcing exposing (Offer, Rfq)
import Command
import Context exposing (Context)
import Copy.Sourcing as T
import Date.Text
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Page.Customer
import Route
import Ui


type alias Model =
    { onlyDifferences : Bool }


type Msg
    = OnlyDifferences Bool
    | TableMsg


init : Model
init =
    { onlyDifferences = False }


update : Msg -> Model -> Model
update msg model =
    case msg of
        OnlyDifferences on ->
            { model | onlyDifferences = on }

        TableMsg ->
            model


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Model -> Remote Rfq -> Html msg
view ctx config model remote =
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe remote |> Maybe.map .title |> Maybe.withDefault (T.request ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "rfqs"), label = T.rfqs ctx.locale }
            , PageHeader.actions (Remote.toMaybe remote |> Maybe.map (.actions >> List.filter (\a -> a.id /= "award") >> List.map (actionButton ctx config)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "rfq-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config model))
        ]


actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view [ Button.secondary, Button.id ("action-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] action.label


body : Context -> Config msg -> Model -> Rfq -> List (Html msg)
body ctx config model rfq =
    let
        locale =
            ctx.locale

        current =
            List.filter (\o -> List.member o.status [ "submitted", "awarded", "declined" ]) rfq.offers
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Badge.status (Ui.statusTone rfq.status) (T.stateName locale rfq.status) ]
    , Layout.grid [ Layout.minColumn 320, Layout.gap 6 ]
        [ facts ctx rfq
        , Card.view [ Card.title (T.invited locale), Card.id "rfq-invited" ]
            [ Layout.stack [ Layout.gap 3 ]
                (List.map
                    (\s ->
                        Layout.row [ Layout.gap 3, Layout.wrap ]
                            [ link ctx "suppliers" s.id s.title
                            , if s.answered then
                                Badge.status Theme.Success (T.answered locale)

                              else
                                Badge.status Theme.Neutral (T.waiting locale)
                            ]
                    )
                    rfq.invited
                )
            ]
        ]
    , Card.view [ Card.title (T.offersTitle locale), Card.id "rfq-offers" ]
        [ Layout.stack [ Layout.gap 4 ] [ Text.paragraph (T.landedNote locale), offersTable ctx config rfq ] ]
    , if List.length current > 1 then
        Card.view [ Card.title (T.compare locale), Card.id "rfq-compare" ] [ comparison ctx config model current ]

      else
        Html.text ""
    , Card.view [ Card.id "rfq-history" ] [ Page.Customer.historyPanel ctx (T.history locale) rfq.history ]
    ]


facts : Context -> Rfq -> Html msg
facts ctx rfq =
    let
        locale =
            ctx.locale

        linked kind label ( id, number ) =
            if id == "" then
                []

            else
                [ DescriptionList.html label (link ctx kind id number) ]
    in
    Card.view [ Card.title (T.request locale), Card.id "rfq-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            ([ DescriptionList.html (T.product locale) (link ctx "products" rfq.product rfq.productTitle) |> DescriptionList.fullWidth
             , DescriptionList.text (T.quantity locale) (String.fromInt rfq.quantity)
             , DescriptionList.text (T.deliverTo locale) rfq.warehouseTitle
             , DescriptionList.text (T.needBy locale) (Date.Text.short locale rfq.needBy)
             , DescriptionList.text (T.answerBy locale) (Date.Text.short locale rfq.answerBy)
             ]
                ++ linked "orders" (T.order locale) rfq.order
                ++ linked "purchases" (T.purchase locale) rfq.purchase
                ++ (if rfq.notes == "" then
                        []

                    else
                        [ DescriptionList.text (T.notes locale) rfq.notes |> DescriptionList.fullWidth ]
                   )
            )
        ]


link : Context -> String -> String -> String -> Html msg
link ctx kind id label =
    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))) label


{-| The lowest landed cost in NOK among the offers that count.
-}
lowest : List Offer -> Maybe Int
lowest offers =
    offers |> List.filter (\o -> o.status == "submitted") |> List.map (.landedNok >> Money.toMinor) |> List.minimum


marks : Context -> Maybe Int -> Offer -> Html msg
marks ctx least offer =
    Layout.row [ Layout.gap 2, Layout.wrap ]
        [ if offer.status == "submitted" then
            Html.text ""

          else
            Badge.status (Ui.statusTone offer.status) (T.stateName ctx.locale offer.status)
        , if offer.status == "submitted" && Just (Money.toMinor offer.landedNok) == least then
            Badge.status Theme.Success (T.cheapest ctx.locale)

          else
            Html.text ""
        , if offer.late then
            Badge.status Theme.Warning (T.late ctx.locale)

          else
            Html.text ""
        ]


offersTable : Context -> Config msg -> Rfq -> Html msg
offersTable ctx config rfq =
    let
        locale =
            ctx.locale

        award =
            List.filter (\a -> a.id == "award") rfq.actions |> List.head

        ordered =
            List.sortBy
                (\o ->
                    ( if o.status == "replaced" then
                        1

                      else
                        0
                    , Money.toMinor o.landedNok
                    )
                )
                rfq.offers
    in
    Table.view (\_ -> config.toMsg TableMsg)
        [ Table.ariaLabel (T.offersTitle locale)
        , Table.rowId Ids.string .id
        , Table.rowLabel .supplierTitle
        , Table.remote (Remote.Loaded ordered)
        , Table.columns
            ([ Table.text (Table.columnId "supplier") (T.supplier locale) .supplierTitle [ Table.minWidth 160 ]
             , Table.custom (Table.columnId "marks") (T.state locale) (marks ctx (lowest rfq.offers)) [ Table.unsortable, Table.minWidth 170 ]
             , Table.money (Table.columnId "price") (T.unitPrice locale) .price []
             , Table.money (Table.columnId "landedNok") (T.landed locale) .landedNok []
             , Table.text (Table.columnId "due") (T.delivery locale) (.due >> Date.Text.short locale) [ Table.width 130 ]
             ]
                ++ (case award of
                        Just action ->
                            [ Table.custom (Table.columnId "award") (T.award locale) (awardButton ctx config action) [ Table.unsortable, Table.width 120 ] ]

                        Nothing ->
                            []
                   )
            )
        , Table.sortableColumns []
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (T.noOffers locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "rfq-offers-table")


{-| The form with this offer in it, or a button that cannot be used and says why.
-}
awardButton : Context -> Config msg -> Action -> Offer -> Html msg
awardButton ctx config action offer =
    let
        button attrs =
            Button.view ([ Button.small, Button.id ("award-" ++ offer.id), Button.settings ctx.settings ] ++ attrs) (T.award ctx.locale)

        with field =
            case field.key of
                "offer" ->
                    { field | value = offer.id }

                "quantity" ->
                    { field | value = String.fromInt offer.awardable }

                _ ->
                    field
    in
    if offer.status /= "submitted" then
        Html.text ""

    else if List.member offer.refusal [ "", "minimum" ] then
        button [ Button.primary, Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction { action | fields = List.map with action.fields })) ]

    else
        Tooltip.wrap [ Tooltip.settings ctx.settings ]
            (T.refusal ctx.locale offer.refusal)
            (\attrs -> Html.span attrs [ button [ Button.secondary, Button.ariaDisabled True ] ])


comparison : Context -> Config msg -> Model -> List Offer -> Html msg
comparison ctx config model offers =
    let
        locale =
            ctx.locale

        amount label read =
            Compare.text label (read >> Money.toString locale)

        until offer =
            if offer.validUntil == "" then
                T.noLimit locale

            else
                Date.Text.short locale offer.validUntil

        reason offer =
            if offer.refusal == "" then
                Nothing

            else
                Just (T.refusal locale offer.refusal)
    in
    Compare.view
        [ Compare.id "rfq-comparison"
        , Compare.onlyDifferences model.onlyDifferences
        , Compare.onOnlyDifferences (OnlyDifferences >> config.toMsg)
        , Compare.settings ctx.settings
        ]
        { ariaLabel = T.compare locale
        , ids = Ids.string
        , id = .id
        , header = .supplierTitle >> Html.text
        , fields =
            [ Compare.heading (T.cost locale)
            , amount (T.landed locale) .landedNok
            , amount (T.landedOwn locale) .landed
            , amount (T.landedUnit locale) .unitNok
            , amount (T.unitPrice locale) .price
            , amount (T.shipping locale) .shipping
            , Compare.heading (T.time locale)
            , Compare.text (T.delivery locale) (.due >> Date.Text.short locale)
            , Compare.text (T.validUntil locale) until
            , Compare.heading (T.terms_ locale)
            , Compare.text (T.quantity locale) (.quantity >> String.fromInt)
            , Compare.text (T.minimum locale) (.minimum >> String.fromInt)
            , Compare.maybe (T.notAwardable locale) reason
            , Compare.text (T.evidence locale) .evidence
            ]
        }
        offers
