module Page.TransferForm exposing (Env, Model, Msg, Out(..), init, isDirty, notice, open, overlay, reset, update)

{-| The dialog "Transfer" (H39) of the stock levels and of the product page: from, to, how many, and the
day the goods arrive by the lane between the two warehouses. It loads its own choices, so any page that
knows the product can open it. A sent transfer leaves a notice with its address.
-}

import Api exposing (Failure)
import Api.Allocation as Allocation exposing (Options)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Allocation as T
import Date.Text
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route


type alias Fields =
    { from : Form.Field (Maybe String), to : Form.Field (Maybe String), quantity : Form.Field (Maybe Float), reason : Form.Field String }


type alias Values =
    { from : String, to : String, quantity : Float, reason : String }


form : Form.Form () Fields Values
form =
    Spec.define "transfer" Fields Values
        |> Spec.with (Spec.choice Ids.string "From" |> Spec.label T.from |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "To" |> Spec.label T.to |> Spec.serverKey "warehouse" |> Spec.required)
        |> Spec.with (Spec.number "Quantity" |> Spec.label T.quantity |> Spec.whole |> Spec.range 1 1000000 |> Spec.required)
        |> Spec.with (Spec.text "Reason" |> Spec.label T.reason |> Spec.required)
        |> Spec.checkFields
            (\locale f state ->
                if Form.get f.from state /= Nothing && Form.get f.from state == Form.get f.to state then
                    [ Form.problem f.to (T.sameWarehouse locale) ]

                else
                    []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Env =
    { scope : String -> String, locale : Locale, seed : String }


type alias Model =
    { modal : Modal.State
    , id : String
    , product : String
    , title : String
    , from : Maybe String
    , options : Remote Options
    , form : Form.State ()
    , pending : Maybe Submission.Ticket
    , sequence : Int
    , sent : Maybe String
    }


type Msg
    = Came String (Result Failure Options)
    | FormMsg Form.Msg
    | ModalMsg Modal.Msg
    | Close
    | Again
    | Send
    | Answered (Result Failure Outcome)
    | Dismiss
    | NoOp


type Out
    = Stay
    | Sent
    | SignedOut Failure


init : String -> Model
init id =
    { modal = Modal.init id, id = id, product = "", title = "", from = Nothing, options = Remote.NotAsked, form = Form.init form, pending = Nothing, sequence = 0, sent = Nothing }


isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.modal && Form.isDirty model.form


{-| As new, but the sequence goes on, so no command id is used twice.
-}
reset : Model -> Model
reset model =
    let
        new =
            init model.id
    in
    { new | sequence = model.sequence + 1 }


{-| `opener` is the id of the button that opened it, `from` the warehouse of the row it was pressed on.
-}
open : Env -> String -> { product : String, title : String, from : Maybe String } -> Model -> ( Model, Cmd Msg )
open env opener about model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | modal = modal, product = about.product, title = about.title, from = about.from, options = Remote.Loading, form = Form.init form, pending = Nothing, sent = Nothing }
    , Cmd.batch [ Cmd.map ModalMsg cmd, load env about.product ]
    )


load : Env -> String -> Cmd Msg
load env product =
    Api.get (env.scope ("products/" ++ product ++ "/transfer-options")) Allocation.optionsDecoder (Came product)


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    let
        signedOut failure =
            if failure.status == 401 then
                SignedOut failure

            else
                Stay
    in
    case msg of
        Came product result ->
            if product /= model.product then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok options ->
                        let
                            first =
                                case List.filter (\p -> Just p.id == model.from) options.from of
                                    place :: _ ->
                                        Just place.id

                                    [] ->
                                        List.head options.from |> Maybe.map .id
                        in
                        ( { model | options = Remote.Loaded options, form = Form.init form |> Form.set fields.from first |> Form.markClean }, Cmd.none, Stay )

                    Err failure ->
                        ( { model | options = Remote.settle model.options (Err (Api.failureProblem failure)) }, Cmd.none, signedOut failure )

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Stay ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Again ->
            ( { model | options = Remote.Loading }, load env model.product, Stay )

        Send ->
            let
                attempt =
                    Form.submit env.locale form model.form
            in
            ( { model
                | form = attempt.state
                , pending =
                    case attempt.request of
                        Just request ->
                            Just request.ticket

                        Nothing ->
                            model.pending
              }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Maybe.map2
                    (\request options ->
                        Allocation.send env.scope
                            { key = String.join "-" [ env.seed, model.id, String.fromInt model.sequence ]
                            , kind = "products"
                            , id = options.id
                            , revision = options.revision
                            , action = "transfer"
                            , fields = [ ( "from", request.values.from ), ( "warehouse", request.values.to ), ( "quantity", String.fromInt (round request.values.quantity) ), ( "reason", request.values.reason ) ]
                            }
                            Answered
                    )
                    attempt.request
                    (Remote.toMaybe model.options)
                    |> Maybe.withDefault Cmd.none
                ]
            , Stay
            )

        Answered result ->
            case model.pending of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just ticket ->
                    let
                        ( state, cmd ) =
                            Form.finish ticket (result |> Result.map (\_ -> T.sent env.locale) |> Result.mapError (Api.toSubmission env.locale)) form model.form
                    in
                    case result of
                        Ok outcome ->
                            let
                                ( modal, closing ) =
                                    Modal.close model.modal
                            in
                            ( { model | form = state, pending = Nothing, modal = modal, sequence = model.sequence + 1, sent = Just outcome.record }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closing ], Sent )

                        Err failure ->
                            -- A lost answer keeps the command id, so a second press sends the same command.
                            ( { model
                                | form = state
                                , pending = Nothing
                                , sequence =
                                    if failure.status == 0 then
                                        model.sequence

                                    else
                                        model.sequence + 1
                              }
                            , Cmd.map FormMsg cmd
                            , signedOut failure
                            )

        Dismiss ->
            ( { model | sent = Nothing }, Klar.focus "harbor-content" NoOp, Stay )

        NoOp ->
            ( model, Cmd.none, Stay )


