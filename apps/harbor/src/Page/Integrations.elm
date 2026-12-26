module Page.Integrations exposing (Model, Msg, Out(..), enter, init, isDirty, leavePage, overlays, update, view)

{-| Screen 51 (H32): the outbox as a server list whose rows open the message, and the limits of the
invoice matching. Both belong to the administrator. The list's own page in the address is
`#/{org}/outbox`; the message's record page has the decision "Deliver simulated message".
-}

import Api exposing (Failure)
import Api.Policies as Policies exposing (Limits, Message)
import Context exposing (Context)
import Copy.Policies as T
import Copy.Sales
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Toast as Toast
import Narrowed
import Route
import Url.Builder


type alias Model =
    { list : ServerList.State String Message
    , asked : Bool
    , drawer : Drawer.State
    , open : Maybe Message
    , content : Remote (List { label : String, value : String })
    , limits : Remote Limits
    , form : Form
    , busy : Bool
    , sequence : Int
    , toast : Toast.State Msg
    }


type alias Form =
    { percent : NumberInput.State, amount : MoneyInput.State, freight : MoneyInput.State, errors : Dict String String }


type Msg
    = ListMsg (ServerList.Msg Message)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Message))
    | SetState String
    | ClearFilters
    | OpenMessage Message
    | ContentCame String (Result Failure (List { label : String, value : String }))
    | RetryContent
    | DrawerMsg Drawer.Msg
    | LimitsCame (Result Failure Limits)
    | RetryLimits
    | PercentMsg NumberInput.Msg
    | AmountMsg MoneyInput.Msg
    | FreightMsg MoneyInput.Msg
    | SaveLimits
    | NoOp
    | LimitsSaved (Result Failure Limits)
    | ToastMsg Toast.Msg


type Out
    = Stay
    | Replace String
    | SignedOut Failure


init : Model
init =
    { list =
        (ServerList.init "outbox" []).state
            |> ServerList.setParamNames (Narrowed.names "outbox")
            |> ServerList.setDefaultSort [ ( Table.columnId "updated", Table.Descending ) ]
            |> .state
    , asked = False
    , drawer = Drawer.init "outbox-drawer"
    , open = Nothing
    , content = Remote.NotAsked
    , limits = Remote.NotAsked
    , form = emptyForm
    , busy = False
    , sequence = 0
    , toast = Toast.init "integrations-toast"
    }


emptyForm : Form
emptyForm =
    { percent = NumberInput.init "limit-percent", amount = MoneyInput.init "limit-amount" Money.nok, freight = MoneyInput.init "limit-freight" Money.nok, errors = Dict.empty }


fill : Limits -> Form
fill limits =
    { percent = NumberInput.setValue (Just (toFloat limits.percentBp / 100)) emptyForm.percent
    , amount = MoneyInput.setValue (Money.fromMinor Money.nok limits.amount) emptyForm.amount
    , freight = MoneyInput.setValue (Money.fromMinor Money.nok limits.freight) emptyForm.freight
    , errors = Dict.empty
    }


{-| The limits as typed; nothing while a field has no value.
-}
typed : Model -> Maybe Limits
typed model =
    Maybe.map3
        (\percent amount freight ->
            { percentBp = round (percent * 100), amount = Money.toMinor amount, freight = Money.toMinor freight, revision = Remote.toMaybe model.limits |> Maybe.map .revision |> Maybe.withDefault 0 }
        )
        (NumberInput.value model.form.percent)
        (MoneyInput.value model.form.amount)
        (MoneyInput.value model.form.freight)


leavePage : Model -> Model
leavePage model =
    { model | form = Remote.toMaybe model.limits |> Maybe.map fill |> Maybe.withDefault emptyForm }


isDirty : Model -> Bool
isDirty model =
    model.limits /= Remote.NotAsked && Remote.toMaybe model.limits /= Nothing && typed model /= Remote.toMaybe model.limits


