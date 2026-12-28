module Ui.NewRoute exposing (Crew, Model, Msg, close, crewDecoder, failure, init, open, overlay, update)

{-| "New route" of the day plan (plan screen 10): a `Modal` with a free vehicle and a free driver
of the depot (both may wait), which creates an empty draft for the day. The vehicles and drivers
come with the day (`GET /api/plan/{date}`); one that is not free that day is not offered.
-}

import Api
import Context exposing (Context)
import Copy.Plan as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Text as Text
import Ui


type alias Crew =
    { id : Int, name : String, free : Bool }


crewDecoder : D.Decoder Crew
crewDecoder =
    D.map3 Crew (D.field "id" D.int) (D.field "name" D.string) (D.field "free" D.bool)


type alias Model =
    { openings : KlarApi.Keys
    , keys : KlarApi.Keys
    , modal : Modal.State
    , vehicle : Select.State Int
    , driver : Select.State Int
    , busy : Bool
    , refused : Maybe Remote.Problem
    }


type Msg
    = ModalMsg Modal.Msg
    | VehicleMsg (Select.Msg Int)
    | DriverMsg (Select.Msg Int)
    | Create
    | Created (KlarApi.Reply ())


init : String -> Model
init seed =
    { openings = KlarApi.keys (seed ++ "-newroute")
    , keys = KlarApi.keys (seed ++ "-newroute")
    , modal = Modal.init "plan-new-route-modal" |> Modal.setInitialFocus [ "plan-new-route-vehicle" ]
    , vehicle = Select.init "plan-new-route-vehicle"
    , driver = Select.init "plan-new-route-driver"
    , busy = False
    , refused = Nothing
    }


open : String -> Model -> ( Model, Cmd Msg )
open opener model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( { model | openings = openings, keys = keys, modal = modal, vehicle = Select.clear model.vehicle, driver = Select.clear model.driver, refused = Nothing, busy = False }
    , Cmd.map ModalMsg cmd
    )


close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal }, Cmd.map ModalMsg cmd )


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Created reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


{-| The page asks for the depot, the day and the crew; `True` means that a route was made: a refresh.
-}
update : Context -> { depot : Int, date : String } -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx env msg model =
    case msg of
        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, False )

        VehicleMsg inner ->
            let
                ( vehicle, cmd ) =
                    Select.update inner model.vehicle
            in
            ( { model | vehicle = vehicle }, Cmd.map VehicleMsg cmd, False )

        DriverMsg inner ->
            let
                ( driver, cmd ) =
                    Select.update inner model.driver
            in
            ( { model | driver = driver }, Cmd.map DriverMsg cmd, False )

        Create ->
            if model.busy then
                ( model, Cmd.none, False )

            else
                let
                    id value =
                        Maybe.map E.int value |> Maybe.withDefault E.null

                    body =
                        E.object
                            [ ( "depotId", E.int env.depot )
                            , ( "plannedOn", E.string env.date )
                            , ( "driverId", id (Select.value model.driver) )
                            , ( "vehicleId", id (Select.value model.vehicle) )
                            ]

                    ( keys, cmd ) =
                        Api.write ctx.locale { method = "POST", url = "/api/routes", body = Just body } (D.succeed ()) Created model.keys
                in
                ( { model | busy = True, refused = Nothing, keys = keys }, cmd, False )

        Created reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | modal = modal, busy = False, keys = keys }, Cmd.map ModalMsg cmd, True )

                ( keys, Err f ) ->
                    ( { model | busy = False, refused = Just f, keys = keys }, Cmd.none, False )


overlay : Context -> { toMsg : Msg -> msg, onCancel : msg, vehicles : List Crew, drivers : List Crew } -> Model -> Overlay.Overlay msg
overlay ctx config model =
    let
        word =
            Words.word ctx.locale

        options crew =
            crew |> List.filter .free |> List.map (\c -> Select.option c.id c.name)
    in
    Modal.view (ModalMsg >> config.toMsg)
        [ Modal.medium
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "plan-new-route-cancel", Button.onClick config.onCancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view
                [ Button.primary
                , Button.id "plan-new-route-create"
                , Button.onClick (config.toMsg Create)
                , Button.loading model.busy
                , Button.settings ctx.settings
                ]
                (word "create")
            ]
        , Modal.settings ctx.settings
        ]
        model.modal
        (word "newRoute")
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.muted (word "newRouteHint")
            , case model.refused of
                Just f ->
                    Ui.failureAlert ctx.settings f

                Nothing ->
                    Html.text ""
            , Html.map config.toMsg
                (Select.view VehicleMsg
                    [ Select.label (word "vehicle")
                    , Select.options (options config.vehicles)
                    , Select.placeholder (word "anyOne")
                    , Select.clearable
                    , Select.settings ctx.settings
                    ]
                    model.vehicle
                )
            , Html.map config.toMsg
                (Select.view DriverMsg
                    [ Select.label (word "driver")
                    , Select.options (options config.drivers)
                    , Select.placeholder (word "anyOne")
                    , Select.clearable
                    , Select.settings ctx.settings
                    ]
                    model.driver
                )
            ]
        ]
