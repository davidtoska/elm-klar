module Page.PlanEdit exposing (Model, Msg, enter, init, overlays, update, view)

{-| Plan editor (screen 45, E5). The details and limits of a plan are saved in place; a price change
is a new version with an effective date: prices in every currency and the usage tiers, which the
server never writes over an older version. Subscriptions keep the version they were priced on
until "Move" (typed confirmation) puts them on the newest one; `Compare` sets two versions side by
side.

KLAR GAP (E5): the price and tier rows are plain text inputs kept in dictionaries, not a `Form` with
`Spec.rows` and `Spec.money`: a row's `Spec.money` has one fixed currency, and the six currency
rows differ in currency, so one rows-spec cannot carry them.

-}

import Api
import Api.PlanWrite exposing (TierRow, currencies, detailsBody, metrics, minorText, money, priceKey, versionBody)
import Api.Plans as Plans exposing (Plan)
import Context exposing (Context, Out(..))
import Copy.Billing as BillingTexts
import Copy.PlanEdit as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Route
import Ui


type Kind
    = Details
    | NewVersion
    | Archiving


type alias Model =
    { id : Int
    , plan : Remote Plan
    , name : String
    , description : String
    , limits : Dict String String
    , effective : String
    , prices : Dict String String
    , tiers : Dict String (List TierRow)
    , tierMetric : Select.State String
    , tierCurrency : Select.State String
    , cmpA : Select.State Int
    , cmpB : Select.State Int
    , confirm : ConfirmDialog.State
    , keys : Api.Keys
    , busy : Bool
    , problem : Maybe String
    }


type Msg
    = Got Int (Result Api.Failure Plan)
    | Retry
    | NameInput String
    | DescriptionInput String
    | LimitInput String String
    | EffectiveInput String
    | PriceInput String String
    | UpToInput Int String
    | UnitInput Int String
    | AddTier
    | RemoveTier Int
    | MetricMsg (Select.Msg String)
    | CurrencyMsg (Select.Msg String)
    | CmpAMsg (Select.Msg Int)
    | CmpBMsg (Select.Msg Int)
    | SaveDetails
    | SaveVersion
    | Archive
    | Written Kind (Result Api.Failure Plan)
    | AskMove
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmMove
    | CancelMove
    | Moved (Result Api.Failure Int)


init : Model
init =
    { id = 0
    , plan = Remote.NotAsked
    , name = ""
    , description = ""
    , limits = Dict.empty
    , effective = ""
    , prices = Dict.empty
    , tiers = Dict.empty
    , tierMetric = Select.init "planedit-tier-metric" |> Select.setValue (Just "api_calls")
    , tierCurrency = Select.init "planedit-tier-currency" |> Select.setValue (Just "NOK")
    , cmpA = Select.init "planedit-cmp-a"
    , cmpB = Select.init "planedit-cmp-b"
    , confirm = ConfirmDialog.init "planedit-move-dialog"
    , keys = Api.initKeys "plan-edit"
    , busy = False
    , problem = Nothing
    }


tierKey : Model -> String
tierKey model =
    (Select.value model.tierMetric |> Maybe.withDefault "api_calls")
        ++ "/"
        ++ (Select.value model.tierCurrency |> Maybe.withDefault "NOK")



-- LOADING


fetch : Context -> Int -> Cmd Msg
fetch context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = "/api/plans/" ++ String.fromInt id
        , key = ""
        , body = Nothing
        , decoder = Plans.decoder
        , toMsg = Got id
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    ( { init | id = id, plan = Remote.refresh Remote.NotAsked, keys = Api.initKeys (context.keySeed ++ "-plan-edit-" ++ String.fromInt id), tierMetric = model.tierMetric, tierCurrency = model.tierCurrency }
    , fetch context id
    , []
    )


