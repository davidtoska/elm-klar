module Ui.MoveStops exposing (Model, Msg(..), close, failure, init, open, overlay, previewPath, splitBody, succeeded, update)

{-| "Move stops" (plan 5.1, F12): a `Modal` that moves pending stops of one route to another route
of the same depot and day. A target `Select` (free weight and stops in `withMeta`), a `Transfer`
of this route's pending stops, and under them a `Compare` of both routes before and after, from
the two-route `preview`. Confirm sends `split`; a refusal (the target would break a hard rule) is
shown in the server's words and changes nothing. The route page opens it, the day plan reuses it.
-}

import Api
import Api.Routes as Routes exposing (Detail, Plan, Row)
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Proposal as Words
import Copy.Routes as RouteWords
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Compare as Compare
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Transfer as Transfer
import Ui


type alias Side =
    { before : Plan, after : Plan }


type alias Preview =
    { from : Side, to : Side, fromCode : String, toCode : String }


type alias Model =
    { keys : KlarApi.Keys
    , routeId : Int
    , version : Int
    , modal : Modal.State
    , dayUrl : String
    , routes : Remote (List Row)
    , target : Select.State Int
    , transfer : Transfer.State Int
    , options : List (Select.Option Int)
    , preview : Remote Preview
    , generation : Int
    , moving : Bool
    , refused : Maybe Remote.Problem
    }


type Msg
    = GotRoutes (Result Remote.Problem (List Row))
    | GotPreview Int (Result Remote.Problem Preview)
    | ModalMsg Modal.Msg
    | TargetMsg (Select.Msg Int)
    | TransferMsg (Transfer.Msg Int)
    | Confirm
    | Done (KlarApi.Reply Detail)
    | Retry


init : String -> String -> Model
init seed id =
    { keys = KlarApi.keys (seed ++ "-move")
    , routeId = 0
    , version = 0
    , modal = Modal.init id
    , dayUrl = ""
    , routes = Remote.NotAsked
    , target = Select.init (id ++ "-target")
    , transfer = Transfer.init (id ++ "-stops")
    , options = []
    , preview = Remote.NotAsked
    , generation = 0
    , moving = False
    , refused = Nothing
    }


rowsDecoder : Decoder (List Row)
rowsDecoder =
    D.field "routes" (D.list Routes.rowDecoder)


sideDecoder : Decoder Side
sideDecoder =
    D.map2 Side (D.field "before" Routes.planDecoder) (D.field "after" Routes.planDecoder)


previewDecoder : Decoder Preview
previewDecoder =
    D.map4 Preview
        (D.field "from" sideDecoder)
        (D.field "to" sideDecoder)
        (D.field "fromCode" D.string)
        (D.field "toCode" D.string)


{-| Opens the dialog for a route from the button with the id `opener`: the day's other routes
come from `GET /api/plan/{date}`, the choosable stops are this route's pending ones.
-}
open : String -> Detail -> Model -> ( Model, Cmd Msg )
open opener detail model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        options =
            detail.stops
                |> List.filter (\s -> s.status == "pending")
                |> List.map (\s -> Select.option s.orderId (s.orderNumber ++ " " ++ s.customer))

        dayUrl =
            "/api/plan/" ++ detail.route.plannedOn ++ "?depot=" ++ String.fromInt detail.route.depotId
    in
    ( { model
        | dayUrl = dayUrl
        , routeId = detail.route.id
        , version = detail.route.version
        , modal = modal
        , routes = Remote.Loading
        , target = Select.setValue Nothing model.target
        , transfer = Transfer.clear model.transfer
        , options = options
        , preview = Remote.NotAsked
        , refused = Nothing
        , moving = False
      }
    , Cmd.batch
        [ Cmd.map ModalMsg cmd
        , loadRoutes dayUrl
        ]
    )


loadRoutes : String -> Cmd Msg
loadRoutes dayUrl =
    Api.get dayUrl rowsDecoder GotRoutes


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
        GotRoutes (Err f) ->
            Just f

        Done reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


