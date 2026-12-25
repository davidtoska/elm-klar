module Api.Delegates exposing (Delegates, Person, Side(..), add, fetch, person, remove)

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


{-| Whose calendar a delegation is about: the person's own, or that of somebody they act for. Two people
may be each other's delegates.
-}
type Side
    = Own
    | Others


{-| Ends the delegation between the person and this address.
-}
remove : Side -> String -> Request Delegates
remove side email =
    { method = "DELETE"
    , path =
        "api/delegates/"
            ++ Url.percentEncode email
            ++ (case side of
                    Own ->
                        "?side=own"

                    Others ->
                        "?side=others"
               )
    , body = Encode.object []
    , decoder = decoder
    }
