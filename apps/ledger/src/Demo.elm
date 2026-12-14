module Demo exposing (User, fetchIf, menuItem, switch)

{-| The demo facility of COMMON 1.5 after sign-in: the demo users (`GET /api/demo-users`) and
the switch to one of them without a password (`POST /api/demo-session`). Both routes exist only
when the server runs with `--demo`; the session says so.
-}

import Api
import Api.Session
import Copy
import Copy.Shell as Shell
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu


type alias User =
    { name : String
    , email : String
    , role : String
    , active : Bool
    }


decoder : Decoder (List User)
decoder =
    Decode.field "items"
        (Decode.list
            (Decode.map4 User
                (Decode.field "name" Decode.string)
                (Decode.field "email" Decode.string)
                (Decode.field "role" Decode.string)
                (Decode.field "active" Decode.bool)
            )
        )


{-| The demo users, when the session says the server runs with `--demo`.
-}
fetchIf : Bool -> (Result Api.Failure (List User) -> msg) -> Cmd msg
fetchIf demo toMsg =
    if demo then
        Api.request { method = "GET", path = "/api/demo-users", key = "", body = Nothing, decoder = decoder, toMsg = toMsg }

    else
        Cmd.none


{-| Sign in as another demo user. It takes no Idempotency-Key, like sign-in.
-}
switch : String -> (Result Api.Failure Api.Session.Session -> msg) -> Cmd msg
switch email toMsg =
    Api.request
        { method = "POST"
        , path = "/api/demo-session"
        , key = ""
        , body = Just (Encode.object [ ( "email", Encode.string email ) ])
        , decoder = Api.Session.sessionDecoder
        , toMsg = toMsg
        }


{-| The user menu's "Switch demo user": a submenu of the active demo users, the signed-in one
marked. Nothing when the session is not a demo or the list has not arrived.
-}
menuItem : Locale -> (String -> msg) -> String -> List User -> List (Menu.Item msg)
menuItem locale toMsg current users =
    case List.filter .active users of
        [] ->
            []

        active ->
            [ Menu.submenu (Shell.switchDemoUser locale)
                (List.map
                    (\user ->
                        Menu.radioItem (user.name ++ " (" ++ Copy.roleName locale user.role ++ ")") (user.email == current) (toMsg user.email)
                    )
                    active
                )
            ]
