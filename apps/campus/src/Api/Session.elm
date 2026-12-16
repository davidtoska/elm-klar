module Api.Session exposing (DemoUser, School, Session, User, ZoneEra, demoUsersDecoder, sessionDecoder)

{-| Who is signed in and what they may do (`GET /api/session`), with the server's clock and the
school's zone (plan 3.3), and the demo users of the sign-in page.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias User =
    { id : Int, email : String, name : String, role : String }


type alias ZoneEra =
    { startMs : Int, offsetMinutes : Int }


type alias School =
    { name : String }


type alias Session =
    { user : User
    , role : String
    , permissions : List String
    , preferences : Decode.Value
    , demo : Bool
    , nowMs : Int
    , zoneName : String
    , eras : List ZoneEra
    , school : School
    , staffId : Maybe Int
    , guardianId : Maybe Int
    , homeroomGroupId : Maybe Int
    , language : Maybe String
    }


type alias DemoUser =
    { name : String, email : String, role : String }


userDecoder : Decoder User
userDecoder =
    Decode.map4 User
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "role" Decode.string)


sessionDecoder : Decoder Session
sessionDecoder =
    Decode.succeed Session
        |> req "user" userDecoder
        |> req "role" Decode.string
        |> req "permissions" (Decode.list Decode.string)
        |> req "preferences" Decode.value
        |> req "demo" Decode.bool
        |> req "nowMs" Decode.int
        |> req "zone" (Decode.field "name" Decode.string)
        |> req "zone" (Decode.field "eras" (Decode.list eraDecoder))
        |> req "school" (Decode.map School (Decode.field "name" Decode.string))
        |> req "staffId" (Decode.nullable Decode.int)
        |> req "guardianId" (Decode.nullable Decode.int)
        |> req "homeroomGroupId" (Decode.nullable Decode.int)
        |> req "language" (Decode.nullable Decode.string)


eraDecoder : Decoder ZoneEra
eraDecoder =
    Decode.map2 ZoneEra (Decode.field "startMs" Decode.int) (Decode.field "offsetMinutes" Decode.int)


demoUsersDecoder : Decoder (List DemoUser)
demoUsersDecoder =
    Decode.list
        (Decode.map3 DemoUser
            (Decode.field "name" Decode.string)
            (Decode.field "email" Decode.string)
            (Decode.field "role" Decode.string)
        )