{-| The form fields from the plan as the server has it now; the new version starts as a copy of the
version in effect.
-}
load : Plan -> Model -> Model
load plan model =
    let
        priceFields p =
            [ ( priceKey p.currency "monthly", minorText p.monthlyMinor )
            , ( priceKey p.currency "annual", minorText p.annualMinor )
            , ( priceKey p.currency "seat", minorText p.seatMinor )
            ]

        addTierTo t acc =
            let
                key =
                    t.metric ++ "/" ++ t.currency

                row =
                    { upTo = Maybe.map String.fromInt t.upTo |> Maybe.withDefault "", unit = Plans.unitPriceText t.unitMicro }
            in
            Dict.update key (\old -> Just (Maybe.withDefault [] old ++ [ row ])) acc

        versions =
            List.map .version plan.history

        newest =
            List.maximum versions

        before =
            List.filter (\v -> Just v /= newest) versions |> List.maximum
    in
    { model
        | plan = Remote.Loaded plan
        , name = plan.name
        , description = plan.description
        , limits = List.map (\l -> ( l.metric, String.fromInt l.included )) plan.limits |> Dict.fromList
        , effective = ""
        , prices = List.concatMap priceFields plan.prices |> Dict.fromList
        , tiers = List.foldl addTierTo Dict.empty plan.tiers
        , cmpA = Select.setValue (Maybe.map Just before |> Maybe.withDefault newest) model.cmpA
        , cmpB = Select.setValue newest model.cmpB
        , busy = False
        , problem = Nothing
    }



-- SENDING


send : Context -> Model -> String -> String -> Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
send context model method path payload decoder toMsg =
    let
        ( key, keys ) =
            Api.takeKey model.keys
    in
    ( { model | keys = keys, busy = True, problem = Nothing }
    , Api.request
        { locale = Settings.locale context.settings
        , method = method
        , path = path
        , key = key
        , body = Just payload
        , decoder = decoder
        , toMsg = toMsg
        }
    )


planPath : Model -> String -> String
planPath model tail =
    "/api/plans/" ++ String.fromInt model.id ++ tail


failureText : Api.Failure -> String
failureText failure =
    case Dict.values failure.fields of
        [] ->
            failure.message

        some ->
            String.join " " some


