module Api.Session exposing (DemoUser, Me, User, demoUsersDecoder, meDecoder, sessionBody, userDecoder)

{-| The signed-in person, the demo users and the sign-in body.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Time


type alias User =
    { id : Int, employeeId : Int, email : String, name : String, role : String }


{-| A demo user listed by the server (only when it runs with --demo). The demo
password is `people-<name before the @>-1`, written in the README.
-}
type alias DemoUser =
    { name : String, email : String, role : String }


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    D.list (D.map3 DemoUser (D.field "name" D.string) (D.field "email" D.string) (D.field "role" D.string))


{-| `now` is the clock of the server, which the demo can set to another day. With
`mustChangePassword` the person signed in with a one-time password: the server answers
nothing else until they have chosen their own.
-}
type alias Me =
    { user : User, preferences : D.Value, permissions : List String, demo : Bool, now : Time.Posix, mustChangePassword : Bool }


userDecoder : Decoder User
userDecoder =
    D.map5 User (D.field "id" D.int) (D.field "employeeId" D.int) (D.field "email" D.string) (D.field "name" D.string) (D.field "role" D.string)


meDecoder : Decoder Me
meDecoder =
    D.map6 Me
        (D.field "user" userDecoder)
        (D.field "preferences" D.value)
        (D.field "permissions" (D.list D.string))
        (D.oneOf [ D.field "demo" D.bool, D.succeed False ])
        (D.field "now" (D.map Time.millisToPosix D.int))
        (D.oneOf [ D.field "mustChangePassword" D.bool, D.succeed False ])


sessionBody : String -> String -> E.Value
sessionBody email password =
    E.object [ ( "email", E.string email ), ( "password", E.string password ) ]
