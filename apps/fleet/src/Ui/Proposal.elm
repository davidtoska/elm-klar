module Ui.Proposal exposing (Model, Msg(..), Proposal, close, failure, init, open, orderIds, stopText, update, view)

{-| The order proposal of the sequence editor (plan 5.1, F12): `GET /api/routes/{id}/proposal`
answers the stored plan and a better one (recorded stops stay, the rest are re-ordered by the
server's optimiser). It is shown in a `Modal`: a `Compare` of the two plans (kilometres, driving
time, late stops, end time; only the differences on request) and a `Diff.lines` of the two stop
orders. The page decides what Accept does (it puts the order into its draft and its history).
-}

import Api exposing (Failure)
import Api.Routes as Routes exposing (Plan)
import Context exposing (Context)
import Copy.Proposal as Words
import Copy.Routes as RouteWords
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Theme as Theme


type alias Proposal =
    { better : Bool
    , orderIds : List Int
    , current : Plan
    , proposed : Plan
    }


type alias Model =
    { routeId : Int
    , modal : Modal.State
    , data : Remote Proposal
    , onlyDifferences : Bool
    }


type Msg
    = Got (Result Failure Proposal)
    | ModalMsg Modal.Msg
    | OnlyDifferences Bool
    | Retry


init : String -> Model
init id =
    { routeId = 0, modal = Modal.init id, data = Remote.NotAsked, onlyDifferences = False }


decoder : Decoder Proposal
decoder =
    D.map4 Proposal
        (D.field "better" D.bool)
        (D.field "orderIds" (D.list D.int))
        (D.field "current" Routes.planDecoder)
        (D.field "proposed" Routes.planDecoder)


path : Int -> String
path routeId =
    "/api/routes/" ++ String.fromInt routeId ++ "/proposal"


{-| Opens the dialog from the button with the id `opener` and asks for the proposal.
-}
open : String -> Int -> Model -> ( Model, Cmd Msg )
open opener routeId model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | routeId = routeId, modal = modal, data = Remote.Loading, onlyDifferences = False }
    , Cmd.batch [ Cmd.map ModalMsg cmd, Api.get (path routeId) decoder Got ]
    )


close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal }, Cmd.map ModalMsg cmd )


{-| One order number per line: the text the two stop orders are compared by with `Diff.lines`.
-}
stopText : List Routes.PlanStop -> String
stopText stops =
    stops |> List.map .orderNumber |> String.join "\n"


{-| The proposed order, when the dialog holds one that differs from the stored one.
-}
orderIds : Model -> Maybe (List Int)
orderIds model =
    case Remote.toMaybe model.data of
        Just p ->
            if p.better then
                Just p.orderIds

            else
                Nothing

        Nothing ->
            Nothing


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got result ->
            ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd )

        OnlyDifferences on ->
            ( { model | onlyDifferences = on }, Cmd.none )

        Retry ->
            ( { model | data = Remote.refresh model.data }, Api.get (path model.routeId) decoder Got )


type alias Column =
    { id : String, title : String, plan : Plan }


view : Context -> { toMsg : Msg -> msg, onAccept : msg, onCancel : msg } -> Model -> Overlay.Overlay msg
view ctx config model =
    let
        word =
            Words.word ctx.locale

        canAccept =
            orderIds model /= Nothing
    in
    Modal.view (ModalMsg >> config.toMsg)
        [ Modal.large
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "proposal-cancel", Button.onClick config.onCancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view
                [ Button.primary
                , Button.id "proposal-accept"
                , Button.onClick config.onAccept
                , Button.ariaDisabled (not canAccept)
                , Button.settings ctx.settings
                ]
                (word "accept")
            ]
        , Modal.settings ctx.settings
        ]
        model.modal
        (word "proposalTitle")
        (RemoteView.view
            [ RemoteView.id "proposal-body", RemoteView.onRetry (config.toMsg Retry), RemoteView.settings ctx.settings ]
            model.data
            (body ctx config.toMsg model)
        )


body : Context -> (Msg -> msg) -> Model -> Proposal -> List (Html msg)
body ctx toMsg model proposal =
    let
        word =
            Words.word ctx.locale

        numbers plan =
            stopText plan.stops

        plain plan =
            Words.kilometres ctx.locale plan.kmX10

        columns =
            [ { id = "current", title = word "current", plan = proposal.current }
            , { id = "proposed", title = word "proposed", plan = proposal.proposed }
            ]
    in
    [ if proposal.better then
        Html.text ""

      else
        Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings ctx.settings ] (word "alreadyBest")
    , Compare.view
        [ Compare.id "proposal-compare"
        , Compare.onlyDifferences model.onlyDifferences
        , Compare.onOnlyDifferences (OnlyDifferences >> toMsg)
        , Compare.settings ctx.settings
        ]
        { ariaLabel = word "compareLabel"
        , ids = Ids.string
        , id = .id
        , header = \c -> Html.text c.title
        , fields =
            [ Compare.text (word "kilometres") (.plan >> plain)
            , Compare.text (word "driving") (.plan >> .driveMin >> RouteWords.durationText ctx.locale)
            , Compare.text (word "lateStops") (.plan >> .lateStops >> String.fromInt)
            , Compare.text (word "endTime") (.plan >> .returnsAt >> Settings.time ctx.settings)
            ]
        }
        columns
    , Diff.viewStatic
        [ Diff.ariaLabel (word "diffLabel"), Diff.settings ctx.settings ]
        (Diff.lines [] (numbers proposal.current) (numbers proposal.proposed))
    ]
