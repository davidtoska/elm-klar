module Api.PublicBooking exposing (Booking, Guest, Page, Zone, book, booking, cancel, move, page, slots, slotsOfBooking, slotsOfPage, zones)

{-| The routes of a visitor (E2), who has no session: a booking page by its slug, its free times, and a
booking by the secret of its link.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


type alias Page =
    { slug : String, title : String, description : String, ownerName : String, minutes : Int, place : String, zone : String, first : Date, last : Date }


{-| `token` is there only in the first answer to a booking.
-}
type alias Booking =
    { title : String
    , ownerName : String
    , place : String
    , slug : String
    , startMs : Int
    , endMs : Int
    , zone : String
    , name : String
    , email : String
    , note : String
    , status : String
    , canCancel : Bool
    , canMove : Bool
    , first : Date
    , last : Date
    , token : Maybe String
    }


type alias Guest =
    { name : String, email : String, note : String }


type alias Zone =
    { name : String, offset : Int }


and : String -> Decoder a -> Decoder (a -> b) -> Decoder b
and name decoder =
    Decode.map2 (|>) (Decode.field name decoder)


day : Decoder Date
day =
    Decode.string
        |> Decode.andThen (\iso -> Date.fromIso iso |> Maybe.map Decode.succeed |> Maybe.withDefault (Decode.fail ("not a date: " ++ iso)))


page : String -> (Result Failure Page -> msg) -> Cmd msg
page slug =
    get [ "booking", slug ]
        []
        (Decode.field "item"
            (Decode.succeed Page
                |> and "slug" Decode.string
                |> and "title" Decode.string
                |> and "description" Decode.string
                |> and "ownerName" Decode.string
                |> and "minutes" Decode.int
                |> and "place" Decode.string
                |> and "zone" Decode.string
                |> and "firstDate" day
                |> and "lastDate" day
            )
        )


bookingDecoder : Decoder Booking
bookingDecoder =
    Decode.field "item"
        (Decode.succeed Booking
            |> and "title" Decode.string
            |> and "ownerName" Decode.string
            |> and "place" Decode.string
            |> and "slug" Decode.string
            |> and "startMs" Decode.int
            |> and "endMs" Decode.int
            |> and "zone" Decode.string
            |> and "name" Decode.string
            |> and "email" Decode.string
            |> and "note" Decode.string
            |> and "status" Decode.string
            |> and "canCancel" Decode.bool
            |> and "canMove" Decode.bool
            |> and "firstDate" day
            |> and "lastDate" day
            |> Decode.map2 (|>) (Decode.maybe (Decode.field "token" Decode.string))
        )


booking : String -> (Result Failure Booking -> msg) -> Cmd msg
booking token =
    get [ "bookings", token ] [] bookingDecoder


get : List String -> List Builder.QueryParameter -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get path query =
    Api.call { method = "GET", path = Builder.relative ("api" :: "public" :: path) query, key = Nothing, body = Nothing }


{-| Where free times are asked for: for a new booking, or to move one (its own time does not count).
-}
slotsOfPage : String -> List String
slotsOfPage slug =
    [ "booking", slug, "slots" ]


slotsOfBooking : String -> List String
slotsOfBooking token =
    [ "bookings", token, "slots" ]


slots : List String -> { from : Date, to : Date } -> String -> (Result Failure (List Int) -> msg) -> Cmd msg
slots path days zone =
    get path
        [ Builder.string "from" (Date.toIso days.from), Builder.string "to" (Date.toIso days.to), Builder.string "zone" zone ]
        (Decode.field "items" (Decode.list Decode.int))


zones : (Result Failure (List Zone) -> msg) -> Cmd msg
zones =
    Api.call { method = "GET", path = "api/zones", key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list (Decode.map2 Zone (Decode.field "name" Decode.string) (Decode.field "offsetNowMinutes" Decode.int))))


book : String -> { startMs : Int, zone : String } -> Guest -> Request Booking
book slug at guest =
    write [ "booking", slug, "book" ]
        [ ( "startMs", Encode.int at.startMs )
        , ( "zone", Encode.string at.zone )
        , ( "name", Encode.string guest.name )
        , ( "email", Encode.string guest.email )
        , ( "note", Encode.string guest.note )
        ]


cancel : String -> Request Booking
cancel token =
    write [ "bookings", token, "cancel" ] []


move : String -> { startMs : Int, zone : String } -> Request Booking
move token at =
    write [ "bookings", token, "move" ] [ ( "startMs", Encode.int at.startMs ), ( "zone", Encode.string at.zone ) ]


write : List String -> List ( String, Encode.Value ) -> Request Booking
write path fields =
    { method = "POST", path = Builder.relative ("api" :: "public" :: path) [], body = Encode.object fields, decoder = bookingDecoder }