{-| The page came up, its address changed, or the timer: limits being typed are left alone.
-}
enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
enter scope query model =
    let
        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, out ) =
            follow scope
                model
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    if model.asked || isDirty model then
        ( next, cmd, out )

    else
        ( { next | limits = Remote.refresh model.limits }, Cmd.batch [ cmd, getLimits scope ], out )


getLimits : (String -> String) -> Cmd Msg
getLimits scope =
    Api.get (scope "settings/matching") Policies.limitsDecoder LimitsCame


follow : (String -> String) -> Model -> ServerList.Step String Message -> ( Model, Cmd Msg, Out )
follow scope model step =
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath request)) Policies.messagesDecoder (Answered request)) step.requests
        )
    , if List.isEmpty step.requests then
        Stay

      else
        Replace (ServerList.toQueryString step.state)
    )


requestPath : ServerList.Request -> String
requestPath request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl "outbox" request.query

        own ->
            Api.listUrl "outbox" request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


leave : Failure -> Out
leave failure =
    if failure.status == 401 then
        SignedOut failure

    else
        Stay


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        ListMsg inner ->
            follow scope model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, SignedOut failure )

                    else
                        follow scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

                Ok answer ->
                    follow scope model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetState status ->
            follow scope model (ServerList.setParams [ ( "status", status ) ] model.list)

        ClearFilters ->
            follow scope model (ServerList.fromQueryString "" model.list)

        OpenMessage message ->
            Drawer.open "" model.drawer
                |> (\( drawer, cmd ) ->
                        ( { model | drawer = drawer, open = Just message, content = Remote.Loading }
                        , Cmd.batch [ Cmd.map DrawerMsg cmd, getContent scope message ]
                        , Stay
                        )
                   )

        ContentCame id result ->
            if Maybe.map .id model.open == Just id then
                case result of
                    Ok content ->
                        ( { model | content = Remote.Loaded content }, Cmd.none, Stay )

                    Err failure ->
                        ( { model | content = Remote.Failed (Api.failureProblem failure) }, Cmd.none, leave failure )

            else
                ( model, Cmd.none, Stay )

        RetryContent ->
            ( { model | content = Remote.Loading }, model.open |> Maybe.map (getContent scope) |> Maybe.withDefault Cmd.none, Stay )

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay ))

        LimitsCame result ->
            case result of
                Ok limits ->
                    ( { model
                        | limits = Remote.Loaded limits
                        , form =
                            if isDirty model then
                                model.form

                            else
                                fill limits
                      }
                    , Cmd.none
                    , Stay
                    )

                Err failure ->
                    ( { model | limits = Remote.settle model.limits (Err (Api.failureProblem failure)) }, Cmd.none, leave failure )

        RetryLimits ->
            ( { model | limits = Remote.Loading }, getLimits scope, Stay )

        PercentMsg inner ->
            NumberInput.update inner model.form.percent |> (\( state, cmd ) -> ( setForm (\f -> { f | percent = state }) model, Cmd.map PercentMsg cmd, Stay ))

        AmountMsg inner ->
            MoneyInput.update inner model.form.amount |> (\( state, cmd ) -> ( setForm (\f -> { f | amount = state }) model, Cmd.map AmountMsg cmd, Stay ))

        FreightMsg inner ->
            MoneyInput.update inner model.form.freight |> (\( state, cmd ) -> ( setForm (\f -> { f | freight = state }) model, Cmd.map FreightMsg cmd, Stay ))

        SaveLimits ->
            save ctx scope model

        NoOp ->
            ( model, Cmd.none, Stay )

        LimitsSaved result ->
            case result of
                Ok limits ->
                    let
                        ( toast, cmd ) =
                            Toast.push [ Toast.message (T.limitsSaved ctx.locale), Toast.tone Theme.Success, Toast.settings ctx.settings ] model.toast
                    in
                    ( { model | busy = False, limits = Remote.Loaded limits, form = fill limits, toast = toast }, Cmd.map ToastMsg cmd, Stay )

                Err failure ->
                    ( { model
                        | busy = False
                        , form =
                            if failure.status == 409 then
                                setErrors (Dict.singleton "" (T.limitsChanged ctx.locale)) model.form

                            else if Dict.isEmpty failure.fields then
                                setErrors (Dict.singleton "" (Api.message ctx.locale failure)) model.form

                            else
                                setErrors failure.fields model.form
                      }
                    , if failure.status == 409 then
                        getLimits scope

                      else
                        focusWrong (Dict.keys failure.fields)
                    , leave failure
                    )

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))