ended : Api.Failure -> List Out
ended failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        plain next =
            ( next, Cmd.none, [] )

        tierEdit change =
            plain { model | tiers = Dict.update (tierKey model) (Maybe.map change) model.tiers }

        rowAt index change rows =
            List.indexedMap
                (\i row ->
                    if i == index then
                        change row

                    else
                        row
                )
                rows
    in
    case msg of
        Got id result ->
            if id /= model.id then
                plain model

            else
                case result of
                    Ok plan ->
                        plain (load plan model)

                    Err failure ->
                        ( { model | plan = Remote.settle model.plan (Err (Api.toProblem failure)) }, Cmd.none, ended failure )

        Retry ->
            ( { model | plan = Remote.refresh model.plan }, fetch context model.id, [] )

        NameInput text ->
            plain { model | name = text }

        DescriptionInput text ->
            plain { model | description = text }

        LimitInput metric text ->
            plain { model | limits = Dict.insert metric text model.limits }

        EffectiveInput text ->
            plain { model | effective = text }

        PriceInput key text ->
            plain { model | prices = Dict.insert key text model.prices }

        UpToInput index text ->
            tierEdit (rowAt index (\row -> { row | upTo = text }))

        UnitInput index text ->
            tierEdit (rowAt index (\row -> { row | unit = text }))

        AddTier ->
            plain { model | tiers = Dict.update (tierKey model) (\old -> Just (Maybe.withDefault [] old ++ [ { upTo = "", unit = "0" } ])) model.tiers }

        RemoveTier index ->
            plain { model | tiers = Dict.update (tierKey model) (Maybe.map (List.indexedMap Tuple.pair >> List.filter (\( i, _ ) -> i /= index) >> List.map Tuple.second)) model.tiers }

        MetricMsg inner ->
            Select.update inner model.tierMetric |> (\( next, cmd ) -> ( { model | tierMetric = next }, Cmd.map MetricMsg cmd, [] ))

        CurrencyMsg inner ->
            Select.update inner model.tierCurrency |> (\( next, cmd ) -> ( { model | tierCurrency = next }, Cmd.map CurrencyMsg cmd, [] ))

        CmpAMsg inner ->
            Select.update inner model.cmpA |> (\( next, cmd ) -> ( { model | cmpA = next }, Cmd.map CmpAMsg cmd, [] ))

        CmpBMsg inner ->
            Select.update inner model.cmpB |> (\( next, cmd ) -> ( { model | cmpB = next }, Cmd.map CmpBMsg cmd, [] ))

        SaveDetails ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    case detailsBody plan model of
                        Just payload ->
                            send context model "PUT" (planPath model "") payload Plans.decoder (Written Details)
                                |> (\( next, cmd ) -> ( next, cmd, [] ))

                        Nothing ->
                            plain { model | problem = Just (Texts.badNumbers locale) }

                Nothing ->
                    plain model

        SaveVersion ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    case versionBody plan model of
                        Just payload ->
                            send context model "POST" (planPath model "/prices") payload Plans.decoder (Written NewVersion)
                                |> (\( next, cmd ) -> ( next, cmd, [] ))

                        Nothing ->
                            plain { model | problem = Just (Texts.badNumbers locale) }

                Nothing ->
                    plain model

        Archive ->
            send context model "POST" (planPath model "/archive") (Encode.object []) Plans.decoder (Written Archiving)
                |> (\( next, cmd ) -> ( next, cmd, [] ))

        Written kind result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }
            in
            case result of
                Ok plan ->
                    ( load plan settled
                    , Cmd.none
                    , [ Notify Theme.Success
                            (case kind of
                                Details ->
                                    Texts.saved locale

                                NewVersion ->
                                    Texts.versionAdded locale

                                Archiving ->
                                    Texts.archived locale
                            )
                      ]
                    )

                Err failure ->
                    ( { settled | problem = Just (failureText failure) }
                    , if failure.status == 409 && failure.code == "conflict" then
                        fetch context model.id

                      else
                        Cmd.none
                    , ended failure
                    )

        AskMove ->
            ConfirmDialog.open "" model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        CancelMove ->
            ConfirmDialog.close model.confirm
                |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMove ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    send context { model | confirm = ConfirmDialog.setBusy model.confirm } "POST" (planPath model "/move-subscriptions") (Encode.object [ ( "confirm", Encode.string plan.key ) ]) (Decode.field "moved" Decode.int) Moved
                        |> (\( next, cmd ) -> ( next, cmd, [] ))

                Nothing ->
                    plain model

        Moved result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False }

                ( closed, closeCmd ) =
                    ConfirmDialog.close settled.confirm
            in
            case result of
                Ok n ->
                    ( { settled | confirm = closed }
                    , Cmd.batch [ Cmd.map ConfirmMsg closeCmd, fetch context model.id ]
                    , [ Notify Theme.Success (Texts.moved locale n) ]
                    )

                Err failure ->
                    ( { settled | confirm = ConfirmDialog.clearFailure settled.confirm, problem = Just (failureText failure) }, Cmd.none, ended failure )



-- VIEW


textField : Context -> { id : String, label : String, value : String, onInput : String -> Msg, hint : Maybe String } -> Html Msg
textField context f =
    TextInput.view
        ([ TextInput.id f.id
         , TextInput.label f.label
         , TextInput.value f.value
         , TextInput.onInput f.onInput
         , TextInput.settings context.settings
         ]
            ++ (case f.hint of
                    Just hint ->
                        [ TextInput.hint hint ]

                    Nothing ->
                        []
               )
        )


