module Page.Recovery exposing (Env, Model, Msg, Out(..), enter, init, isDirty, leave, overlays, update, view)

{-| The recovery plan of an order with something missing (H41): the options side by side, two wrong
suggestions to reject, and the approvals of a proposed later day. Everything is worked out by the server.
-}

import Api
import Api.Allocation
import Api.Records exposing (Outcome)
import Api.Recovery as Recovery exposing (Line, Option, Plan)
import Context exposing (Context)
import Copy.Recovery as T
import Date.Text
import Dialog
import Html exposing (Html)
import Json.Encode as E
import Klar.AiReview as Review
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.Approval as Approval
import Route
import Url.Builder
import Wish exposing (Wish)


type alias Env =
    { scope : String -> String, record : String, locale : Locale, seed : String }


type alias Model =
    { plan : Remote Plan
    , line : Select.State String
    , review : Review.State
    , saving : Maybe String
    , problem : Maybe String
    , wish : Wish
    , change : Dialog.Model
    , proposed : String
    }


type Msg
    = Reply String (Result Remote.Problem Plan)
    | Again
    | LineMsg (Select.Msg String)
    | ReviewMsg Review.Msg
    | Decide (List (Review.Decision String))
    | Decided String (Result Remote.Problem Outcome)
    | Propose Line Option
    | ChangeMsg Dialog.Msg


type Out
    = Stay
    | SignedOut Remote.Problem



-- THE FORM OF A CHANGE


type alias Fields =
    { quantity : Form.Field (Maybe Float), due : Form.Field (Maybe Date), reason : Form.Field String }


type alias Values =
    { quantity : Float, due : Date, reason : String }


changeForm : Form.Form () Fields Values
changeForm =
    Spec.define "change" Fields Values
        |> Spec.with (Spec.number "Quantity" |> Spec.label T.quantity |> Spec.serverKey "quantity" |> Spec.whole |> Spec.range 1 1000000 |> Spec.required)
        |> Spec.with (Spec.date "Due" |> Spec.label T.newDay |> Spec.serverKey "due" |> Spec.required)
        |> Spec.with (Spec.text "Reason" |> Spec.label T.why |> Spec.serverKey "reason" |> Spec.required)
        |> Spec.build


changeStart : Locale -> Option -> Form.State ()
changeStart locale option =
    let
        f =
            Form.fields changeForm
    in
    Form.init changeForm
        |> Form.set f.quantity (Just (toFloat option.late))
        |> Form.set f.due (Date.fromIso option.date)
        |> Form.set f.reason (T.reasonFor locale option.id)


changeView : Form.View Form.Msg -> List (Html Form.Msg)
changeView v =
    let
        f =
            Form.fields changeForm
    in
    [ Form.numberInput v f.quantity []
    , Form.datePicker v f.due []
    , Form.textArea v f.reason [ TextArea.rows 3 ]
    ]


changeSend : Env -> Plan -> Dialog.Command Values
changeSend env plan sent values =
    Api.Allocation.send env.scope
        { key = sent.key
        , kind = "orders"
        , id = plan.id
        , revision = sent.revision
        , action = "change"
        , fields = [ ( "line", plan.line ), ( "quantity", String.fromInt (round values.quantity) ), ( "due", Date.toIso values.due ), ( "reason", values.reason ) ]
        }



-- STATE


init : Model
init =
    { plan = Remote.NotAsked
    , line = Select.init "recovery-line"
    , review = Review.init "recovery-review"
    , saving = Nothing
    , problem = Nothing
    , wish = Wish.first
    , change = Dialog.init "change-dialog" changeForm
    , proposed = ""
    }


isDirty : Model -> Bool
isDirty model =
    Dialog.isDirty model.change


{-| Another page: what was written here is dropped.
-}
leave : Model -> Model
leave model =
    { model | review = Review.reset model.review, problem = Nothing, change = Dialog.reset model.change, wish = Wish.next model.wish }


enter : Env -> Model -> ( Model, Cmd Msg, Out )
enter env model =
    case Remote.toMaybe model.plan of
        Just plan ->
            if plan.id == env.record then
                ( { model | plan = Remote.refresh model.plan }, load env (chosen model), Stay )

            else
                afresh env model

        Nothing ->
            afresh env model


