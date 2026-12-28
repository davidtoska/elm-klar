module Page.PlanEdit exposing (Model, Msg, discard, enter, init, isDirty, overlays, update, view)

{-| Plan editor (screen 45, E5). The details and limits of a plan are saved in place; a price change
is a new version with an effective date: prices in every currency and the usage tiers, which the
server never writes over an older version. Subscriptions keep the version they were priced on
until "Move" (typed confirmation) puts them on the newest one; `Compare` sets two versions side by
side.

The version is a `Form` (`Page.PlanEdit.Version`); the tiers beside it are kept per metric and currency.

-}

import Api
import Api.PlanWrite as PlanWrite exposing (TierRow, currencies, detailsBody, versionBody)
import Api.Plans as Plans exposing (Plan)
import Conflict
import Context exposing (Context, Out(..))
import Copy.Billing as BillingTexts
import Copy.PlanEdit as Texts
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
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
import Page.PlanEdit.Comparison as Comparison
import Page.PlanEdit.Details as Details
import Page.PlanEdit.Stay as Stay
import Page.PlanEdit.Tiers as Tiers
import Page.PlanEdit.Version as Version
import Route
import Transport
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
    , conflict : Conflict.State Plan
    , written : Locale
    , version : Form.State ()
    , tiers : Dict String (List TierRow)
    , tierMetric : Select.State String
    , tierCurrency : Select.State String
    , cmpA : Select.State Int
    , cmpB : Select.State Int
    , onlyDifferences : Bool
    , confirm : ConfirmDialog.State
    , keys : KlarApi.Keys
    , busy : Bool
    , problem : Maybe String
    , errors : Dict String String
    , tierProblem : Bool
    }


type Msg
    = Got Int (Result Remote.Problem Plan)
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
    | OnlyDifferences Bool
    | ConflictMsg Conflict.Msg
    | SaveDetails
    | SaveVersion
    | Archive
    | Written Kind (KlarApi.Reply Plan)
    | Added Submission.Ticket (KlarApi.Reply Plan)
    | AskMove
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmMove
    | CancelMove
    | Moved (KlarApi.Reply Int)


