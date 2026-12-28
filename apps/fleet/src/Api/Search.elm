module Api.Search exposing (Hit, decoder, find, path)

{-| `GET /api/search?q=`: orders, customers, routes, drivers and vehicles the person may read.
-}

import Api
import Json.Decode as D exposing (Decoder)
import Klar.Remote as Remote
import Route exposing (Route)
import Url.Builder


type alias Hit =
    { kind : String, id : Int, title : String, hint : String, variant : String, status : String }


find : String -> (Result Remote.Problem (List Hit) -> msg) -> Cmd msg
find text toMsg =
    Api.get (Url.Builder.absolute [ "api", "search" ] [ Url.Builder.string "q" text ]) decoder toMsg


decoder : Decoder (List Hit)
decoder =
    D.field "items"
        (D.list
            (D.map6 Hit
                (D.field "kind" D.string)
                (D.field "id" D.int)
                (D.field "title" D.string)
                (D.field "hint" D.string)
                (D.field "type" D.string)
                (D.field "status" D.string)
            )
        )


path : Hit -> Route
path hit =
    case hit.kind of
        "order" ->
            Route.OrderShow hit.id

        "customer" ->
            Route.CustomerShow hit.id

        "route" ->
            Route.RouteShow hit.id

        "driver" ->
            Route.DriverShow hit.id

        "vehicle" ->
            Route.VehicleShow hit.id

        _ ->
            Route.NotFound
