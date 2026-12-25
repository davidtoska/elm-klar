module Page.PlanEdit exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| Plan editor (screen 45, E5). The details and limits of a plan are saved in place; a price change
is a new version with an effective date: prices in every currency and the usage tiers, which the
server never writes over an older version. Subscriptions keep the version they were priced on
until "Move" (typed confirmation) puts them on the newest one; `Compare` sets two versions side by
side.

The version is a `Form` (`Page.PlanEdit.Version`); the tiers beside it are kept per metric and currency.

-}

import Api
import Api.PlanWrite exposing (TierRow, currencies, detailsBody, metrics, money, tiersOk, versionBody)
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
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.PlanEdit.Version as Version
import Route
import Ui


type Kind
    = Details
    | Archiving


type alias Model =
    { id : Int
    , plan : Remote Plan
    , name : String
    , description : String
    , limits : Dict String String
    , version : Form.State ()
    , tiers : Dict String (List TierRow)
    , tierMetric : Select.State String
    , tierCurrency : Select.State String
    , cmpA : Select.State Int
    , cmpB : Select.State Int
    , confirm : ConfirmDialog.State
    , keys : Api.Keys
    , busy : Bool
    , problem : Maybe String
    , tierProblem : Bool
    }


type Msg
    = Got Int (Result Api.Failure Plan)
    | Retry
    | NameInput String
    | DescriptionInput String
    | LimitInput String String
    | VersionMsg Form.Msg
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
    | Added Submission.Ticket (Result Api.Failure Plan)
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
    , version = Form.init (Version.versionForm Klar.Locale.default)
    , tiers = Dict.empty
    , tierMetric = Select.init "planedit-tier-metric" |> Select.setValue (Just "api_calls")
    , tierCurrency = Select.init "planedit-tier-currency" |> Select.setValue (Just "NOK")
    , cmpA = Select.init "planedit-cmp-a"
    , cmpB = Select.init "planedit-cmp-b"
    , confirm = ConfirmDialog.init "planedit-move-dialog"
    , keys = Api.initKeys
    , busy = False
    , problem = Nothing
    , tierProblem = False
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
    ( { init | id = id, plan = Remote.refresh Remote.NotAsked, keys = Api.initKeys, tierMetric = model.tierMetric, tierCurrency = model.tierCurrency }
    , fetch context id
    , []
    )


{-| The name, the description and the limits as the server has them.
-}
loadDetails : Plan -> Model -> Model
loadDetails plan model =
    { model | name = plan.name, description = plan.description, limits = limitTexts plan }


limitTexts : Plan -> Dict String String
limitTexts plan =
    List.map (\l -> ( l.metric, String.fromInt l.included )) plan.limits |> Dict.fromList


{-| The new version starts as a copy of the version in effect.
-}
loadVersion : Locale -> Plan -> Model -> Model
loadVersion locale plan model =
    { model
        | version =
            Form.init (Version.versionForm locale)
                |> Version.fill locale { effective = Nothing, prices = List.concatMap (\code -> List.filter (\p -> p.currency == code) plan.prices) currencies |> List.filterMap priceRow }
                |> Form.markClean
        , tiers = tierTexts plan
        , tierProblem = False
    }


priceRow : Plans.Price -> Maybe Version.Price
priceRow p =
    Money.currency p.currency
        |> Maybe.andThen
            (\currency ->
                Maybe.map3 (Version.Price p.currency)
                    (Money.fromMinor currency p.monthlyMinor)
                    (Money.fromMinor currency p.annualMinor)
                    (Money.fromMinor currency p.seatMinor)
            )


tierTexts : Plan -> Dict String (List TierRow)
tierTexts plan =
    let
        add t =
            Dict.update (t.metric ++ "/" ++ t.currency)
                (\old -> Just (Maybe.withDefault [] old ++ [ { upTo = Maybe.map String.fromInt t.upTo |> Maybe.withDefault "", unit = Plans.unitPriceText t.unitMicro } ]))
    in
    List.foldl add Dict.empty plan.tiers


