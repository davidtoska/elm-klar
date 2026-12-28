module Api.Door exposing (Booking, Door, bookNow, checkIn, fetch)

{-| The display at the door of a room (E3): `GET api/rooms/<id>/display`, and its two buttons.
-}

import Api
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote exposing (Problem)
import Url.Builder as Builder


{-| A booking of today with the clock on the wall of the room. `title` is empty when it is not for
everybody who passes.
-}
type alias Booking =
    { startMs : Int, endMs : Int, from : String, to : String, title : String, checkedIn : Bool }


{-| `nowMs` is the moment by the clock of the server.
-}
type alias Door =
    { id : String, name : String, site : String, floor : Int, capacity : Int, nowMs : Int, bookings : List Booking }


fetch : String -> (Result Problem Door -> msg) -> Cmd msg
fetch id =
    Api.get
        (path id "display")
        (Decode.map7 Door
            (Decode.at [ "room", "id" ] Decode.string)
            (Decode.at [ "room", "name" ] Decode.string)
            (Decode.at [ "room", "site" ] Decode.string)
            (Decode.at [ "room", "floor" ] Decode.int)
            (Decode.at [ "room", "capacity" ] Decode.int)
            (Decode.field "nowMs" Decode.int)
            (Decode.field "bookings" (Decode.list booking))
        )


booking : Decoder Booking
booking =
    Decode.map6 Booking
        (Decode.field "startMs" Decode.int)
        (Decode.field "endMs" Decode.int)
        (Decode.field "from" Decode.string)
        (Decode.field "to" Decode.string)
        (Decode.field "title" Decode.string)
        (Decode.field "checkedIn" Decode.bool)


{-| The people of the booking that starts then are here.
-}
checkIn : String -> Int -> Api.Write ()
checkIn id startMs =
    { method = "POST", path = path id "checkin", body = Encode.object [ ( "startMs", Encode.int startMs ) ], decoder = Decode.succeed () }


{-| The room for half an hour from now.
-}
bookNow : String -> Api.Write ()
bookNow id =
    { method = "POST", path = path id "book-now", body = Encode.object [], decoder = Decode.succeed () }


path : String -> String -> String
path id last =
    Builder.relative [ "api", "rooms", id, last ] []
