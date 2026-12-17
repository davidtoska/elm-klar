module Api.Status exposing (Component, Page, Post, Update, getPage, pageDecoder, postDecoder, postForIncident, postUpdate, postsDecoder)

{-| The status page as the server sends it (plan 5.6): the public answer, the posts of one incident
and the public update that creates or extends a post.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Time


type alias Update =
    { at : Time.Posix, state : String, body : String }


type alias Post =
    { id : Int
    , kind : String
    , title : String
    , state : String
    , impact : String
    , startsAt : Time.Posix
    , endsAt : Maybe Time.Posix
    , components : List String
    , updates : List Update
    }


type alias Component =
    { id : Int
    , group : String
    , name : String
    , description : String
    , status : String
    , uptime : Float
    , days : List Int
    }


type alias Page =
    { title : String
    , intro : String
    , status : String
    , now : Time.Posix
    , components : List Component
    , active : List Post
    , scheduled : List Post
    , past : List Post
    }


updateDecoder : D.Decoder Update
updateDecoder =
    D.map3 Update (D.field "at" Api.moment) (D.field "state" D.string) (D.field "body" D.string)


postDecoder : D.Decoder Post
postDecoder =
    D.map8 (\id kind title state impact startsAt endsAt ( components, updates ) -> Post id kind title state impact startsAt endsAt components updates)
        (D.field "id" D.int)
        (D.field "kind" D.string)
        (D.field "title" D.string)
        (D.field "state" D.string)
        (D.field "impact" D.string)
        (D.field "startsAt" Api.moment)
        (D.field "endsAt" (D.nullable Api.moment))
        (D.map2 Tuple.pair
            (D.field "components" (D.list (D.field "name" D.string)))
            (D.field "updates" (D.list updateDecoder))
        )


postsDecoder : D.Decoder (List Post)
postsDecoder =
    D.field "items" (D.list postDecoder)


componentDecoder : D.Decoder Component
componentDecoder =
    D.map7 Component
        (D.field "id" D.int)
        (D.field "group" D.string)
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "status" D.string)
        (D.field "uptimePercent" D.float)
        (D.field "days" (D.list D.int))


pageDecoder : D.Decoder Page
pageDecoder =
    D.map8 Page
        (D.field "title" D.string)
        (D.field "intro" D.string)
        (D.field "status" D.string)
        (D.field "now" Api.moment)
        (D.field "components" (D.list componentDecoder))
        (D.field "active" (D.list postDecoder))
        (D.field "scheduled" (D.list postDecoder))
        (D.field "past" (D.list postDecoder))


{-| The public page; it needs no session and never sends one that the server reads.
-}
getPage : Locale -> (Result Api.Failure Page -> msg) -> Cmd msg
getPage locale =
    Api.get locale "/public/status" pageDecoder


{-| The newest post of an incident, if the public has heard of it.
-}
postForIncident : Locale -> Int -> (Result Api.Failure (Maybe Post) -> msg) -> Cmd msg
postForIncident locale number =
    Api.get locale ("/status-posts?incident=" ++ String.fromInt number) (postsDecoder |> D.map List.head)


postUpdate : Locale -> String -> Int -> { state : String, body : String, impact : Maybe String } -> (Result Api.Failure Post -> msg) -> Cmd msg
postUpdate locale key number request =
    Api.send locale
        "POST"
        ("/incidents/" ++ String.fromInt number ++ "/updates")
        key
        (Just
            (E.object
                (( "state", E.string request.state )
                    :: ( "body", E.string request.body )
                    :: (request.impact |> Maybe.map (\i -> [ ( "impact", E.string i ) ]) |> Maybe.withDefault [])
                )
            )
        )
        postDecoder
