module Api.Status exposing
    ( Component
    , NewPost
    , Page
    , Post
    , Update
    , addUpdate
    , createPost
    , getEditorPage
    , getPage
    , pageDecoder
    , postDecoder
    , postForIncident
    , postUpdate
    , postsDecoder
    , savePage
    )

{-| The status page as the server sends it (plan 5.6): the public answer, the posts of one incident,
the public update that creates or extends a post, and what the editor saves (screen 25).
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Update =
    { at : Time.Posix, state : String, body : String }


type alias Post =
    { id : Int
    , incident : Maybe Int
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
    , services : List String
    }


{-| `version` guards the editor's save; the public answer has none and no services either.
-}
type alias Page =
    { title : String
    , intro : String
    , status : String
    , now : Time.Posix
    , components : List Component
    , active : List Post
    , scheduled : List Post
    , past : List Post
    , version : Int
    }


updateDecoder : D.Decoder Update
updateDecoder =
    D.map3 Update (D.field "at" Api.moment) (D.field "state" D.string) (D.field "body" D.string)


postDecoder : D.Decoder Post
postDecoder =
    D.map8 (\( id, incident ) kind title state impact startsAt endsAt ( components, updates ) -> Post id incident kind title state impact startsAt endsAt components updates)
        (D.map2 Tuple.pair (D.field "id" D.int) (D.maybe (D.field "incidentNumber" D.int)))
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
    D.map8 Component
        (D.field "id" D.int)
        (D.field "group" D.string)
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "status" D.string)
        (D.field "uptimePercent" D.float)
        (D.field "days" (D.list D.int))
        (D.oneOf [ D.field "services" (D.list (D.field "key" D.string)), D.succeed [] ])


pageDecoder : D.Decoder Page
pageDecoder =
    D.map8 (\title intro status now components active scheduled ( past, version ) -> Page title intro status now components active scheduled past version)
        (D.field "title" D.string)
        (D.field "intro" D.string)
        (D.field "status" D.string)
        (D.field "now" Api.moment)
        (D.field "components" (D.list componentDecoder))
        (D.field "active" (D.list postDecoder))
        (D.field "scheduled" (D.list postDecoder))
        (D.map2 Tuple.pair (D.field "past" (D.list postDecoder)) (D.oneOf [ D.field "version" D.int, D.succeed 0 ]))


{-| The public page; it needs no session and never sends one that the server reads.
-}
getPage : Locale -> (Result Remote.Problem Page -> msg) -> Cmd msg
getPage locale =
    Api.get locale "/public/status" pageDecoder


{-| The newest post of an incident, if the public has heard of it.
-}
postForIncident : Locale -> Int -> (Result Remote.Problem (Maybe Post) -> msg) -> Cmd msg
postForIncident locale number =
    Api.get locale ("/status-posts?incident=" ++ String.fromInt number) (postsDecoder |> D.map List.head)


postUpdate : Locale -> Int -> { state : String, body : String, impact : Maybe String } -> (KlarApi.Reply Post -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
postUpdate locale number request =
    Api.send locale
        "POST"
        ("/incidents/" ++ String.fromInt number ++ "/updates")
        (Just
            (E.object
                (( "state", E.string request.state )
                    :: ( "body", E.string request.body )
                    :: (request.impact |> Maybe.map (\i -> [ ( "impact", E.string i ) ]) |> Maybe.withDefault [])
                )
            )
        )
        postDecoder


{-| The page for the editor: with its version and the services of each component.
-}
getEditorPage : Locale -> (Result Remote.Problem Page -> msg) -> Cmd msg
getEditorPage locale =
    Api.get locale "/status-page" pageDecoder


savePage : Locale -> E.Value -> (KlarApi.Reply Page -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
savePage locale draft =
    Api.send locale "PUT" "/status-page" (Just draft) pageDecoder


{-| A post without an incident. A maintenance has times and gets its state from them; the rest has a state and an impact.
-}
type alias NewPost =
    { kind : String
    , title : String
    , components : List Int
    , state : Maybe String
    , impact : Maybe String
    , startsAt : Maybe Time.Posix
    , endsAt : Maybe Time.Posix
    , body : String
    }


createPost : Locale -> NewPost -> (KlarApi.Reply Post -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
createPost locale post =
    let
        optional name encode value =
            Maybe.map (\v -> [ ( name, encode v ) ]) value |> Maybe.withDefault []
    in
    Api.send locale
        "POST"
        "/status-posts"
        (Just
            (E.object
                (List.concat
                    [ [ ( "kind", E.string post.kind )
                      , ( "title", E.string post.title )
                      , ( "componentIds", E.list E.int post.components )
                      , ( "body", E.string post.body )
                      ]
                    , optional "state" E.string post.state
                    , optional "impact" E.string post.impact
                    , optional "startsAt" Api.encodeMoment post.startsAt
                    , optional "endsAt" Api.encodeMoment post.endsAt
                    ]
                )
            )
        )
        postDecoder


addUpdate : Locale -> Int -> { state : String, impact : Maybe String, body : String } -> (KlarApi.Reply Post -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
addUpdate locale id update =
    Api.send locale
        "POST"
        ("/status-posts/" ++ String.fromInt id ++ "/updates")
        (Just
            (E.object
                (( "state", E.string update.state )
                    :: ( "body", E.string update.body )
                    :: (update.impact |> Maybe.map (\i -> [ ( "impact", E.string i ) ]) |> Maybe.withDefault [])
                )
            )
        )
        postDecoder