detailsCard : Context -> Model -> Plan -> Html Msg
detailsCard context model plan =
    let
        locale =
            Settings.locale context.settings

        limit metric =
            textField context
                { id = "planedit-limit-" ++ metric
                , label = Texts.limitLabel locale metric
                , value = Dict.get metric model.limits |> Maybe.withDefault ""
                , onInput = LimitInput metric
                , hint = Nothing
                }
    in
    Card.view [ Card.title (Texts.detailsTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            ([ textField context { id = "planedit-name", label = Texts.name locale, value = model.name, onInput = NameInput, hint = Nothing }
             , textField context { id = "planedit-description", label = Texts.description locale, value = model.description, onInput = DescriptionInput, hint = Nothing }
             ]
                ++ List.map (.metric >> limit) plan.limits
                ++ [ Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.primary, Button.id "planedit-save-details", Button.loading model.busy, Button.onClick SaveDetails, Button.settings context.settings ] (Texts.saveDetails locale)
                        , Button.view [ Button.secondary, Button.id "planedit-archive", Button.onClick Archive, Button.settings context.settings ] (Texts.archive locale)
                        ]
                   ]
            )
        ]


stragglers : Plan -> List ( Int, Int )
stragglers plan =
    let
        newest =
            List.maximum (List.map .version plan.history) |> Maybe.withDefault 0
    in
    plan.history
        |> List.filter (\v -> v.version /= newest && v.subscriptions > 0)
        |> List.map (\v -> ( v.version, v.subscriptions ))


stayCard : Context -> Plan -> Html Msg
stayCard context plan =
    let
        locale =
            Settings.locale context.settings

        lines =
            stragglers plan
    in
    Card.view [ Card.title (Texts.moveButton locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.div [ Attr.id "planedit-stay" ]
                (if List.isEmpty lines then
                    [ Text.paragraph (Texts.noStragglers locale) ]

                 else
                    List.map (\( version, n ) -> Html.p [] [ Html.text (Texts.stayOn locale n version) ]) lines
                )
            , if List.isEmpty lines then
                Html.text ""

              else
                Button.view [ Button.secondary, Button.id "planedit-move", Button.onClick AskMove, Button.settings context.settings ] (Texts.moveButton locale)
            ]
        ]


priceRows : Context -> Model -> Html Msg
priceRows context model =
    let
        locale =
            Settings.locale context.settings

        cell currency field label =
            textField context
                { id = "planedit-price-" ++ currency ++ "-" ++ field
                , label = currency ++ ": " ++ label
                , value = Dict.get (priceKey currency field) model.prices |> Maybe.withDefault ""
                , onInput = PriceInput (priceKey currency field)
                , hint = Nothing
                }
    in
    Layout.stack [ Layout.gap 2 ]
        (List.map
            (\currency ->
                Layout.row [ Layout.gap 2, Layout.alignEnd ]
                    [ cell currency "monthly" (Texts.monthly locale)
                    , cell currency "annual" (Texts.annual locale)
                    , cell currency "seat" (Texts.seat locale)
                    ]
            )
            currencies
        )


tierRows : Context -> Model -> Html Msg
tierRows context model =
    let
        locale =
            Settings.locale context.settings

        rows =
            Dict.get (tierKey model) model.tiers |> Maybe.withDefault []

        row index r =
            Layout.row [ Layout.gap 2, Layout.alignEnd ]
                [ textField context
                    { id = "planedit-tier-upto-" ++ String.fromInt (index + 1)
                    , label = Texts.tierUpTo locale (index + 1)
                    , value = r.upTo
                    , onInput = UpToInput index
                    , hint = Just (Texts.openEnded locale)
                    }
                , textField context
                    { id = "planedit-tier-unit-" ++ String.fromInt (index + 1)
                    , label = Texts.tierUnit locale (index + 1)
                    , value = r.unit
                    , onInput = UnitInput index
                    , hint = Nothing
                    }
                , Button.view [ Button.secondary, Button.id ("planedit-tier-remove-" ++ String.fromInt (index + 1)), Button.onClick (RemoveTier index), Button.settings context.settings ] (Texts.removeTier locale (index + 1))
                ]
    in
    Layout.stack [ Layout.gap 2 ]
        ([ Layout.row [ Layout.gap 2 ]
            [ Select.view MetricMsg
                [ Select.options (List.map (\m -> Select.option m (Texts.limitLabel locale m)) metrics)
                , Select.label (Texts.tierMetric locale)
                , Select.settings context.settings
                ]
                model.tierMetric
            , Select.view CurrencyMsg
                [ Select.options (List.map (\c -> Select.option c c) currencies)
                , Select.label (Texts.tierCurrency locale)
                , Select.settings context.settings
                ]
                model.tierCurrency
            ]
         ]
            ++ List.indexedMap row rows
            ++ [ Layout.row [ Layout.gap 2 ] [ Button.view [ Button.secondary, Button.id "planedit-tier-add", Button.onClick AddTier, Button.settings context.settings ] (Texts.addTier locale) ] ]
        )