afresh : Env -> Model -> ( Model, Cmd Msg, Out )
afresh env model =
    let
        empty =
            leave model
    in
    ( { empty | plan = Remote.Loading, line = Select.init "recovery-line" }, load env "", Stay )


chosen : Model -> String
chosen model =
    Select.value model.line |> Maybe.withDefault ""


load : Env -> String -> Cmd Msg
load env line =
    Api.get (env.scope ("orders/" ++ env.record ++ "/recovery" ++ Url.Builder.toQuery [ Url.Builder.string "line" line ]))
        Recovery.decoder
        (Reply (env.record ++ "/" ++ line))


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        Reply asked result ->
            if asked /= env.record ++ "/" ++ chosen model then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok plan ->
                        if plan.line == "" && chosen model /= "" && not (List.isEmpty plan.missing) then
                            -- The chosen line is covered now: show the first one that is not.
                            ( { model | line = Select.clear model.line }, load env "", Stay )

                        else
                            ( { model
                                | plan = Remote.Loaded plan
                                , line =
                                    if chosen model == "" && plan.line /= "" then
                                        Select.setValue (Just plan.line) model.line

                                    else
                                        model.line
                              }
                            , Cmd.none
                            , Stay
                            )

                    Err failure ->
                        ( { model | plan = Remote.settle model.plan (Err failure) }, Cmd.none, signedOut failure )

        Again ->
            ( { model | plan = Remote.refresh model.plan }, load env (chosen model), Stay )

        LineMsg inner ->
            let
                ( line, cmd ) =
                    Select.update inner model.line

                next =
                    { model | line = line }
            in
            if Select.value line == Select.value model.line then
                ( next, Cmd.map LineMsg cmd, Stay )

            else
                ( { next | plan = Remote.refresh model.plan, review = Review.reset model.review, problem = Nothing, wish = Wish.next model.wish }
                , Cmd.batch [ Cmd.map LineMsg cmd, load env (chosen next) ]
                , Stay
                )

        ReviewMsg inner ->
            Review.update inner model.review |> (\( review, cmd ) -> ( { model | review = review }, Cmd.map ReviewMsg cmd, Stay ))

        Decide decisions ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    let
                        ( wish, press ) =
                            Wish.begin plan.id plan.revision model.wish

                        key =
                            String.join "-" [ env.seed, "recovery", press.number ]
                    in
                    ( { model | wish = wish, saving = Just key, problem = Nothing }
                    , Api.Allocation.send env.scope
                        { key = key, kind = "orders", id = plan.id, revision = press.revision, action = "review-recovery", fields = [ ( "decisions", E.encode 0 (E.list decision decisions) ) ] }
                        (Decided key)
                    , Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Decided key result ->
            if model.saving /= Just key then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok _ ->
                        ( { model | saving = Nothing, wish = Wish.next model.wish, review = Review.reset model.review, plan = Remote.refresh model.plan }, load env (chosen model), Stay )

                    Err failure ->
                        ( { model
                            | saving = Nothing
                            , problem = Just (Api.message env.locale failure)
                            , wish = Wish.settle (Err failure) model.wish
                          }
                        , Cmd.none
                        , signedOut failure
                        )

        Propose line option ->
            Dialog.open ("propose-" ++ option.id) (changeStart env.locale option) model.change
                |> (\( change, cmd ) -> ( { model | change = change, proposed = line.id }, Cmd.map ChangeMsg cmd, Stay ))

        ChangeMsg inner ->
            case Remote.toMaybe model.plan of
                Just plan ->
                    let
                        ( change, cmd, out ) =
                            Dialog.update { locale = env.locale, form = changeForm, seed = env.seed, done = T.sent env.locale, record = plan.id, revision = plan.revision, send = changeSend env { plan | line = model.proposed } } inner model.change

                        next =
                            { model | change = change }
                    in
                    case out of
                        Dialog.Stay ->
                            ( next, Cmd.map ChangeMsg cmd, Stay )

                        Dialog.Saved _ ->
                            ( { next | plan = Remote.refresh model.plan }, Cmd.batch [ Cmd.map ChangeMsg cmd, load env (chosen model) ], Stay )

                        Dialog.SignedOut failure ->
                            ( next, Cmd.map ChangeMsg cmd, SignedOut failure )

                Nothing ->
                    ( model, Cmd.none, Stay )


signedOut : Remote.Problem -> Out
signedOut failure =
    if Api.endsSession failure then
        SignedOut failure

    else
        Stay


decision : Review.Decision String -> E.Value
decision d =
    E.object [ ( "id", E.string d.id ), ( "revision", E.string d.revision ), ( "approved", E.bool d.approved ), ( "reason", E.string d.reason ) ]



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    case Remote.toMaybe model.plan |> Maybe.andThen lineOf of
        Just line ->
            [ Dialog.view ctx changeForm { title = T.propose ctx.locale, intro = T.proposeIntro ctx.locale (Date.Text.short ctx.locale line.due), submit = T.send ctx.locale, cancel = T.cancel ctx.locale, fields = changeView } model.change
                |> Overlay.map ChangeMsg
            ]

        Nothing ->
            []


lineOf : Plan -> Maybe Line
lineOf plan =
    plan.missing |> List.filter (\l -> l.id == plan.line) |> List.head


view : Context -> Model -> Html Msg
view ctx model =
    let
        plan =
            Remote.toMaybe model.plan

        order =
            Maybe.map .number plan |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title ([ T.title ctx.locale, order ] |> List.filter ((/=) "") |> String.join " · ")
            , PageHeader.subtitle (Maybe.map .customer plan |> Maybe.withDefault "")
            , PageHeader.backLink { href = Route.href (Route.forRecord ctx.user.actor.org "orders" (Maybe.map .id plan |> Maybe.withDefault "")), label = T.back ctx.locale order }
            ]
        , Layout.stack [] (RemoteView.view [ RemoteView.id "recovery-plan", RemoteView.onRetry Again, RemoteView.settings ctx.settings ] model.plan (body ctx model))
        ]


