module Outbox exposing (Item, Model, Msg(..), Refusal, add, apply, dismiss, empty, failure, flush, holds, init, request, subscriptions, update, waiting)

{-| The recordings of the driver that met no network (plan 5.4, D2). Each is kept with the
Idempotency-Key of its first try, so a request that did reach the server is not made twice. They
are sent one at a time, in the order they were made: when the run sheet answers, every fifteen
seconds while something waits, and when the driver presses "Send now". One that meets no network, no
answer in time, an error of the server or a session that has ended waits for the next time. A recording
the server refuses leaves the queue with the server's words, and takes the later ones of the same stop
with it.

The queue lives as long as the page: closing the tab loses what is not sent.

-}

import Api.Driver as Driver exposing (Sheet, Stop)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Time
import Transport


type alias Item =
    { stopId : Int, orderNumber : String, action : String, key : String, payload : E.Value }


type alias Refusal =
    { stopId : Int, orderNumber : String, failure : Remote.Problem }


type alias Model =
    { items : List Item, sending : Bool, refused : List Refusal }


type Msg
    = Sent Item (Result Remote.Problem Stop)
    | Tick


init : Model
init =
    { items = [], sending = False, refused = [] }


empty : Model -> Bool
empty model =
    List.isEmpty model.items


add : Item -> Model -> Model
add item model =
    { model | items = model.items ++ [ item ], refused = List.filter (\r -> r.stopId /= item.stopId) model.refused }


dismiss : Model -> Model
dismiss model =
    { model | refused = [] }


{-| A recording as it is sent, the first time by the stop page and later from here. The key is the
recording's own (`KlarApi.newKey`), since the recording outlives the page that made it, and so it is put on
the request by hand.
-}
request : { a | stopId : Int, action : String, key : String, payload : E.Value } -> KlarApi.Request (Result Remote.Problem Stop)
request item =
    { method = "POST"
    , url = "/api/stops/" ++ String.fromInt item.stopId ++ "/" ++ item.action
    , headers = [ ( "Idempotency-Key", item.key ) ]
    , body = Just item.payload
    , read = KlarApi.read Driver.stopDecoder
    }


{-| Sends the first waiting recording, unless one is already on its way.
-}
flush : Model -> ( Model, Cmd Msg )
flush model =
    case ( model.sending, model.items ) of
        ( False, item :: _ ) ->
            ( { model | sending = True }
            , Transport.sendPlain (request item) (Sent item)
            )

        _ ->
            ( model, Cmd.none )


{-| The third part is the stop as the server has it, when a recording was accepted.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe Stop )
update msg model =
    case msg of
        Tick ->
            flush model |> (\( next, cmd ) -> ( next, cmd, Nothing ))

        Sent item (Ok stop) ->
            flush { model | sending = False, items = List.filter (\i -> i.key /= item.key) model.items }
                |> (\( next, cmd ) -> ( next, cmd, Just stop ))

        Sent item (Err f) ->
            if KlarApi.sessionEnded f || List.member (Remote.kind f) [ Remote.network, Remote.timeout, Remote.server ] then
                ( { model | sending = False }, Cmd.none, Nothing )

            else
                flush
                    { model
                        | sending = False
                        , items = List.filter (\i -> i.stopId /= item.stopId) model.items
                        , refused = model.refused ++ [ { stopId = item.stopId, orderNumber = item.orderNumber, failure = f } ]
                    }
                    |> (\( next, cmd ) -> ( next, cmd, Nothing ))


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        Sent _ (Err f) ->
            Just f

        _ ->
            Nothing


subscriptions : Model -> Sub Msg
subscriptions model =
    if empty model then
        Sub.none

    else
        Time.every 15000 (\_ -> Tick)


{-| Whether anything about this stop waits.
-}
holds : Model -> Int -> Bool
holds model id =
    List.any (\i -> i.stopId == id) model.items


{-| The stops whose outcome is recorded but not sent.
-}
waiting : Model -> List Item
waiting model =
    List.filter (\i -> i.action == "complete") model.items


{-| The server's run sheet with the arrivals that wait: the driver goes on from there.
-}
apply : Model -> Sheet -> Sheet
apply model sheet =
    let
        arrived =
            List.filter (\i -> i.action == "arrive") model.items |> List.map .stopId
    in
    { sheet
        | stops =
            List.map
                (\stop ->
                    if stop.status == "pending" && List.member stop.id arrived then
                        { stop | status = "arrived", version = stop.version + 1 }

                    else
                        stop
                )
                sheet.stops
    }
