module Page.Plans exposing (Model, Msg, enter, init, update, view)

{-| Plans (screen 32, S18): the price list as cards with a currency chosen once, a comparison of all
plans, the usage tiers and the price history of one plan, and a calculator that runs `Pricing` in
the browser and asks the server's preview for the same number. Read-only; the editor is E5.
-}

import Api
import Api.Plans as Plans exposing (Plan, Preview)
import Context exposing (Context, Out(..))
import Copy.Billing as Texts
import Copy.PlanEdit as PlanTexts
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.CardList as CardList
import Klar.Compare as Compare
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Pricing
import Route
import Ui
import Url.Builder


type alias Model =
    { plans : Remote (List Plan)
    , currency : Select.State String
    , compare : Bool
    , plan : Select.State String
    , metric : Select.State String
    , quantity : NumberInput.State
    , preview : Remote Preview
    , ticket : Int
    , tiers : Table.State String
    , versions : Table.State String
    }


type Msg
    = GotPlans (Result Api.Failure (List Plan))
    | CurrencyMsg (Select.Msg String)
    | ToggleCompare
    | PlanMsg (Select.Msg String)
    | MetricMsg (Select.Msg String)
    | QuantityMsg NumberInput.Msg
    | GotPreview Int (Result Api.Failure Preview)
    | TiersMsg Table.Msg
    | VersionsMsg Table.Msg
    | Retry


init : Model
init =
    { plans = Remote.NotAsked
    , currency = Select.init "plans-currency" |> Select.setValue (Just "NOK")
    , compare = False
    , plan = Select.init "plans-calc-plan" |> Select.setValue (Just "growth")
    , metric = Select.init "plans-calc-metric" |> Select.setValue (Just "api_calls")
    , quantity = NumberInput.init "plans-calc-quantity" |> NumberInput.setValue (Just 1200000)
    , preview = Remote.NotAsked
    , ticket = 0
    , tiers = Table.init "plans-tiers"
    , versions = Table.init "plans-versions"
    }


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "DKK", "GBP" ]


metrics : List String
metrics =
    [ "api_calls", "events_delivered", "storage_gb" ]


currencyOf : Model -> String
currencyOf model =
    Select.value model.currency |> Maybe.withDefault "NOK"


planOf : Model -> String
planOf model =
    Select.value model.plan |> Maybe.withDefault "growth"


metricOf : Model -> String
metricOf model =
    Select.value model.metric |> Maybe.withDefault "api_calls"


quantityOf : Model -> Int
quantityOf model =
    NumberInput.value model.quantity |> Maybe.map (\x -> max 0 (round x)) |> Maybe.withDefault 0


enter : Context -> Model -> ( Model, Cmd Msg, List Out )
enter context model =
    let
        next =
            { model | plans = Remote.refresh model.plans, ticket = model.ticket + 1 }
    in
    ( next, Cmd.batch [ fetch context, preview context next ], [] )


fetch : Context -> Cmd Msg
fetch context =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = Url.Builder.absolute [ "api", "plans" ] [ Url.Builder.int "pageSize" 50 ]
        , key = ""
        , body = Nothing
        , decoder = Plans.listDecoder
        , toMsg = GotPlans
        }


preview : Context -> Model -> Cmd Msg
preview context model =
    Api.request
        { locale = Settings.locale context.settings
        , method = "POST"
        , path = "/api/plans/price-preview"
        , key = context.keySeed ++ "-calc-" ++ String.fromInt model.ticket
        , body = Just (Plans.previewBody { plan = planOf model, metric = metricOf model, quantity = quantityOf model, currency = currencyOf model })
        , decoder = Plans.previewDecoder
        , toMsg = GotPreview model.ticket
        }


ended : Api.Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