body : Context -> Model -> Plan -> List (Html Msg)
body ctx model plan =
    let
        locale =
            ctx.locale
    in
    case lineOf plan of
        Nothing ->
            [ EmptyState.view [ EmptyState.title (T.nothing locale), EmptyState.description (T.nothingHint locale), EmptyState.settings ctx.settings ] ]
                ++ approval ctx plan

        Just line ->
            [ Alert.view [ Alert.tone Theme.Info, Alert.id "recovery-rules", Alert.title (T.banner locale), Alert.settings ctx.settings ] (T.bannerBody locale)
            , Select.view LineMsg
                [ Select.label (T.line locale)
                , Select.options (List.map (\l -> Select.option l.id (l.productTitle ++ " · " ++ l.site) |> Select.withDescription (T.missing locale ++ ": " ++ T.ofUnits locale l.short l.open)) plan.missing)
                , Select.settings ctx.settings
                ]
                model.line
            , Stat.row
                ([ stat ctx (T.missing locale) (T.ofUnits locale line.short line.open)
                 , stat ctx (T.promised locale) (Date.Text.short locale line.due)
                 , stat ctx (T.exception locale) (T.exceptionName locale plan.exception)
                 ]
                    ++ (case plan.margin of
                            Just margin ->
                                [ Stat.view [ Stat.label (T.margin locale), Stat.value (Money.toString locale margin), Stat.settings ctx.settings ] ]

                            Nothing ->
                                []
                       )
                )
            , Text.heading (T.options locale)
            , compare ctx plan line
            , impossible ctx plan
            ]
                ++ approval ctx plan
                ++ suggestions ctx model plan


stat : Context -> String -> String -> Html Msg
stat ctx label value =
    Stat.view [ Stat.label label, Stat.value value, Stat.settings ctx.settings ]