getContent : (String -> String) -> Message -> Cmd Msg
getContent scope message =
    Api.get (scope ("outbox/" ++ message.id)) Policies.messageDecoder (ContentCame message.id)


setForm : (Form -> Form) -> Model -> Model
setForm change model =
    { model | form = change model.form }


setErrors : Dict String String -> Form -> Form
setErrors errors form =
    { form | errors = errors }


save : Context -> (String -> String) -> Model -> ( Model, Cmd Msg, Out )
save ctx scope model =
    let
        form =
            model.form

        outside key valid =
            if valid then
                Nothing

            else
                Just ( key, T.numberError ctx.locale )

        errors =
            List.filterMap identity
                [ outside "pricePercentBp" (NumberInput.value form.percent |> Maybe.map (\p -> p >= 0 && p <= 10) |> Maybe.withDefault False)
                , outside "amountMinor" (MoneyInput.value form.amount /= Nothing && MoneyInput.isValid form.amount)
                , outside "freightMinor" (MoneyInput.value form.freight /= Nothing && MoneyInput.isValid form.freight)
                ]
    in
    case ( model.busy, errors, typed model ) of
        ( False, [], Just limits ) ->
            ( { model | busy = True, sequence = model.sequence + 1, form = setErrors Dict.empty form }
            , Policies.putLimits scope (ctx.keySeed ++ "-limits-" ++ String.fromInt model.sequence) limits LimitsSaved
            , Stay
            )

        ( False, _, _ ) ->
            ( { model | form = setErrors (Dict.fromList errors) form }, focusWrong (List.map Tuple.first errors), Stay )

        _ ->
            ( model, Cmd.none, Stay )


{-| The focus on the first limit with an error, in the order of the form.
-}
focusWrong : List String -> Cmd Msg
focusWrong wrong =
    [ ( "pricePercentBp", "limit-percent" ), ( "amountMinor", "limit-amount" ), ( "freightMinor", "limit-freight" ) ]
        |> List.filter (\( key, _ ) -> List.member key wrong)
        |> List.head
        |> Maybe.map (\( _, id ) -> Klar.focus id NoOp)
        |> Maybe.withDefault Cmd.none



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        toast =
            Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toast
    in
    -- The drawer is always in the list: the closed one is what remembers the row that gets the focus back.
    case model.open of
        Nothing ->
            [ Drawer.view DrawerMsg [ Drawer.settings ctx.settings ] model.drawer "" [], toast ]

        Just message ->
            [ Drawer.view DrawerMsg
                [ Drawer.settings ctx.settings
                , Drawer.subtitle (stateName ctx.locale message.status)
                , Drawer.footer
                    [ Button.view [ Button.secondary, Button.id "outbox-open-record", Button.href (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "outbox" message.id))), Button.settings ctx.settings ] (T.openRecord ctx.locale) ]
                ]
                model.drawer
                message.title
                (RemoteView.view [ RemoteView.id "outbox-message", RemoteView.onRetry RetryContent, RemoteView.settings ctx.settings ]
                    model.content
                    (\content ->
                        [ Card.view [ Card.id "outbox-content", Card.title (T.content ctx.locale) ]
                            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                (List.map (\fact -> DescriptionList.text fact.label (Date.Text.either ctx.settings fact.value)) content)
                            ]
                        ]
                    )
                )
            , toast
            ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view [ PageHeader.title (T.integrations locale), PageHeader.subtitle (T.integrationsIntro locale) ]
        , listView ctx model
        , Card.view [ Card.title (T.limits locale), Card.subtitle (T.limitsHint locale) ]
            (RemoteView.view [ RemoteView.id "limits", RemoteView.onRetry RetryLimits, RemoteView.settings ctx.settings ]
                model.limits
                (\_ -> [ limitsForm ctx model ])
            )
        ]