init : Model
init =
    { id = 0
    , plan = Remote.NotAsked
    , name = ""
    , description = ""
    , limits = Dict.empty
    , conflict = Conflict.init "planedit-conflict"
    , written = Klar.Locale.default
    , version = Form.init (Version.versionForm Klar.Locale.default)
    , tiers = Dict.empty
    , tierMetric = Select.init "planedit-tier-metric" |> Select.setValue (Just "api_calls")
    , tierCurrency = Select.init "planedit-tier-currency" |> Select.setValue (Just "NOK")
    , cmpA = Select.init "planedit-cmp-a"
    , cmpB = Select.init "planedit-cmp-b"
    , onlyDifferences = False
    , confirm = ConfirmDialog.init "planedit-move-dialog"
    , keys = KlarApi.keys ""
    , busy = False
    , problem = Nothing
    , errors = Dict.empty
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
    Transport.send (Settings.locale context.settings) (KlarApi.get ("/api/plans/" ++ String.fromInt id) Plans.decoder) (Got id)


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    ( { init | id = id, written = Settings.locale context.settings, plan = Remote.refresh Remote.NotAsked, keys = KlarApi.keys "", tierMetric = model.tierMetric, tierCurrency = model.tierCurrency }
    , fetch context id
    , []
    )


{-| The name, the description and the limits as the server has them.
-}
loadDetails : Plan -> Model -> Model
loadDetails plan model =
    writeDetails (Details.ofPlan model.written plan) model


writeDetails : Details.Draft -> Model -> Model
writeDetails draft model =
    { model | name = draft.name, description = draft.description, limits = draft.limits, errors = Dict.empty }


{-| The numbers that are written as text follow the language of the screen, and what is typed goes with them.
-}
inLanguage : Locale -> Model -> Model
inLanguage locale model =
    if locale == model.written then
        model

    else
        let
            count =
                PlanWrite.rewrite model.written locale 0 PlanWrite.countText

            unit =
                PlanWrite.rewrite model.written locale 6 PlanWrite.unitText
        in
        { model
            | written = locale
            , limits = Dict.map (\_ -> count) model.limits
            , tiers = Dict.map (\_ -> List.map (\row -> { upTo = count row.upTo, unit = unit row.unit })) model.tiers
        }


subject : Locale -> Plan -> Conflict.Subject Plan Details.Draft
subject locale plan =
    Details.subject locale (List.map .metric plan.limits)


detailsDraft : Model -> Details.Draft
detailsDraft model =
    { name = model.name, description = model.description, limits = model.limits }


{-| The new version starts as a copy of the version in effect.
-}
loadVersion : Locale -> Plan -> Model -> Model
loadVersion locale plan model =
    { model
        | version =
            Form.init (Version.versionForm locale)
                |> Version.fill locale { effective = Nothing, prices = List.concatMap (\code -> List.filter (\p -> p.currency == code) plan.prices) currencies |> List.filterMap priceRow }
                |> Form.markClean
        , tiers = PlanWrite.tierTexts locale plan.tiers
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
            detailsDraft model /= Details.ofPlan model.written plan

        Nothing ->
            False


versionDirty : Model -> Bool
versionDirty model =
    case Remote.toMaybe model.plan of
        Just plan ->
            Form.isDirty model.version || model.tiers /= PlanWrite.tierTexts model.written plan.tiers

        Nothing ->
            False


isDirty : Model -> Bool
isDirty model =
    detailsDirty model || versionDirty model


discard : Model -> Model
discard _ =
    init



-- SENDING


send : Context -> Model -> String -> String -> Encode.Value -> Decode.Decoder a -> (KlarApi.Reply a -> Msg) -> ( Model, Cmd Msg )
send context model method path payload decoder toMsg =
    Context.write context { method = method, url = path, body = Just payload } decoder model.keys
        |> sending context model toMsg


sending : Context -> Model -> (KlarApi.Reply a -> Msg) -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply a) ) -> ( Model, Cmd Msg )
sending context model toMsg ( keys, request ) =
    ( { model | keys = keys, busy = True, problem = Nothing }, Transport.send (Settings.locale context.settings) request toMsg )


planPath : Model -> String -> String
planPath model tail =
    "/api/plans/" ++ String.fromInt model.id ++ tail


ended : Remote.Problem -> List Out
ended failure =
    if KlarApi.sessionEnded failure then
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
    newer (Texts.changedMeanwhile locale) plan model
        |> part (versionDirty model) (loadVersion locale plan)
        |> (\next -> { next | busy = False, problem = Nothing })


