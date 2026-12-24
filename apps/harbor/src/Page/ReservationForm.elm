module Page.ReservationForm exposing (Env, Model, Msg, Out(..), init, isDirty, open, overlay, reset, update)

{-| The dialog "Release or move" (H39): takes reserved goods of one product from an order and gives them
back to free stock or to another order that waits for the product.
-}

import Api exposing (Failure)
import Api.Allocation as Allocation exposing (Claim)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Allocation as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextArea as TextArea


type alias Fields =
    { mode : Form.Field (Maybe String), order : Form.Field (Maybe String), quantity : Form.Field (Maybe Float), reason : Form.Field String }


type alias Values =
    { mode : String, order : Maybe String, quantity : Float, reason : String }


form : Form.Form () Fields Values
form =
    Spec.define "reservation" Fields Values
        |> Spec.with (Spec.choice Ids.string "Where they go" |> Spec.label T.whereTo |> Spec.initial (Just "order") |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Order" |> Spec.label T.order)
        |> Spec.with (Spec.number "Quantity" |> Spec.label T.quantity |> Spec.whole |> Spec.range 1 1000000 |> Spec.required)
        |> Spec.with (Spec.text "Reason" |> Spec.label T.reason |> Spec.required)
        |> Spec.shownWhen toAnOrder .order
        |> Spec.requiredWhen toAnOrder .order
        |> Spec.build


toAnOrder : Fields -> Form.State () -> Bool
toAnOrder f state =
    Form.get f.mode state == Just "order"


fields : Fields
fields =
    Form.fields form


type alias Env =
    { scope : String -> String, locale : Locale, seed : String }


type alias Model =
    { modal : Modal.State
    , product : String
    , claim : Maybe Claim
    , others : List Claim
    , form : Form.State ()
    , pending : Maybe Submission.Ticket
    , sequence : Int
    }


type Msg
    = FormMsg Form.Msg
    | ModalMsg Modal.Msg
    | Close
    | Send
    | Answered (Result Failure Outcome)


type Out
    = Stay
    | Changed
    | SignedOut Failure


init : Model
init =
    { modal = Modal.init "reservation-dialog", product = "", claim = Nothing, others = [], form = Form.init form, pending = Nothing, sequence = 0 }


isDirty : Model -> Bool
isDirty model =
    Modal.isOpen model.modal && Form.isDirty model.form


{-| As new, but the sequence goes on, so no command id is used twice.
-}
reset : Model -> Model
reset model =
    { init | sequence = model.sequence + 1 }


{-| `claims` are all open orders of the product: those that wait for goods can get them.
-}
open : String -> String -> List Claim -> Claim -> Model -> ( Model, Cmd Msg )
open opener product claims claim model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        others =
            List.filter (\c -> c.id /= claim.id && c.missing > 0 && c.status /= "on hold") claims
    in
    ( { model
        | modal = modal
        , product = product
        , claim = Just claim
        , others = others
        , pending = Nothing
        , form =
            Form.init form
                |> Form.set fields.mode
                    (if List.isEmpty others then
                        Just "stock"

                     else
                        Just "order"
                    )
                |> Form.markClean
      }
    , Cmd.map ModalMsg cmd
    )


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Stay ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Close ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        Send ->
            let
                attempt =
                    Form.submit env.locale form model.form

                command values claim =
                    Allocation.send env.scope
                        { key = String.join "-" [ env.seed, "reservation", String.fromInt model.sequence ]
                        , kind = "orders"
                        , id = claim.id
                        , revision = claim.revision
                        , action =
                            if values.mode == "order" then
                                "move-reservation"

                            else
                                "release-reservation"
                        , fields =
                            [ ( "product", model.product ), ( "quantity", String.fromInt (round values.quantity) ), ( "reason", values.reason ) ]
                                ++ (if values.mode == "order" then
                                        [ ( "order", Maybe.withDefault "" values.order ) ]

                                    else
                                        []
                                   )
                        }
                        Answered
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
                , Maybe.map2 (\request claim -> command request.values claim) attempt.request model.claim |> Maybe.withDefault Cmd.none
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
                            Form.finish ticket (result |> Result.map (\_ -> T.changed env.locale) |> Result.mapError (Api.toSubmission env.locale)) form model.form
                    in
                    case result of
                        Ok _ ->
                            let
                                ( modal, closing ) =
                                    Modal.close model.modal
                            in
                            ( { model | form = state, pending = Nothing, modal = modal, sequence = model.sequence + 1 }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closing ], Changed )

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
                            , if failure.status == 401 then
                                SignedOut failure

                              else
                                Stay
                            )


overlay : Context -> Model -> Overlay.Overlay Msg
overlay ctx model =
    let
        locale =
            ctx.locale

        busy =
            model.pending /= Nothing

        button attributes =
            Button.view (Button.settings ctx.settings :: attributes)

        title =
            T.changeTitle locale (model.claim |> Maybe.map .number |> Maybe.withDefault "")
    in
    Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy busy
        , Modal.onRequestClose Close
        , Modal.footer
            [ button [ Button.secondary, Button.disabled busy, Button.onClick Close ] (T.cancel locale)
            , button [ Button.primary, Button.id "reservation-send", Button.loading busy, Button.onClick Send ]
                (if toAnOrder fields model.form then
                    T.move locale

                 else
                    T.release locale
                )
            ]
        ]
        model.modal
        title
        (model.claim
            |> Maybe.map
                (\claim ->
                    [ FormLayout.view [ FormLayout.onSubmit Send, FormLayout.ariaLabel title, FormLayout.settings ctx.settings ]
                        [ Html.map FormMsg (inputs locale model claim)
                        , Submission.view [ FormLayout.onRetry Send, FormLayout.settings ctx.settings ] (Form.submission model.form)
                        ]
                    ]
                )
            |> Maybe.withDefault []
        )


inputs : Locale -> Model -> Claim -> Html Form.Msg
inputs locale model claim =
    let
        v =
            Form.bind locale identity form model.form

        chosen =
            Form.get fields.order model.form |> Maybe.andThen (\id -> List.filter (\c -> c.id == id) model.others |> List.head)

        most =
            case ( toAnOrder fields model.form, chosen ) of
                ( True, Just other ) ->
                    min claim.movable other.missing

                _ ->
                    claim.movable
    in
    Layout.stack [ Layout.gap 5 ]
        [ Text.paragraph (T.changeIntro locale claim)
        , Form.summary v
        , Form.segmented v fields.mode [ Select.option "order" (T.toOrder locale), Select.option "stock" (T.toStock locale) ] []
        , if toAnOrder fields model.form then
            Form.select v
                fields.order
                (Remote.Loaded (List.map (\c -> Select.option c.id (T.waitsFor locale c)) model.others))
                [ Select.placeholder
                    (if List.isEmpty model.others then
                        T.nobodyWaits locale

                     else
                        T.chooseOrder locale
                    )
                ]

          else
            Html.text ""
        , Form.numberInput v fields.quantity [ NumberInput.hint (T.atMost locale most) ]
        , Form.textArea v fields.reason [ TextArea.rows 2 ]
        ]
