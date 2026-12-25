module Ui.Proposal exposing (Model, Msg(..), Place, Proposal, close, failure, init, open, orderIds, places, update, view)

{-| The order proposal of the sequence editor (plan 5.1, F12): `GET /api/routes/{id}/proposal`
answers the stored plan and a better one (recorded stops stay, the rest are re-ordered by the
server's optimiser). It is shown in a `Modal`: a `Compare` of the two plans (kilometres, driving
time, late stops, end time; only the differences on request) and the stops in the proposed order,
each with its customer and place and, when it changes, the number it has now. The page decides what Accept does (it puts the order into its draft and its history).
-}

import Api exposing (Failure)
import Api.Routes as Routes exposing (Plan)
import Context exposing (Context)
import Copy.Proposal as Words
import Copy.Routes as RouteWords
import Dict
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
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


{-| A stop of the proposed order: its number there, and its number now when that is another.
-}
type alias Place =
    { seq : Int, was : Maybe Int, stop : Routes.PlanStop }


places : List Routes.PlanStop -> List Routes.PlanStop -> List Place
places current proposed =
    let
        now =
            Dict.fromList (List.indexedMap (\i s -> ( s.orderId, i + 1 )) current)
    in
    List.indexedMap
        (\i s ->
            { seq = i + 1
            , was =
                case Dict.get s.orderId now of
                    Just old ->
                        if old == i + 1 then
                            Nothing

                        else
                            Just old

                    Nothing ->
                        Nothing
            , stop = s
            }
        )
        proposed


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


{-| `nameOf` is the customer and the place of an order; the plan itself only has numbers.
-}
view : Context -> { toMsg : Msg -> msg, onAccept : msg, onCancel : msg, nameOf : Int -> Maybe ( String, String ) } -> Model -> Overlay.Overlay msg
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
            (body ctx config.toMsg config.nameOf model)
        )


body : Context -> (Msg -> msg) -> (Int -> Maybe ( String, String )) -> Model -> Proposal -> List (Html msg)
body ctx toMsg nameOf model proposal =
    let
        word =
            Words.word ctx.locale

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
    , if proposal.better then
        Layout.stack [ Layout.gap 2 ]
            [ Text.strong (word "newOrder")
            , ListItem.list [ ListItem.ariaLabel (word "newOrder"), ListItem.settings ctx.settings ]
                (List.map (row ctx nameOf) (places proposal.current.stops proposal.proposed.stops))
            ]

      else
        Html.text ""
    ]


row : Context -> (Int -> Maybe ( String, String )) -> Place -> Html msg
row ctx nameOf place =
    let
        ( customer, city ) =
            nameOf place.stop.orderId |> Maybe.withDefault ( place.stop.orderNumber, "" )
    in
    ListItem.view
        [ ListItem.secondary (List.filter (String.isEmpty >> not) [ city, place.stop.orderNumber ] |> String.join " · ")
        , ListItem.meta (Settings.time ctx.settings place.stop.arrivalAt)
        , ListItem.trailing
            (case place.was of
                Just old ->
                    [ Badge.status Theme.Info (Words.was ctx.locale old) ]

                Nothing ->
                    []
            )
        ]
        (String.fromInt place.seq ++ ". " ++ customer)