{-| Whether the message says that the stops were moved, so that the page reads its route again.
-}
succeeded : Msg -> Bool
succeeded msg =
    case msg of
        Done reply ->
            Result.toMaybe (KlarApi.result reply) /= Nothing

        _ ->
            False


targets : Model -> List Row
targets model =
    Remote.toMaybe model.routes
        |> Maybe.withDefault []
        |> List.filter (\r -> r.id /= model.routeId && List.member r.status [ "draft", "published", "loading", "out" ])


{-| The two-route preview of moving `moved` (order ids) from route `routeId` to route `target`.
-}
previewPath : Int -> Int -> List Int -> String
previewPath routeId target moved =
    "/api/routes/"
        ++ String.fromInt routeId
        ++ "/preview?moveTo="
        ++ String.fromInt target
        ++ "&moved="
        ++ String.join "," (List.map String.fromInt moved)


{-| The body of the split: the loaded version, the moved orders and the target route.
-}
splitBody : Int -> Int -> List Int -> E.Value
splitBody version target moved =
    E.object
        [ ( "version", E.int version )
        , ( "orderIds", E.list E.int moved )
        , ( "toRouteId", E.int target )
        ]


askPreview : Model -> ( Model, Cmd Msg )
askPreview model =
    case ( Select.value model.target, Transfer.values model.transfer ) of
        ( Just target, (_ :: _) as moved ) ->
            let
                generation =
                    model.generation + 1

                url =
                    previewPath model.routeId target moved
            in
            ( { model | generation = generation, preview = Remote.refresh model.preview, refused = Nothing }
            , Api.get url previewDecoder (GotPreview generation)
            )

        _ ->
            ( { model | generation = model.generation + 1, preview = Remote.NotAsked }, Cmd.none )


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotRoutes result ->
            ( { model | routes = Remote.settle model.routes result }, Cmd.none )

        GotPreview generation result ->
            if generation == model.generation then
                ( { model | preview = Remote.settle model.preview result }, Cmd.none )

            else
                ( model, Cmd.none )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd )

        TargetMsg inner ->
            let
                ( target, cmd ) =
                    Select.update inner model.target

                changed =
                    Select.value target /= Select.value model.target

                ( next, previewCmd ) =
                    if changed then
                        askPreview { model | target = target }

                    else
                        ( { model | target = target }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TargetMsg cmd, previewCmd ] )

        TransferMsg inner ->
            let
                ( transfer, cmd ) =
                    Transfer.update inner model.transfer

                changed =
                    Transfer.values transfer /= Transfer.values model.transfer

                ( next, previewCmd ) =
                    if changed then
                        askPreview { model | transfer = transfer }

                    else
                        ( { model | transfer = transfer }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TransferMsg cmd, previewCmd ] )

        Confirm ->
            case ( Select.value model.target, Transfer.values model.transfer ) of
                ( Just target, (_ :: _) as orders ) ->
                    if model.moving then
                        ( model, Cmd.none )

                    else
                        Api.write ctx.locale
                            { method = "POST"
                            , url = "/api/routes/" ++ String.fromInt model.routeId ++ "/split"
                            , body = Just (splitBody model.version target orders)
                            }
                            (D.field "from" Routes.decoder)
                            Done
                            model.keys
                            |> Tuple.mapFirst (\keys -> { model | moving = True, keys = keys, refused = Nothing })

                _ ->
                    ( model, Cmd.none )

        Done reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    close { model | moving = False, keys = keys }

                ( keys, Err f ) ->
                    ( { model | moving = False, keys = keys, refused = Just f }, Cmd.none )

        Retry ->
            ( { model | routes = Remote.refresh model.routes }, loadRoutes model.dayUrl )


overlay : Context -> { toMsg : Msg -> msg, onCancel : msg } -> Model -> Overlay.Overlay msg
overlay ctx config model =
    let
        word =
            Words.word ctx.locale

        ready =
            Select.value model.target /= Nothing && not (List.isEmpty (Transfer.values model.transfer)) && Remote.toMaybe model.preview /= Nothing
    in
    Modal.view (ModalMsg >> config.toMsg)
        [ Modal.large
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "move-cancel", Button.onClick config.onCancel, Button.settings ctx.settings ] (word "cancel")
            , Button.view
                [ Button.primary
                , Button.id "move-confirm"
                , Button.onClick (config.toMsg Confirm)
                , Button.loading model.moving
                , Button.ariaDisabled (not ready)
                , Button.settings ctx.settings
                ]
                (word "confirm")
            ]
        , Modal.settings ctx.settings
        ]
        model.modal
        (word "moveTitle")
        [ Html.map config.toMsg (body ctx model) ]