versionCard : Context -> Model -> Html Msg
versionCard context model =
    let
        locale =
            Settings.locale context.settings
    in
    Card.view [ Card.title (Texts.versionTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (Texts.versionIntro locale)
            , textField context { id = "planedit-effective", label = Texts.effective locale, value = model.effective, onInput = EffectiveInput, hint = Just (Texts.effectiveHint locale) }
            , priceRows context model
            , Html.h3 [] [ Html.text (Texts.tiersTitle locale) ]
            , tierRows context model
            , Button.view [ Button.primary, Button.id "planedit-add-version", Button.loading model.busy, Button.onClick SaveVersion, Button.settings context.settings ] (Texts.addVersion locale)
            ]
        ]


compareCard : Context -> Model -> Plan -> Html Msg
compareCard context model plan =
    let
        locale =
            Settings.locale context.settings

        options =
            List.map (\v -> Select.option v.version (Texts.versionWord locale v.version v.effectiveFrom)) plan.history

        chosen =
            List.filterMap Select.value [ model.cmpA, model.cmpB ]
                |> List.filterMap (\n -> List.filter (\v -> v.version == n) plan.history |> List.head)

        priceOf currency v =
            List.filter (\p -> p.currency == currency) v.prices
                |> List.head
                |> Maybe.map (\p -> money locale currency p.monthlyMinor)
                |> Maybe.withDefault "-"
    in
    Card.view [ Card.title (Texts.compareTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 2 ]
                [ Select.view CmpAMsg [ Select.options options, Select.label (Texts.compareA locale), Select.settings context.settings ] model.cmpA
                , Select.view CmpBMsg [ Select.options options, Select.label (Texts.compareB locale), Select.settings context.settings ] model.cmpB
                ]
            , Compare.view [ Compare.settings context.settings, Compare.id "planedit-compare" ]
                { ariaLabel = Texts.compareTitle locale
                , ids = Ids.int
                , id = .version
                , header = \v -> Html.text (Texts.versionWord locale v.version v.effectiveFrom)
                , fields = List.map (\c -> Compare.text (c ++ ": " ++ Texts.monthly locale) (priceOf c)) currencies
                }
                chosen
            ]
        ]


cards : Context -> Model -> Plan -> List (Html Msg)
cards context model plan =
    [ case model.problem of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "planedit-problem", Alert.settings context.settings ] text

        Nothing ->
            Html.text ""
    , detailsCard context model plan
    , stayCard context plan
    , versionCard context model
    , compareCard context model plan
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings
    in
    { header =
        Ui.pageHeader
            { title = Remote.toMaybe model.plan |> Maybe.map .name |> Maybe.withDefault (Texts.editTitle locale)
            , subtitle = Texts.intro locale
            , actions = [ Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Plans)), Button.settings context.settings ] (BillingTexts.plansTitle locale) ]
            }
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings context.settings ] model.plan (cards context model))
    }


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        locale =
            Settings.locale context.settings

        key =
            Remote.toMaybe model.plan |> Maybe.map .key |> Maybe.withDefault ""
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Texts.moveMessage locale)
        , ConfirmDialog.confirmLabel (Texts.moveButton locale)
        , ConfirmDialog.typeToConfirm key
        , ConfirmDialog.onConfirm ConfirmMove
        , ConfirmDialog.onCancel CancelMove
        , ConfirmDialog.settings context.settings
        ]
        model.confirm
        (Texts.moveQuestion locale)
    ]
