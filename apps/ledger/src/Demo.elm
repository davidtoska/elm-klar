module Demo exposing (User, fetchIf, menuItem, switch)

{-| The demo facility of COMMON 1.5 after sign-in: the demo users (`GET /api/demo-users`) and
the switch to one of them without a password (`POST /api/demo-session`). Both routes exist only
when the server runs with `--demo`; the session says so.
-}

import Api.Session
import Copy
import Copy.Shell as Shell
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote
import Transport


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
fetchIf : Bool -> (Result Remote.Problem (List User) -> msg) -> Cmd msg
fetchIf demo toMsg =
    if demo then
        Transport.sendPlain (KlarApi.get "/api/demo-users" decoder) toMsg

    else
        Cmd.none


{-| Sign in as another demo user. It takes no Idempotency-Key, like sign-in.
-}
switch : Locale -> String -> (Result Remote.Problem Api.Session.Session -> msg) -> Cmd msg
switch locale email =
    KlarApi.query "/api/demo-session" (Encode.object [ ( "email", Encode.string email ) ]) Api.Session.sessionDecoder
        |> Transport.send locale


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