option : Context -> Row -> Select.Option Int
option ctx row =
    let
        freeKg =
            Maybe.map (\cap -> (cap - row.peakG) // 1000) row.capacityG

        meta =
            String.join " · "
                (String.fromInt row.stopsTotal
                    :: Words.word ctx.locale "stopsCount"
                    :: (case freeKg of
                            Just kg ->
                                [ String.fromInt kg ++ " " ++ Words.word ctx.locale "freeKg" ]

                            Nothing ->
                                []
                       )
                )
    in
    Select.option row.id row.code |> Select.withMeta meta


body : Context -> Model -> Html Msg
body ctx model =
    let
        word =
            Words.word ctx.locale

        candidates =
            targets model
    in
    Layout.stack [ Layout.gap 4 ]
        (case model.routes of
            Remote.Loaded _ ->
                if List.isEmpty model.options then
                    [ Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings ctx.settings ] (word "moveFew") ]

                else if List.isEmpty candidates then
                    [ Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings ctx.settings ] (word "moveNone") ]

                else
                    [ Select.view TargetMsg
                        [ Select.label (word "target")
                        , Select.options (List.map (option ctx) candidates)
                        , Select.placeholder (word "targetNone")
                        , Select.settings ctx.settings
                        ]
                        model.target
                    , Transfer.view TransferMsg
                        [ Transfer.label (word "available")
                        , Transfer.options Ids.int model.options
                        , Transfer.titles { available = word "available", chosen = word "chosen" }
                        , Transfer.settings ctx.settings
                        ]
                        model.transfer
                    , case model.refused of
                        Just f ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.title (word "moveFailed"), Alert.settings ctx.settings ] (Failure.text ctx.locale f)

                        Nothing ->
                            Html.text ""
                    , comparison ctx model
                    ]

            _ ->
                RemoteView.view [ RemoteView.id "move-routes", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.routes (\_ -> [])
        )


comparison : Context -> Model -> Html Msg
comparison ctx model =
    case Remote.toMaybe model.preview of
        Just p ->
            let
                word =
                    Words.word ctx.locale

                columns =
                    [ { id = "from-before", title = p.fromCode ++ " " ++ word "before", plan = p.from.before }
                    , { id = "from-after", title = p.fromCode ++ " " ++ word "after", plan = p.from.after }
                    , { id = "to-before", title = p.toCode ++ " " ++ word "before", plan = p.to.before }
                    , { id = "to-after", title = p.toCode ++ " " ++ word "after", plan = p.to.after }
                    ]
            in
            Compare.view
                [ Compare.id "move-compare", Compare.settings ctx.settings ]
                { ariaLabel = word "compareLabel"
                , ids = Ids.string
                , id = .id
                , header = \c -> Html.text c.title
                , fields =
                    [ Compare.text (word "stopsCount") (.plan >> .stops >> List.length >> String.fromInt)
                    , Compare.text (word "kilometres") (.plan >> .kmX10 >> Words.kilometres ctx.locale)
                    , Compare.text (word "lateStops") (.plan >> .lateStops >> String.fromInt)
                    , Compare.text (word "endTime") (.plan >> .returnsAt >> Settings.time ctx.settings)
                    , Compare.text "kg" (.plan >> .peakG >> Ui.kilos >> Format.int ctx.locale)
                    ]
                }
                columns

        Nothing ->
            case model.preview of
                Remote.NotAsked ->
                    Text.muted (Words.word ctx.locale "compareLabel")

                _ ->
                    Html.div [] (RemoteView.view [ RemoteView.id "move-preview", RemoteView.settings ctx.settings ] model.preview (\_ -> []))
