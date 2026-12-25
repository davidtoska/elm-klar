module Billing.ChangePlan exposing (Model, Msg, init, open, overlay, update)

{-| The Change plan dialog of the Billing page (S20, F6). The person chooses a plan, an interval and
seats, beginning with the ones the subscription has; every change asks the server for the exact preview (the same function that books it), and
the dialog states "Applies now" or "Applies on <date>" before the lines. Confirm sends the effect
and the total that were shown: a 409 `previewChanged` asks for the preview again and says so.
-}

import Api
import Api.Billing as Billing exposing (Preview, Subscription)
import Context exposing (Context, Out(..))
import Copy.Change as Texts
import Copy.Invoices as InvoiceTexts
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme


type alias Model =
    { modal : Modal.State
    , tenant : Int
    , current : Maybe Subscription
    , plan : Maybe String
    , interval : String
    , seats : NumberInput.State
    , preview : Remote Preview
    , planError : Maybe String
    , seatsError : Maybe String
    , sequence : Int
    , busy : Bool
    , keys : Api.Keys
    , done : Bool
    }


type Msg
    = ModalMsg Modal.Msg
    | PlanChosen String
    | IntervalChosen String
    | SeatsMsg NumberInput.Msg
    | GotPreview Int (Result Api.Failure Preview)
    | Confirm
    | Done (Result Api.Failure ())
    | Close


init : Model
init =
    { modal = Modal.init "change-plan-dialog"
    , tenant = 0
    , current = Nothing
    , plan = Nothing
    , interval = "month"
    , seats = NumberInput.init "change-plan-seats"
    , preview = Remote.NotAsked
    , planError = Nothing
    , seatsError = Nothing
    , sequence = 0
    , busy = False
    , keys = Api.initKeys
    , done = False
    }


{-| Open the dialog on the subscription as it is now. The opener's id is `billing-change-plan`.
-}
open : Context -> Int -> Subscription -> Model -> ( Model, Cmd Msg )
open context tenant subscription model =
    let
        ( modal, cmd ) =
            Modal.open "billing-change-plan" model.modal
    in
    ( { model
        | modal = modal
        , tenant = tenant
        , current = Just subscription
        , plan = Just subscription.planKey
        , interval = subscription.interval
        , seats = NumberInput.setValue (Just (toFloat subscription.seats)) model.seats
        , preview = Remote.NotAsked
        , planError = Nothing
        , seatsError = Nothing
        , busy = False
        , keys = Api.initKeys
      }
    , Cmd.map ModalMsg cmd
    )


seatCount : Model -> Maybe Int
seatCount model =
    NumberInput.value model.seats
        |> Maybe.map round
        |> Maybe.andThen
            (\n ->
                if n >= 1 then
                    Just n

                else
                    Nothing
            )


body : Model -> Preview -> Encode.Value
body model preview =
    Encode.object
        [ ( "planKey", Encode.string preview.planKey )
        , ( "interval", Encode.string model.interval )
        , ( "seats", Encode.int preview.seats )
        , ( "effect", Encode.string preview.effect )
        , ( "previewTotalMinor", Encode.int (Money.toMinor preview.total) )
        ]


{-| Ask for the price of what is chosen. The terms the subscription already has are no change and have none.
-}
askPreview : Context -> Model -> ( Model, Cmd Msg )
askPreview context model =
    case ( model.plan, seatCount model ) of
        ( Just plan, Just seats ) ->
            let
                sequence =
                    model.sequence + 1
            in
            if Maybe.map (\now -> ( now.planKey, now.interval, now.seats )) model.current == Just ( plan, model.interval, seats ) then
                ( { model | sequence = sequence, preview = Remote.NotAsked, planError = Nothing, seatsError = Nothing }, Cmd.none )

            else
                ( { model | sequence = sequence, preview = Remote.refresh model.preview, planError = Nothing, seatsError = Nothing }
                , Api.request
                    { locale = Settings.locale context.settings
                    , method = "POST"
                    , path = "/api/tenants/" ++ String.fromInt model.tenant ++ "/subscription/preview-change"
                    , key = context.keySeed ++ "-preview-" ++ String.fromInt sequence
                    , body = Just (Encode.object [ ( "planKey", Encode.string plan ), ( "interval", Encode.string model.interval ), ( "seats", Encode.int seats ) ])
                    , decoder = Billing.previewDecoder
                    , toMsg = GotPreview sequence
                    }
                )

        _ ->
            ( { model | sequence = model.sequence + 1, preview = Remote.NotAsked }, Cmd.none )


