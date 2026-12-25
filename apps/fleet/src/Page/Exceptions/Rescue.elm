module Page.Exceptions.Rescue exposing (Model, Msg, init, moves, ready, routes, update, view)

{-| The rescue of a route that cannot go on (plan 5.4, D2): every remaining stop gets a route that
takes it. "Take all" fills them at once; each can then be given to another route. The server checks
each target with the engine (which also makes the first suggestion) and refuses the whole rescue when one would break a hard rule.
-}

import Api.Exceptions exposing (Remaining, Target)
import Context exposing (Context)
import Copy.Exceptions as Words
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Layout as Layout
import Klar.Select as Select
import Klar.Text as Text
import Ui


type alias Model =
    { all : Select.State Int, each : Dict Int (Select.State Int) }


type Msg
    = All (Select.Msg Int)
    | One Int (Select.Msg Int)


init : List Remaining -> Model
init stops =
    { all = Select.init "rescue-all"
    , each = Dict.fromList (List.map (\s -> ( s.orderId, Select.init ("rescue-" ++ String.fromInt s.orderId) |> Select.setValue s.routeId )) stops)
    }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        All inner ->
            let
                ( all, cmd ) =
                    Select.update inner model.all

                chosen =
                    Select.value all
            in
            ( { model
                | all = all
                , each =
                    if chosen /= Select.value model.all && chosen /= Nothing then
                        Dict.map (\_ -> Select.setValue chosen) model.each

                    else
                        model.each
              }
            , Cmd.map All cmd
            )

        One id inner ->
            case Dict.get id model.each of
                Just state ->
                    let
                        ( next, cmd ) =
                            Select.update inner state
                    in
                    ( { model | each = Dict.insert id next model.each }, Cmd.map (One id) cmd )

                Nothing ->
                    ( model, Cmd.none )


{-| The route each order has.
-}
routes : Model -> List (Maybe Int)
routes model =
    List.map Select.value (Dict.values model.each)


ready : Model -> Bool
ready model =
    not (Dict.isEmpty model.each) && List.all (\state -> Select.value state /= Nothing) (Dict.values model.each)


{-| `[{ routeId, orderIds }]`, one per route that takes something.
-}
moves : Model -> E.Value
moves model =
    Dict.toList model.each
        |> List.filterMap (\( order, state ) -> Select.value state |> Maybe.map (\route -> ( route, order )))
        |> List.foldl (\( route, order ) -> Dict.update route (Maybe.withDefault [] >> (::) order >> Just)) Dict.empty
        |> Dict.toList
        |> E.list (\( route, orders ) -> E.object [ ( "routeId", E.int route ), ( "orderIds", E.list E.int (List.reverse orders) ) ])


view : Context -> List Remaining -> List Target -> Maybe String -> Model -> List (Html Msg)
view ctx stops targets error model =
    let
        word =
            Words.word ctx.locale

        kilos grams =
            Ui.weight ctx.settings grams

        options =
            Select.options
                ((Select.option 0 (word "rescueBack") |> Select.withDescription (word "rescueBackText"))
                    :: List.map
                        (\t ->
                            Select.option t.id t.code
                                |> Select.withDescription
                                    (Words.freeRoom ctx.locale t.status (kilos t.freeG)
                                        ++ (if t.cooled then
                                                ", " ++ word "cooledVehicle"

                                            else
                                                ""
                                           )
                                    )
                        )
                        targets
                )

        one stop =
            Dict.get stop.orderId model.each
                |> Maybe.map
                    (Select.view (One stop.orderId)
                        [ Select.label (Words.remaining ctx.locale stop.seq stop.orderNumber stop.recipient)
                        , Select.hint
                            (kilos stop.weightG
                                ++ (if stop.cooled then
                                        ", " ++ word "cooled"

                                    else
                                        ""
                                   )
                                ++ (if stop.routeId == Nothing then
                                        ". " ++ word "rescueNone"

                                    else
                                        ""
                                   )
                            )
                        , options
                        , Select.required
                        , Select.settings ctx.settings
                        ]
                    )
                |> Maybe.withDefault (Html.text "")
    in
    [ Text.paragraph (word "rescueHint")
    , Select.view All
        [ Select.label (word "rescueAll")
        , options
        , Select.errorMaybe error
        , Select.settings ctx.settings
        ]
        model.all
    , Layout.stack [ Layout.gap 3 ] (List.map one stops)
    ]