{-| After a change of the calculator's inputs: a new request, and the answers of older ones are dropped.
-}
ask : Context -> Model -> Cmd Msg -> ( Model, Cmd Msg, List Out )
ask context model cmd =
    let
        next =
            { model | preview = Remote.refresh model.preview, ticket = model.ticket + 1 }
    in
    ( next, Cmd.batch [ cmd, preview context next ], [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        GotPlans (Ok plans) ->
            ( { model | plans = Remote.Loaded plans }, Cmd.none, [] )

        GotPlans (Err failure) ->
            ( { model | plans = Remote.settle model.plans (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        Retry ->
            ( { model | plans = Remote.refresh model.plans }, fetch context, [] )

        CurrencyMsg inner ->
            let
                ( currency, cmd ) =
                    Select.update inner model.currency

                next =
                    { model | currency = currency }
            in
            if currencyOf next /= currencyOf model then
                ask context next (Cmd.map CurrencyMsg cmd)

            else
                ( next, Cmd.map CurrencyMsg cmd, [] )

        PlanMsg inner ->
            let
                ( plan, cmd ) =
                    Select.update inner model.plan

                next =
                    { model | plan = plan }
            in
            if planOf next /= planOf model then
                ask context next (Cmd.map PlanMsg cmd)

            else
                ( next, Cmd.map PlanMsg cmd, [] )

        MetricMsg inner ->
            let
                ( metric, cmd ) =
                    Select.update inner model.metric

                next =
                    { model | metric = metric }
            in
            if metricOf next /= metricOf model then
                ask context next (Cmd.map MetricMsg cmd)

            else
                ( next, Cmd.map MetricMsg cmd, [] )

        QuantityMsg inner ->
            let
                ( quantity, cmd ) =
                    NumberInput.update inner model.quantity

                next =
                    { model | quantity = quantity }
            in
            if quantityOf next /= quantityOf model then
                ask context next (Cmd.map QuantityMsg cmd)

            else
                ( next, Cmd.map QuantityMsg cmd, [] )

        ToggleCompare ->
            ( { model | compare = not model.compare }, Cmd.none, [] )

        GotPreview ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | preview = Remote.Loaded answer }, Cmd.none, [] )

                    Err failure ->
                        ( { model | preview = Remote.settle model.preview (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        TiersMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.tiers
            in
            ( { model | tiers = table }, Cmd.map TiersMsg cmd, [] )

        VersionsMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.versions
            in
            ( { model | versions = table }, Cmd.map VersionsMsg cmd, [] )



-- VIEW


money : Locale -> String -> Int -> String
money locale currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Money.toString locale)
        |> Maybe.withDefault (String.fromInt minor)


number : Int -> String
number n =
    let
        group digits =
            if String.length digits <= 3 then
                digits

            else
                group (String.dropRight 3 digits) ++ "\u{00A0}" ++ String.right 3 digits
    in
    group (String.fromInt n)


priceOf : String -> Plan -> Maybe Plans.Price
priceOf currency plan =
    List.filter (\p -> p.currency == currency) plan.prices |> List.head


limitText : Locale -> String -> Plan -> String
limitText locale metric plan =
    case List.filter (\l -> l.metric == metric) plan.limits |> List.head of
        Just limit ->
            number limit.included
                ++ (if limit.hardCap then
                        " (" ++ hardLabel locale ++ ")"

                    else
                        ""
                   )

        Nothing ->
            "-"


hardLabel : Locale -> String
hardLabel locale =
    if Klar.Locale.toCode locale == "nb" then
        "fast grense"

    else
        "hard limit"


priceText : Locale -> String -> Plan -> String
priceText locale currency plan =
    priceOf currency plan |> Maybe.map (\p -> money locale currency p.monthlyMinor) |> Maybe.withDefault "-"


seatText : Locale -> String -> Plan -> String
seatText locale currency plan =
    priceOf currency plan |> Maybe.map (\p -> money locale currency p.seatMinor) |> Maybe.withDefault "-"


featuresText : Locale -> Plan -> String
featuresText locale plan =
    if List.isEmpty plan.features then
        Texts.allFeatures locale

    else
        String.join ", " plan.features


planCards : Context -> Model -> Remote (List Plan) -> Html Msg
planCards context model plans =
    let
        locale =
            Settings.locale context.settings

        currency =
            currencyOf model

        field label read =
            CardList.field label (\p -> Text.paragraph (read p))
    in
    CardList.view [ CardList.settings context.settings, CardList.id "plans-cards" ]
        { label = Texts.plansTitle locale
        , items = plans
        , ids = Ids.int
        , id = .id
        , title = .name
        , fields =
            [ field (Texts.monthlyPrice locale) (priceText locale currency)
            , field (Texts.seatPrice locale) (seatText locale currency)
            , field (Texts.metricName locale "api_calls") (limitText locale "api_calls")
            , field (Texts.metricName locale "events_delivered") (limitText locale "events_delivered")
            , field (Texts.metricName locale "storage_gb") (limitText locale "storage_gb")
            , field (Texts.features locale) (featuresText locale)
            , field "" (\p -> Texts.tenantsOn locale p.tenants)
            ]
                ++ (if Context.can context "plan.manage" then
                        [ CardList.field "" (\p -> Link.view [ Link.id ("plan-edit-" ++ p.key), Link.settings context.settings ] (Link.internal (Route.href (Route.PlanEdit p.id))) (PlanTexts.editButton locale)) ]

                    else
                        []
                   )
        }


comparison : Context -> Model -> List Plan -> Html Msg
comparison context model plans =
    let
        locale =
            Settings.locale context.settings

        currency =
            currencyOf model
    in
    Card.view [ Card.title (Texts.compareTitle locale) ]
        [ Compare.view [ Compare.settings context.settings, Compare.id "plans-compare" ]
            { ariaLabel = Texts.compareTitle locale
            , ids = Ids.int
            , id = .id
            , header = \p -> Html.text p.name
            , fields =
                [ Compare.text (Texts.monthlyPrice locale) (priceText locale currency)
                , Compare.text (Texts.seatPrice locale) (seatText locale currency)
                , Compare.text (Texts.metricName locale "api_calls") (limitText locale "api_calls")
                , Compare.text (Texts.metricName locale "events_delivered") (limitText locale "events_delivered")
                , Compare.text (Texts.metricName locale "storage_gb") (limitText locale "storage_gb")
                , Compare.longText (Texts.features locale) (featuresText locale)
                ]
            }
            plans
        ]


type alias TierRow =
    { id : String
    , metric : String
    , from : Int
    , upTo : Maybe Int
    , unitMicro : Int
    }


tierRows : String -> Plan -> List TierRow
tierRows currency plan =
    metrics
        |> List.concatMap
            (\metric ->
                let
                    tiers =
                        Plans.tiersOf metric currency plan

                    step tier ( from, rows ) =
                        ( Maybe.withDefault from tier.upTo
                        , rows ++ [ { id = metric ++ String.fromInt from, metric = metric, from = from, upTo = tier.upTo, unitMicro = tier.unitMicro } ]
                        )
                in
                List.foldl step ( 0, [] ) tiers |> Tuple.second
            )


tiersCard : Context -> Model -> Plan -> Html Msg
tiersCard context model plan =
    let
        locale =
            Settings.locale context.settings

        currency =
            currencyOf model

        rows =
            tierRows currency plan
    in
    Card.view [ Card.title (Texts.tiersTitle locale plan.name) ]
        [ if List.isEmpty rows then
            Text.paragraph (Texts.tiersEmpty locale)

          else
            Table.view TiersMsg
                [ Table.ariaLabel (Texts.tiersTitle locale plan.name)
                , Table.settings context.settings
                , Table.unpaged
                , Table.columns
                    [ Table.text (Table.columnId "metric") (Texts.colMetric locale) (\r -> Texts.metricName locale r.metric) [ Table.minWidth 160 ]
                    , Table.text (Table.columnId "from") (Texts.colFrom locale) (\r -> number (limitOf plan r.metric + r.from + 1)) [ Table.width 160 ]
                    , Table.text (Table.columnId "to")
                        (Texts.colTo locale)
                        (\r ->
                            case r.upTo of
                                Just n ->
                                    number (limitOf plan r.metric + n)

                                Nothing ->
                                    Texts.unlimitedTier locale
                        )
                        [ Table.width 160 ]
                    , Table.text (Table.columnId "price") (Texts.colUnitPrice locale) (\r -> Plans.unitPriceText r.unitMicro ++ " " ++ currency) [ Table.width 180 ]
                    ]
                , Table.remote (Remote.Loaded rows)
                , Table.rowId Ids.string .id
                ]
                model.tiers
        ]


limitOf : Plan -> String -> Int
limitOf plan metric =
    List.filter (\l -> l.metric == metric) plan.limits |> List.head |> Maybe.map .included |> Maybe.withDefault 0


type alias HistoryRow =
    { id : String
    , plan : String
    , version : Int
    , from : String
    , current : Bool
    , price : String
    }


historyCard : Context -> Model -> List Plan -> Html Msg
historyCard context model plans =
    let
        locale =
            Settings.locale context.settings

        currency =
            currencyOf model

        rows =
            plans
                |> List.concatMap
                    (\plan ->
                        List.map
                            (\v ->
                                { id = plan.key ++ String.fromInt v.version
                                , plan = plan.name
                                , version = v.version
                                , from = v.effectiveFrom
                                , current = v.current
                                , price =
                                    List.filter (\p -> p.currency == currency) v.prices
                                        |> List.head
                                        |> Maybe.map (\p -> money locale currency p.monthlyMinor)
                                        |> Maybe.withDefault "-"
                                }
                            )
                            plan.history
                    )
    in
    Card.view [ Card.title (Texts.history locale) ]
        [ Table.view VersionsMsg
            [ Table.ariaLabel (Texts.history locale)
            , Table.settings context.settings
            , Table.unpaged
            , Table.columns
                [ Table.text (Table.columnId "plan") (Texts.colPlan locale) .plan [ Table.minWidth 140 ]
                , Table.text (Table.columnId "version")
                    (Texts.colVersion locale)
                    (\r ->
                        "v"
                            ++ String.fromInt r.version
                            ++ (if r.current then
                                    " (" ++ Texts.currentVersion locale ++ ")"

                                else
                                    ""
                               )
                    )
                    [ Table.width 160 ]
                , Table.text (Table.columnId "from") (Texts.colEffective locale) .from [ Table.width 160 ]
                , Table.text (Table.columnId "price") (Texts.colPrice locale) .price [ Table.width 180 ]
                ]
            , Table.remote (Remote.Loaded rows)
            , Table.rowId Ids.string .id
            ]
            model.versions
        ]


calculator : Context -> Model -> List Plan -> Html Msg
calculator context model plans =
    let
        locale =
            Settings.locale context.settings

        currency =
            currencyOf model

        selected =
            List.filter (\p -> p.key == planOf model) plans |> List.head

        local =
            selected
                |> Maybe.map
                    (\plan ->
                        Pricing.priceUsage (limitOf plan (metricOf model)) (quantityOf model) (Plans.tiersOf (metricOf model) currency plan)
                            |> Tuple.first
                    )

        hardCap =
            selected
                |> Maybe.map (\plan -> List.any (\l -> l.metric == metricOf model && l.hardCap) plan.limits)
                |> Maybe.withDefault False

        serverText =
            case model.preview of
                Remote.Loaded answer ->
                    money locale currency answer.totalMinor

                Remote.Failed _ ->
                    Texts.serverFailed locale

                _ ->
                    "..."

        agree =
            case ( local, model.preview ) of
                ( Just l, Remote.Loaded answer ) ->
                    l == answer.totalMinor

                _ ->
                    False
    in
    Card.view [ Card.title (Texts.calcTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph
                (Texts.calcIntro locale (quantityOf model) (Texts.metricName locale (metricOf model)))
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Select.view PlanMsg
                    [ Select.options (List.map (\p -> Select.option p.key p.name) plans)
                    , Select.label (Texts.calcPlan locale)
                    , Select.settings context.settings
                    ]
                    model.plan
                , Select.view MetricMsg
                    [ Select.options (List.map (\m -> Select.option m (Texts.metricName locale m)) metrics)
                    , Select.label (Texts.calcMetric locale)
                    , Select.settings context.settings
                    ]
                    model.metric
                , NumberInput.view QuantityMsg
                    [ NumberInput.label (Texts.calcQuantity locale)
                    , NumberInput.min 0
                    , NumberInput.decimals 0
                    , NumberInput.grouped
                    , NumberInput.settings context.settings
                    ]
                    model.quantity
                ]
            , if hardCap then
                Alert.view [ Alert.tone Theme.Info, Alert.settings context.settings ] (Texts.calcHardCap locale)

              else
                Html.text ""
            , Html.p [ Attr.id "plans-calc-local" ]
                [ Html.text (Texts.calcLocal locale ++ ": " ++ (local |> Maybe.map (money locale currency) |> Maybe.withDefault "-")) ]
            , Html.p [ Attr.id "plans-calc-server" ]
                [ Html.text (Texts.calcServer locale ++ ": " ++ serverText) ]
            , if agree then
                Text.paragraph (Texts.calcAgree locale)

              else
                Html.text ""
            ]
        ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Texts.plansTitle locale
            , subtitle = Texts.plansIntro locale
            , actions =
                [ Button.view [ Button.onClick ToggleCompare, Button.id "plans-compare-toggle", Button.settings context.settings ]
                    (if model.compare then
                        Texts.compareHide locale

                     else
                        Texts.compareShow locale
                    )
                ]
            }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (Select.view CurrencyMsg
                [ Select.options (List.map (\c -> Select.option c c) currencies)
                , Select.label (Texts.currencyLabel locale)
                , Select.settings context.settings
                ]
                model.currency
                :: RemoteView.view [ RemoteView.settings context.settings, RemoteView.onRetry Retry ]
                    model.plans
                    (\plans ->
                        [ planCards context model (Remote.Loaded plans) ]
                            ++ (if model.compare then
                                    [ comparison context model plans ]

                                else
                                    []
                               )
                            ++ (case List.filter (\p -> p.key == planOf model) plans |> List.head of
                                    Just plan ->
                                        [ tiersCard context model plan ]

                                    Nothing ->
                                        []
                               )
                            ++ [ historyCard context model plans, calculator context model plans ]
                    )
            )
    }
