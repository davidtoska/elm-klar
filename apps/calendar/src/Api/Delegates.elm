module Api.Delegates exposing (Delegates, Person, add, fetch, person, remove)

{-| Who keeps the person's calendar for them, and whom the person acts for (E5): `GET`, `POST` and
`DELETE api/delegates`. Every answer is both lists as they are now.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Url


type alias Person =
    { email : String, name : String, title : String }


type alias Delegates =
    { items : List Person, actsFor : List Person }


person : Decoder Person
person =
    Decode.map3 Person
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "title" Decode.string)


decoder : Decoder Delegates
decoder =
    Decode.map2 Delegates
        (Decode.field "items" (Decode.list person))
        (Decode.field "actsFor" (Decode.list person))


fetch : (Result Failure Delegates -> msg) -> Cmd msg
fetch =
    Api.call { method = "GET", path = "api/delegates", key = Nothing, body = Nothing } decoder


add : String -> Request Delegates
add email =
    { method = "POST", path = "api/delegates", body = Encode.object [ ( "email", Encode.string email ) ], decoder = decoder }


{-| Ends the delegation between the person and this address, whichever of the two is the owner.
-}
remove : String -> Request Delegates
remove email =
    { method = "DELETE", path = "api/delegates/" ++ Url.percentEncode email, body = Encode.object [], decoder = decoder }