{-| The plan as the server has it now, with the two versions to compare.
-}
hold : Plan -> Model -> Model
hold plan model =
    let
        versions =
            List.map .version plan.history

        newest =
            List.maximum versions

        before =
            List.filter (\v -> Just v /= newest) versions |> List.maximum
    in
    { model
        | plan = Remote.Loaded plan
        , cmpA = Select.setValue (Maybe.map Just before |> Maybe.withDefault newest) model.cmpA
        , cmpB = Select.setValue newest model.cmpB
    }


detailsDirty : Model -> Bool
detailsDirty model =
    case Remote.toMaybe model.plan of
        Just plan ->
            model.name /= plan.name || model.description /= plan.description || model.limits /= limitTexts plan

        Nothing ->
            False


versionDirty : Model -> Bool
versionDirty model =
    case Remote.toMaybe model.plan of
        Just plan ->
            Form.isDirty model.version || model.tiers /= tierTexts plan

        Nothing ->
            False


isDirty : Model -> Bool
isDirty model =
    detailsDirty model || versionDirty model


discard : Model -> Model
discard _ =
    init



-- SENDING


send : Context -> Model -> String -> String -> Encode.Value -> Decode.Decoder a -> (Result Api.Failure a -> Msg) -> ( Model, Cmd Msg )
send context model method path payload decoder toMsg =
    let
        ( key, keys ) =
            Api.takeKey context.keySeed model.keys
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
        [ FocusOn "planedit-problem" ]



-- UPDATE


{-| The plan arrived: a part the person is editing keeps the text.
-}
arrived : Locale -> Plan -> Model -> Model
arrived locale plan model =
    let
        part dirty change next =
            if dirty then
                next

            else
                change next
    in
    hold plan model
        |> part (detailsDirty model) (loadDetails plan)
        |> part (versionDirty model) (loadVersion locale plan)
        |> (\next -> { next | busy = False, problem = Nothing })