limitsForm : Context -> Model -> Html Msg
limitsForm ctx model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        error key =
            Dict.get key model.form.errors

        money toMsg label hint most key state =
            MoneyInput.view toMsg
                ([ MoneyInput.label (label locale)
                 , MoneyInput.hint (hint locale)
                 , MoneyInput.errorMaybe (error key)
                 , MoneyInput.settings settings
                 ]
                    ++ (Money.fromMinor Money.nok most |> Maybe.map (MoneyInput.max >> List.singleton) |> Maybe.withDefault [])
                )
                state
    in
    Layout.stack [ Layout.gap 4 ]
        [ case error "" of
            Just message ->
                Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] message

            Nothing ->
                Html.text ""
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ NumberInput.view PercentMsg
                [ NumberInput.label (T.percent locale)
                , NumberInput.hint (T.percentHint locale)
                , NumberInput.suffixText "%"
                , NumberInput.min 0
                , NumberInput.max 10
                , NumberInput.step 0.5
                , NumberInput.decimals 2
                , NumberInput.errorMaybe (error "pricePercentBp")
                , NumberInput.settings settings
                ]
                model.form.percent
            , money AmountMsg T.amount T.amountHint 1000000 "amountMinor" model.form.amount
            , money FreightMsg T.freight T.freightHint 5000000 "freightMinor" model.form.freight
            ]
        , Layout.row []
            [ Button.view [ Button.primary, Button.id "limits-save", Button.loading model.busy, Button.onClick SaveLimits, Button.settings settings ] (T.saveLimits locale) ]
        ]


listView : Context -> Model -> Html Msg
listView ctx model =
    let
        locale =
            ctx.locale

        status =
            ServerList.params model.list |> Dict.fromList |> Dict.get "status" |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 4 ]
        [ SegmentedControl.view
            [ SegmentedControl.id "outbox-state"
            , SegmentedControl.label (T.state locale)
            , SegmentedControl.options (SegmentedControl.option "" (T.anyState locale) :: List.map (\s -> SegmentedControl.option s (stateName locale s)) [ "queued", "acknowledged", "failed" ])
            , SegmentedControl.selected status
            , SegmentedControl.onChange SetState
            , SegmentedControl.settings ctx.settings
            ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (T.outbox locale)
            , Table.settings ctx.settings
            , Table.columns
                [ Table.text (Table.columnId "title") (T.message locale) .title [ Table.minWidth 260 ]
                , Table.status (Table.columnId "status") (T.state locale) (\m -> ( tone m.status, stateName locale m.status )) [ Table.width 150 ]
                , Table.text (Table.columnId "updated") (T.updated locale) (\m -> Date.posixFromIso m.updated |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault m.updated) [ Table.width 180 ]
                ]
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.onRowClick OpenMessage
            , Table.searchable
            , Table.searchPlaceholder (T.search locale)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "title", "status", "updated" ])
            , Table.emptyState
                [ EmptyState.title (T.noMessages locale)
                , EmptyState.description (T.noMessagesHint locale)
                , EmptyState.actions [ Button.view [ Button.secondary, Button.id "outbox-clear", Button.onClick ClearFilters, Button.settings ctx.settings ] (Copy.Sales.clearFilters locale) ]
                ]
            ]
            model.list
        ]


stateName : Locale -> String -> String
stateName locale status =
    case status of
        "queued" ->
            T.queued locale

        "acknowledged" ->
            T.acknowledged locale

        "failed" ->
            T.failed locale

        _ ->
            status


tone : String -> Theme.Tone
tone status =
    case status of
        "acknowledged" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        _ ->
            Theme.Info