{-| A plan that may be newer than the one the details were written against. Details nobody has touched follow it. Those that are written
stay, and when someone else changed them too the two are set side by side.
-}
newer : String -> Plan -> Model -> Model
newer message plan model =
    let
        held =
            hold plan model
    in
    case ( detailsDirty model, Remote.toMaybe model.plan ) of
        ( True, Just before ) ->
            if Conflict.nothingNew (subject model.written plan) before plan then
                held

            else
                { held | conflict = Conflict.open before plan message model.conflict }

        _ ->
            loadDetails plan held


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg shown =
    let
        locale =
            Settings.locale context.settings

        model =
            inLanguage locale shown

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
                        ( { model | plan = Remote.settle model.plan (Err failure) }, Cmd.none, ended failure )

        Retry ->
            ( { model | plan = Remote.refresh model.plan }, fetch context model.id, [] )

        NameInput text ->
            plain { model | name = text, errors = Dict.remove "name" model.errors }

        DescriptionInput text ->
            plain { model | description = text, errors = Dict.remove "description" model.errors }

        LimitInput metric text ->
            plain { model | limits = Dict.insert metric text model.limits, errors = Dict.remove ("limit-" ++ metric) model.errors }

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

        OnlyDifferences on ->
            plain { model | onlyDifferences = on }

        ConflictMsg inner ->
            case Remote.toMaybe model.plan |> Maybe.map (\plan -> Conflict.update (subject locale plan) (detailsDraft model) inner model.conflict) of
                Just ( conflict, cmd, Just ( _, draft ) ) ->
                    ( writeDetails draft { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [ FocusOn "planedit-save-details" ] )

                Just ( conflict, cmd, Nothing ) ->
                    ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd, [] )

                Nothing ->
                    plain model

        SaveDetails ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    case ( PlanWrite.badLimits locale (List.map .metric plan.limits) model.limits, PlanWrite.readLimits locale plan model.limits ) of
                        ( [], Just limits ) ->
                            send context model "PUT" (planPath model "") (detailsBody plan model limits) Plans.decoder (Written Details)
                                |> (\( next, cmd ) -> ( next, cmd, [] ))

                        ( bad, _ ) ->
                            ( { model | problem = Nothing, errors = Dict.fromList (List.map (\metric -> ( "limit-" ++ metric, Texts.badLimit locale )) bad) }
                            , Cmd.none
                            , List.take 1 bad |> List.map (\metric -> FocusOn ("planedit-limit-" ++ metric))
                            )

                Nothing ->
                    plain model

        SaveVersion ->
            case PlanWrite.readTiers locale model.tiers of
                Nothing ->
                    ( { model | tierProblem = True }, Cmd.none, [ FocusOn "planedit-tier-problem" ] )

                Just tiers ->
                    let
                        attempt =
                            Form.submit locale (Version.versionForm locale) model.version

                        tried =
                            { model | version = attempt.state, tierProblem = False }
                    in
                    case ( Remote.toMaybe model.plan, attempt.request ) of
                        ( Just plan, Just r ) ->
                            send context tried "POST" (planPath model "/prices") (versionBody plan r.values tiers) Plans.decoder (Added r.ticket)
                                |> (\( next, cmd ) -> ( next, Cmd.batch [ Cmd.map VersionMsg attempt.cmd, cmd ], [] ))

                        _ ->
                            ( tried, Cmd.map VersionMsg attempt.cmd, [] )

        Added ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( form, cmd ) =
                    Form.finish ticket (Result.map (\_ -> Texts.versionAdded locale) result |> Result.mapError Api.toSubmission) (Version.versionForm locale) model.version

                settled =
                    { model | keys = keys, busy = False, version = form }
            in
            case result of
                Ok plan ->
                    ( newer (Texts.changedMeanwhile locale) plan settled |> loadVersion locale plan, Cmd.map VersionMsg cmd, [ Notify Theme.Success (Texts.versionAdded locale) ] )

                Err failure ->
                    -- a plan someone else changed: the draft stays, the next try carries the newer version
                    ( Api.changedMeanwhile Plans.decoder failure |> Maybe.map (\plan -> newer (Api.message locale failure) plan settled) |> Maybe.withDefault settled, Cmd.map VersionMsg cmd, ended failure )

        Archive ->
            send context model "POST" (planPath model "/archive") (Encode.object []) Plans.decoder (Written Archiving)
                |> (\( next, cmd ) -> ( next, cmd, [] ))

        Written kind reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }
            in
            case result of
                Ok plan ->
                    ( case kind of
                        Details ->
                            hold plan { settled | conflict = Conflict.close settled.conflict } |> loadDetails plan

                        Archiving ->
                            newer (Texts.changedMeanwhile locale) plan settled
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
                    case Api.changedMeanwhile Plans.decoder failure of
                        Just plan ->
                            let
                                next =
                                    newer (Api.message locale failure) plan settled
                            in
                            if Conflict.isOpen next.conflict then
                                ( next, Cmd.none, [ FocusOn "planedit-conflict" ] )

                            else
                                -- the other change was not to the details
                                update context SaveDetails next

                        Nothing ->
                            let
                                refused =
                                    KlarApi.fields failure
                            in
                            case List.filter (\key -> Dict.member key refused) [ "name", "description" ] of
                                first :: _ ->
                                    ( { settled | errors = refused }, Cmd.none, [ FocusOn ("planedit-" ++ first) ] )

                                [] ->
                                    ( { settled | problem = Just (Api.message locale failure) }, Cmd.none, ended failure )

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
                    -- to the newest prices, whichever they are now: a second time it moves what is left
                    Context.writeAnew context
                        { method = "POST", url = planPath model "/move-subscriptions", body = Just (Encode.object [ ( "confirm", Encode.string plan.key ) ]) }
                        (Decode.field "moved" Decode.int)
                        model.keys
                        |> sending context { model | confirm = ConfirmDialog.setBusy model.confirm } Moved
                        |> (\( next, cmd ) -> ( next, cmd, [] ))

                Nothing ->
                    plain model

        Moved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, busy = False }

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
                    ( { settled | confirm = ConfirmDialog.clearFailure settled.confirm, problem = Just (Api.message locale failure) }, Cmd.none, ended failure )



