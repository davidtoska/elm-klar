module Api.Admin exposing (Person, Queue, Roles, Saved, Tag, Topic, activePeople, person, queue, queueList, queues, roles, saved, tag, tagList, topic, topicList)

{-| What the user administration reads: a person with the numbers the screens show, and
the roles with their permissions (`GET /api/roles`), and the queues and tags the
administration screens edit.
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


{-| A queue as the administration reads it: the member ids come only to a person who may
manage queues.
-}
type alias Queue =
    { id : Int
    , name : String
    , description : String
    , open : Int
    , restricted : Bool
    , version : Int
    , members : List Int
    }


queue : Decoder Queue
queue =
    D.map7 Queue
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "open" D.int)
        (D.field "restricted" D.bool)
        (D.field "version" D.int)
        (D.field "members" (D.list D.int))


queueList : Decoder (List Queue)
queueList =
    D.field "items" (D.list queue)


{-| A tag with how many tickets carry it.
-}
type alias Tag =
    { id : Int
    , name : String
    , color : String
    , archived : Bool
    , uses : Int
    , version : Int
    }


tag : Decoder Tag
tag =
    D.map6 Tag
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "color" D.string)
        (D.field "archived" D.bool)
        (D.field "uses" D.int)
        (D.field "version" D.int)


tagList : Decoder (List Tag)
tagList =
    D.field "items" (D.list tag)


{-| A contact reason, or a product area when `parentId` is Nothing. `words` and `queueId` are what the
assistant works from; `offered` is False when it or its area is archived.
-}
type alias Topic =
    { id : Int
    , parentId : Maybe Int
    , name : String
    , nameNb : String
    , queueId : Maybe Int
    , words : List String
    , archived : Bool
    , offered : Bool
    , uses : Int
    , version : Int
    }


topic : Decoder Topic
topic =
    let
        with =
            D.map2 (|>)
    in
    D.succeed Topic
        |> with (D.field "id" D.int)
        |> with (D.field "parentId" (D.nullable D.int))
        |> with (D.field "name" D.string)
        |> with (D.field "nameNb" D.string)
        |> with (D.field "queueId" (D.nullable D.int))
        |> with (D.field "words" (D.list D.string))
        |> with (D.field "archived" D.bool)
        |> with (D.field "offered" D.bool)
        |> with (D.field "uses" D.int)
        |> with (D.field "version" D.int)


topicList : Decoder (List Topic)
topicList =
    D.field "items" (D.list topic)


{-| The people who can be put in a queue: active users, from `GET /api/users`.
-}
activePeople : Decoder (List { id : Int, name : String })
activePeople =
    D.field "items"
        (D.list
            (D.map3 (\id name active -> ( active, { id = id, name = name } ))
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.oneOf [ D.field "active" D.bool, D.succeed True ])
            )
        )
        |> D.map (List.filter Tuple.first >> List.map Tuple.second)