{-| The plan a 409 answer carries.
-}
current : Api.Failure -> Maybe Plan
current failure =
    if failure.status == 409 then
        failure.current |> Maybe.andThen (Decode.decodeValue Plans.decoder >> Result.toMaybe)

    else
        Nothing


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
                        plain (arrived locale plan model)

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

        VersionMsg inner ->
            Form.update (Version.versionForm locale) inner model.version
                |> (\( next, cmd ) -> ( { model | version = next }, Cmd.map VersionMsg cmd, [] ))

        UpToInput index text ->
            tierEdit (rowAt index (\row -> { row | upTo = text }))

        UnitInput index text ->
            tierEdit (rowAt index (\row -> { row | unit = text }))

        AddTier ->
            plain { model | tiers = Dict.update (tierKey model) (\old -> Just (Maybe.withDefault [] old ++ [ { upTo = "", unit = "0" } ])) model.tiers }

        RemoveTier index ->
            -- the pressed button goes, and would take the focus with it
            ( { model | tiers = Dict.update (tierKey model) (Maybe.map (\rows -> List.take index rows ++ List.drop (index + 1) rows)) model.tiers }, Cmd.none, [ FocusOn "planedit-tier-add" ] )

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
                            ( { model | problem = Just (Texts.badNumbers locale) }, Cmd.none, [ FocusOn "planedit-problem" ] )

                Nothing ->
                    plain model

        SaveVersion ->
            if not (tiersOk model.tiers) then
                plain { model | tierProblem = True }

            else
                let
                    attempt =
                        Form.submit locale (Version.versionForm locale) model.version

                    tried =
                        { model | version = attempt.state, tierProblem = False }
                in
                case ( Remote.toMaybe model.plan, attempt.request ) of
                    ( Just plan, Just r ) ->
                        send context tried "POST" (planPath model "/prices") (versionBody plan r.values model.tiers) Plans.decoder (Added r.ticket)
                            |> (\( next, cmd ) -> ( next, Cmd.batch [ Cmd.map VersionMsg attempt.cmd, cmd ], [] ))

                    _ ->
                        ( tried, Cmd.map VersionMsg attempt.cmd, [] )

        Added ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.versionAdded locale) result |> Result.mapError Api.toSubmission) (Version.versionForm locale) model.version

                settled =
                    { model | keys = Api.settleKey result model.keys, busy = False, version = form }
            in
            case result of
                Ok plan ->
                    ( hold plan settled |> loadVersion locale plan, Cmd.map VersionMsg cmd, [ Notify Theme.Success (Texts.versionAdded locale) ] )

                Err failure ->
                    -- a plan someone else changed: the draft stays, the next try carries the newer version
                    ( current failure |> Maybe.map (\plan -> hold plan settled) |> Maybe.withDefault settled, Cmd.map VersionMsg cmd, ended failure )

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
                    ( hold plan settled |> loadDetails plan
                    , Cmd.none
                    , [ Notify Theme.Success
                            (case kind of
                                Details ->
                                    Texts.saved locale

                                Archiving ->
                                    Texts.archived locale
                            )
                      ]
                    )

                Err failure ->
                    ( current failure
                        |> Maybe.map (\plan -> hold plan settled |> loadDetails plan)
                        |> Maybe.withDefault settled
                        |> (\next -> { next | problem = Just (failureText failure) })
                    , Cmd.none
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


textField : Context -> { id : String, label : String, value : String, onInput : String -> Msg, placeholder : Maybe String } -> Html Msg
textField context f =
    TextInput.view
        ([ TextInput.id f.id
         , TextInput.label f.label
         , TextInput.value f.value
         , TextInput.onInput f.onInput
         , TextInput.settings context.settings
         ]
            ++ (case f.placeholder of
                    Just text ->
                        [ TextInput.placeholder text ]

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
                , placeholder = Nothing
                }
    in
    Card.view [ Card.title (Texts.detailsTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            ([ textField context { id = "planedit-name", label = Texts.name locale, value = model.name, onInput = NameInput, placeholder = Nothing }
             , textField context { id = "planedit-description", label = Texts.description locale, value = model.description, onInput = DescriptionInput, placeholder = Nothing }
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
        |> List.filter (\v -> v.version /= newest && Maybe.withDefault 0 v.subscriptions > 0)
        |> List.map (\v -> ( v.version, Maybe.withDefault 0 v.subscriptions ))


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
                    , placeholder = Just (Texts.openEnded locale)
                    }
                , textField context
                    { id = "planedit-tier-unit-" ++ String.fromInt (index + 1)
                    , label = Texts.tierUnit locale (index + 1)
                    , value = r.unit
                    , onInput = UnitInput index
                    , placeholder = Nothing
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

        v =
            Form.bind locale VersionMsg (Version.versionForm locale) model.version
    in
    Card.view [ Card.title (Texts.versionTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.paragraph (Texts.versionIntro locale)
            , FormLayout.view [ FormLayout.id "planedit-version", FormLayout.onSubmit SaveVersion, FormLayout.settings context.settings ]
                [ Form.summary v
                , Layout.row [] [ Form.datePicker v (Form.fields (Version.versionForm locale)).effective [ DatePicker.settings context.settings ] ]
                , Version.pricesView context.settings locale VersionMsg model.version
                , Text.headingAt 3 (Texts.tiersTitle locale)
                , tierRows context model
                , if model.tierProblem then
                    Alert.view [ Alert.tone Theme.Danger, Alert.id "planedit-tier-problem", Alert.settings context.settings ] (Texts.badTiers locale)

                  else
                    Html.text ""
                , FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry SaveVersion, FormLayout.settings context.settings ] (Form.submission model.version)
                    , Button.view [ Button.primary, Button.submit, Button.id "planedit-add-version", Button.loading model.busy, Button.settings context.settings ] (Texts.addVersion locale)
                    ]
                ]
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