{-| `done` is set when the subscription changed: the page reads it again and clears it.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        quiet next cmd =
            ( next, cmd, [] )
    in
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> quiet { model | modal = modal } (Cmd.map ModalMsg cmd))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> quiet { model | modal = modal } (Cmd.map ModalMsg cmd))

        PlanChosen key ->
            askPreview context { model | plan = Just key } |> (\( next, cmd ) -> quiet next cmd)

        IntervalChosen interval ->
            askPreview context { model | interval = interval } |> (\( next, cmd ) -> quiet next cmd)

        SeatsMsg inner ->
            let
                ( seats, cmd ) =
                    NumberInput.update inner model.seats

                moved =
                    { model | seats = seats }
            in
            if NumberInput.value seats /= NumberInput.value model.seats then
                askPreview context moved |> (\( next, more ) -> quiet next (Cmd.batch [ Cmd.map SeatsMsg cmd, more ]))

            else
                quiet moved (Cmd.map SeatsMsg cmd)

        GotPreview sequence result ->
            if sequence /= model.sequence then
                quiet model Cmd.none

            else
                case result of
                    Ok preview ->
                        quiet { model | preview = Remote.Loaded preview } Cmd.none

                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else if failure.status == 422 then
                            ( { model | preview = Remote.NotAsked, planError = Api.fieldMessage "planKey" failure, seatsError = Api.fieldMessage "seats" failure }
                            , Cmd.none
                            , Context.unshown [ "planKey", "seats" ] failure
                            )

                        else
                            ( { model | preview = Remote.NotAsked }, Cmd.none, [ Notify Theme.Danger (Texts.previewFailed locale) ] )

        Confirm ->
            case ( Remote.toMaybe model.preview, model.busy ) of
                ( Just preview, False ) ->
                    let
                        ( key, keys ) =
                            Api.takeKey context.keySeed model.keys
                    in
                    ( { model | busy = True, keys = keys }
                    , Api.request
                        { locale = locale
                        , method = "POST"
                        , path = "/api/tenants/" ++ String.fromInt model.tenant ++ "/subscription/change"
                        , key = key
                        , body = Just (body model preview)
                        , decoder = Decode.succeed ()
                        , toMsg = Done
                        }
                    , []
                    )

                _ ->
                    quiet model Cmd.none

        Done result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok () ->
                    let
                        ( modal, cmd ) =
                            Modal.close settled.modal

                        said =
                            case Remote.toMaybe model.preview of
                                Just preview ->
                                    if preview.effect == "now" then
                                        Texts.changeApplied locale

                                    else
                                        Texts.changeScheduled locale (Format.date locale preview.effectiveOn)

                                Nothing ->
                                    Texts.changeApplied locale
                    in
                    ( { settled | modal = modal, done = True }, Cmd.map ModalMsg cmd, [ Notify Theme.Success said ] )

                Err failure ->
                    if failure.status == 401 then
                        ( settled, Cmd.none, [ SessionEnded ] )

                    else if failure.code == "previewChanged" then
                        askPreview context settled |> (\( next, cmd ) -> ( next, cmd, [ Notify Theme.Warning (Texts.previewMoved locale) ] ))

                    else if failure.status == 422 then
                        ( { settled | planError = Api.fieldMessage "planKey" failure, seatsError = Api.fieldMessage "seats" failure }
                        , Cmd.none
                        , Context.refused [ ( "planKey", "change-plan-plan" ), ( "seats", "change-plan-seats" ) ] failure
                        )

                    else
                        ( settled, Cmd.none, [ Notify Theme.Danger failure.message ] )



-- VIEW


planKeys : List String
planKeys =
    [ "free", "starter", "growth", "scale", "enterprise" ]


capital : String -> String
capital text =
    String.toUpper (String.left 1 text) ++ String.dropLeft 1 text


type alias Column =
    { id : String
    , title : String
    , plan : String
    , interval : String
    , seats : Int
    , price : Money.Money
    }