compare : Context -> Plan -> Line -> Html Msg
compare ctx plan line =
    let
        locale =
            ctx.locale

        amount label read =
            Compare.text label (read >> Maybe.map (Money.toString locale) >> Maybe.withDefault (T.hidden locale))
    in
    Compare.view [ Compare.id "recovery-options", Compare.settings ctx.settings ]
        { ariaLabel = T.options locale
        , ids = Ids.string
        , id = .id
        , header = .id >> T.option locale >> Html.text
        , fields =
            [ Compare.text (T.source locale) .source
            , Compare.text (T.complete locale) (.date >> Date.Text.short locale)
            , Compare.text (T.onTime locale) (.onTime >> String.fromInt)
            , Compare.text (T.late locale) (.late >> String.fromInt)
            , amount (T.extra locale) .extra
            , amount (T.marginAfter locale) .margin
            , Compare.html (T.next locale) (always (T.next locale)) (steps ctx plan line)
            ]
        }
        (List.filter .possible plan.options)


{-| Why the other ways are closed now.
-}
impossible : Context -> Plan -> Html Msg
impossible ctx plan =
    let
        reason option =
            Text.paragraph (T.option ctx.locale option.id ++ ": " ++ T.impossible ctx.locale option.id ++ ".")
    in
    Layout.stack [ Layout.gap 1 ] (plan.options |> List.filter (.possible >> not) |> List.map reason)


{-| What the person can do about an option: get the goods, and tell the customer about a later day.
-}
steps : Context -> Plan -> Line -> Option -> Html Msg
steps ctx plan line option =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        link id address =
            Button.view [ Button.secondary, Button.small, Button.id id, Button.href (Link.internal address), Button.settings ctx.settings ]
    in
    Layout.stack [ Layout.gap 2, Layout.alignStart ]
        (List.filterMap identity
            [ if option.id == "transfer" && plan.canTransfer then
                Just (link "recovery-transfer" (Route.href (Route.forRecord org "products" line.product)) (T.openTransfer locale))

              else if option.id == "supplier" && plan.canBuy then
                Just (link "recovery-supplier" (Route.newRfq org { product = line.product, quantity = line.short, warehouse = plan.warehouse, needBy = line.due, order = plan.id }) (T.askSupplier locale))

              else
                Nothing
            , if option.change && plan.canChange then
                Just
                    (Button.view
                        [ Button.secondary, Button.small, Button.id ("propose-" ++ option.id), Button.ariaLabel (T.proposeFor locale option.id), Button.onClick (Propose line option), Button.settings ctx.settings ]
                        (T.propose locale)
                    )

              else
                Nothing
            ]
        )


approval : Context -> Plan -> List (Html Msg)
approval ctx plan =
    case plan.approval of
        Just flow ->
            [ Text.heading (T.changeTitle ctx.locale)
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Text.paragraph (T.changeState ctx.locale plan.changeStatus)
                , Button.view [ Button.secondary, Button.small, Button.id "recovery-change", Button.href (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "order-changes" plan.change))), Button.settings ctx.settings ] (T.openChange ctx.locale)
                ]
            , Approval.view ctx flow
            ]

        Nothing ->
            []


suggestions : Context -> Model -> Plan -> List (Html Msg)
suggestions ctx model plan =
    let
        locale =
            ctx.locale

        proposal s =
            Review.proposal
                { id = s.id
                , revision = s.revision
                , title = T.suggestionTitle locale s.refusal
                , before = s.before
                , after = s.subject
                , rationale = T.rationale locale s.refusal
                , sources = List.map (\x -> Review.source { label = x.label, url = Route.href (Route.forRecord ctx.user.actor.org x.kind x.id), excerpt = x.excerpt }) s.sources
                }
    in
    if not plan.canReview then
        []

    else
        [ Text.heading (T.suggestions locale)
        , if List.isEmpty plan.suggestions then
            Text.paragraph (T.noSuggestions locale)

          else
            Layout.stack [ Layout.gap 3 ]
                [ Text.paragraph (T.suggestionsIntro locale)
                , Review.view ReviewMsg
                    [ Review.onSubmit Decide, Review.saving (model.saving /= Nothing), Review.errorMaybe model.problem, Review.settings ctx.settings ]
                    { label = T.suggestions locale, ids = Ids.string, proposals = Remote.map (.suggestions >> List.map proposal) model.plan }
                    model.review
                ]
        ]