{-| What the page says after a transfer is sent.
-}
notice : Context -> Model -> Html Msg
notice ctx model =
    case model.sent of
        Just id ->
            Alert.view
                [ Alert.tone Theme.Success
                , Alert.id "transfer-sent"
                , Alert.onDismiss Dismiss
                , Alert.actions [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "transfers" id))) (T.openTransfer ctx.locale) ]
                , Alert.settings ctx.settings
                ]
                (T.sent ctx.locale)

        Nothing ->
            Html.text ""


overlay : Context -> Model -> Overlay.Overlay Msg
overlay ctx model =
    let
        busy =
            model.pending /= Nothing

        sendable =
            Remote.toMaybe model.options |> Maybe.map (.from >> List.isEmpty >> not) |> Maybe.withDefault False

        button attributes =
            Button.view (Button.settings ctx.settings :: attributes)
    in
    Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy busy
        , Modal.onRequestClose Close
        , Modal.footer
            [ button [ Button.secondary, Button.disabled busy, Button.onClick Close ] (T.cancel ctx.locale)
            , button [ Button.primary, Button.id "transfer-send", Button.loading busy, Button.disabled (not sendable), Button.onClick Send ] (T.send ctx.locale)
            ]
        ]
        model.modal
        (T.transferTitle ctx.locale model.title)
        (RemoteView.view [ RemoteView.id "transfer-options", RemoteView.onRetry Again, RemoteView.settings ctx.settings ] model.options (body ctx model))


body : Context -> Model -> Options -> List (Html Msg)
body ctx model options =
    let
        locale =
            ctx.locale

        v =
            Form.bind locale identity form model.form

        from =
            Form.get fields.from model.form

        free =
            List.filter (\p -> Just p.id == from) options.from |> List.head |> Maybe.map .free

        lane =
            Maybe.map2 (\a b -> ( a, b, List.filter (\l -> l.from == a && l.to == b) options.lanes |> List.head )) from (Form.get fields.to model.form)
    in
    if List.isEmpty options.from then
        [ Text.paragraph (T.nothingFree locale) ]

    else
        [ FormLayout.view [ FormLayout.onSubmit Send, FormLayout.ariaLabel (T.transferTitle locale model.title), FormLayout.settings ctx.settings ]
            [ Html.map FormMsg
                (Layout.stack [ Layout.gap 5 ]
                    [ Text.paragraph (T.transferIntro locale)
                    , Form.summary v
                    , FormLayout.grid 2
                        [ Form.select v fields.from (Remote.Loaded (List.map (\p -> Select.option p.id (p.title ++ " · " ++ T.freeUnits locale p.free)) options.from)) []
                        , Form.select v fields.to (Remote.Loaded (options.to |> List.filter (\p -> Just p.id /= from) |> List.map (\p -> Select.option p.id p.title))) []
                        ]
                    , Form.numberInput v fields.quantity (free |> Maybe.map (\n -> [ NumberInput.hint (T.atMost locale n) ]) |> Maybe.withDefault [])
                    , case lane of
                        Just ( _, _, Just found ) ->
                            Alert.view [ Alert.tone Theme.Info, Alert.id "transfer-lane", Alert.settings ctx.settings ] (T.arrives locale found.days (Date.Text.short locale found.arrives))

                        Just ( a, b, Nothing ) ->
                            if a == b then
                                Html.text ""

                            else
                                Alert.view [ Alert.tone Theme.Warning, Alert.id "transfer-lane", Alert.settings ctx.settings ] (T.noLane locale)

                        Nothing ->
                            Html.text ""
                    , Form.textArea v fields.reason [ TextArea.rows 2 ]
                    ]
                )
            , Submission.view [ FormLayout.onRetry Send, FormLayout.settings ctx.settings ] (Form.submission model.form)
            ]
        ]