overlay : Context -> Model -> Overlay Msg
overlay context model =
    let
        locale =
            Settings.locale context.settings
    in
    Modal.view ModalMsg
        [ Modal.large
        , Modal.onRequestClose Close
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "change-plan-close", Button.onClick Close, Button.settings context.settings ] (Texts.closeLabel locale)
            , Button.view
                [ Button.primary
                , Button.id "change-plan-confirm"
                , Button.loading model.busy
                , Button.disabled (Remote.toMaybe model.preview == Nothing)
                , Button.onClick Confirm
                , Button.settings context.settings
                ]
                (Texts.confirmChange locale)
            ]
        , Modal.settings context.settings
        ]
        model.modal
        (Texts.changePlan locale)
        [ Layout.stack [ Layout.gap 3 ]
            [ Radio.view
                [ Radio.id "change-plan-plan"
                , Radio.label (Texts.fieldPlan locale)
                , Radio.options (List.map (\key -> Radio.option key (capital key)) planKeys)
                , Radio.selected model.plan
                , Radio.onChange PlanChosen
                , Radio.horizontal
                , Radio.errorMaybe model.planError
                ]
            , Radio.view
                [ Radio.id "change-plan-interval"
                , Radio.label (Texts.fieldInterval locale)
                , Radio.options [ Radio.option "month" (InvoiceTexts.intervalName locale "month"), Radio.option "year" (InvoiceTexts.intervalName locale "year") ]
                , Radio.selected (Just model.interval)
                , Radio.onChange IntervalChosen
                , Radio.horizontal
                ]
            , NumberInput.view SeatsMsg
                [ NumberInput.label (Texts.fieldSeats locale)
                , NumberInput.hint (Texts.seatsHint locale)
                , NumberInput.min 1
                , NumberInput.decimals 0
                , NumberInput.errorMaybe model.seatsError
                , NumberInput.settings context.settings
                ]
                model.seats
            , previewView context model
            ]
        ]


previewView : Context -> Model -> Html Msg
previewView context model =
    let
        locale =
            Settings.locale context.settings

        money =
            Money.toString locale
    in
    case ( Remote.toMaybe model.preview, model.current ) of
        ( Just preview, Just current ) ->
            Layout.stack [ Layout.gap 2, Layout.id "change-plan-preview" ]
                [ Text.strong
                    (if preview.effect == "now" then
                        Texts.appliesNow locale

                     else
                        Texts.appliesOn locale (Format.date locale preview.effectiveOn)
                    )
                , Compare.view [ Compare.settings context.settings ]
                    { ariaLabel = Texts.compareLabel locale
                    , ids = Ids.string
                    , id = .id
                    , header = \c -> Html.text c.title
                    , fields =
                        [ Compare.text (Texts.fieldPlan locale) (.plan >> capital)
                        , Compare.text (Texts.fieldInterval locale) (\c -> InvoiceTexts.intervalName locale c.interval)
                        , Compare.text (Texts.fieldSeats locale) (.seats >> Format.int locale)
                        , Compare.text (Texts.fieldPeriodPrice locale) (.price >> money)
                        ]
                    }
                    [ Column "now" (Texts.currentColumn locale) current.planKey current.interval current.seats current.price
                    , Column "after" (Texts.targetColumn locale) preview.planKey preview.interval preview.seats preview.newPrice
                    ]
                , if List.isEmpty preview.lines then
                    Html.text ""

                  else
                    Layout.stack [ Layout.gap 1 ]
                        (Text.strong (Texts.previewTitle locale)
                            :: List.map (\l -> Text.paragraph (l.description ++ ": " ++ money l.amount)) preview.lines
                            ++ [ Text.paragraph (InvoiceTexts.netLine locale (money preview.net))
                               , Text.paragraph (InvoiceTexts.vatLine locale preview.vatRateBp (money preview.vat))
                               ]
                        )
                , Text.strong (Texts.totalLine locale (money preview.total))
                , if preview.effect == "scheduled" && preview.planKey /= current.planKey then
                    Text.paragraph
                        (Texts.usageAfter locale
                            { plan = preview.planName
                            , extra =
                                if Money.isZero preview.usage then
                                    Nothing

                                else
                                    Just (money preview.usage)
                            }
                        )

                  else
                    Html.text ""
                ]

        _ ->
            Text.caption (Texts.previewHint locale)