-- VIEW


{-| One of the details: its key names the control and its error.
-}
textField : Context -> Model -> { key : String, label : String, value : String, onInput : String -> Msg } -> Html Msg
textField context model f =
    TextInput.view
        [ TextInput.id ("planedit-" ++ f.key)
        , TextInput.label f.label
        , TextInput.errorMaybe (Dict.get f.key model.errors)
        , TextInput.value f.value
        , TextInput.onInput f.onInput
        , TextInput.settings context.settings
        ]


detailsCard : Context -> Model -> Plan -> Html Msg
detailsCard context model plan =
    let
        locale =
            Settings.locale context.settings

        limit metric =
            textField context
                model
                { key = "limit-" ++ metric
                , label = Texts.limitLabel locale metric
                , value = Dict.get metric model.limits |> Maybe.withDefault ""
                , onInput = LimitInput metric
                }
    in
    Card.view [ Card.title (Texts.detailsTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            (Conflict.view context.settings ConflictMsg (subject locale plan) (detailsDraft model) model.conflict
                ++ [ textField context model { key = "name", label = Texts.name locale, value = model.name, onInput = NameInput }
                   , textField context model { key = "description", label = Texts.description locale, value = model.description, onInput = DescriptionInput }
                   ]
                ++ List.map (.metric >> limit) plan.limits
                ++ [ Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.primary, Button.id "planedit-save-details", Button.loading model.busy, Button.onClick SaveDetails, Button.settings context.settings ] (Texts.saveDetails locale)
                        , Button.view [ Button.secondary, Button.id "planedit-archive", Button.onClick Archive, Button.settings context.settings ] (Texts.archive locale)
                        ]
                   ]
            )
        ]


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
                , Tiers.view context.settings
                    { metric = model.tierMetric
                    , currency = model.tierCurrency
                    , onMetric = MetricMsg
                    , onCurrency = CurrencyMsg
                    , onUpTo = UpToInput
                    , onUnit = UnitInput
                    , onRemove = RemoveTier
                    , onAdd = AddTier
                    }
                    (Dict.get (tierKey model) model.tiers |> Maybe.withDefault [])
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
    in
    Card.view [ Card.title (Texts.compareTitle locale) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 2 ]
                [ Select.view CmpAMsg [ Select.options options, Select.label (Texts.compareA locale), Select.settings context.settings ] model.cmpA
                , Select.view CmpBMsg [ Select.options options, Select.label (Texts.compareB locale), Select.settings context.settings ] model.cmpB
                ]
            , Comparison.view context.settings { onlyDifferences = model.onlyDifferences, onOnlyDifferences = OnlyDifferences } chosen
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
    , Stay.view context.settings AskMove plan
    , versionCard context model
    , compareCard context model plan
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context shown =
    let
        locale =
            Settings.locale context.settings

        model =
            inLanguage locale shown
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
