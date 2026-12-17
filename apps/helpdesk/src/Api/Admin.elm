module Api.Admin exposing (Person, Roles, Saved, person, queues, roles, saved)

{-| What the user administration reads: a person with the numbers the screens show, and
the roles with their permissions (`GET /api/roles`).
-}

import Json.Decode as D exposing (Decoder)


type alias Person =
    { id : Int
    , email : String
    , name : String
    , role : String
    , active : Bool
    , version : Int
    , availability : String
    , capacity : Int
    , activeTickets : Int
    , queues : List { id : Int, name : String }
    }


{-| A saved person and how many open tickets went back to their queues.
-}
type alias Saved =
    { person : Person, unassigned : Int }


type alias Roles =
    { roles : List { name : String, permissions : List String }
    , permissions : List String
    }


person : Decoder Person
person =
    D.map8
        (\id email name role active version availability capacity ->
            Person id email name role active version availability capacity 0 []
        )
        (D.field "id" D.int)
        (D.field "email" D.string)
        (D.field "name" D.string)
        (D.field "role" D.string)
        (D.field "active" D.bool)
        (D.field "version" D.int)
        (D.field "availability" D.string)
        (D.field "capacity" D.int)
        |> D.andThen
            (\partial ->
                D.map2 (\tickets qs -> { partial | activeTickets = tickets, queues = qs })
                    (D.field "activeTickets" D.int)
                    (D.field "queues" (D.list (D.map2 (\id name -> { id = id, name = name }) (D.field "id" D.int) (D.field "name" D.string))))
            )


saved : Decoder Saved
saved =
    D.map2 Saved person (D.oneOf [ D.field "unassigned" D.int, D.succeed 0 ])


queues : Decoder (List { id : Int, name : String })
queues =
    D.field "items" (D.list (D.map2 (\id name -> { id = id, name = name }) (D.field "id" D.int) (D.field "name" D.string)))


roles : Decoder Roles
roles =
    D.map2 Roles
        (D.field "roles" (D.list (D.map2 (\name permissions -> { name = name, permissions = permissions }) (D.field "name" D.string) (D.field "permissions" (D.list D.string)))))
        (D.field "permissions" (D.list (D.field "name" D.string)))
