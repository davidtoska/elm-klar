module Api exposing (Article, Comment, Error, Feed, Profile, User, article, comment, create, empty, feed, get, problem, profile, request, submissionError, user)

import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Task
import Time


type alias Profile =
    { username : String, bio : String, image : String, following : Bool }


type alias User =
    { username : String, email : String, bio : String, image : String }


type alias Article =
    { slug : String, title : String, description : String, body : String, tags : List String, created : String, updated : String, favorited : Bool, favorites : Int, author : Profile }


type alias Comment =
    { id : Int, body : String, created : String, author : Profile }


type alias Feed =
    { articles : List Article, total : Int }


type alias Error =
    { status : Int, problem : Remote.Problem, fields : List Submission.Problem }


nullableText : Decoder String
nullableText =
    D.nullable D.string |> D.map (Maybe.withDefault "")


profile : Decoder Profile
profile =
    D.map4 Profile (D.field "username" D.string) (D.field "bio" nullableText) (D.field "image" nullableText) (D.field "following" D.bool)


user : Decoder User
user =
    D.field "user" (D.map4 User (D.field "username" D.string) (D.field "email" D.string) (D.field "bio" nullableText) (D.field "image" nullableText))


article : Decoder Article
article =
    D.map8 (\slug title description body tags created updated author -> Article slug title description body tags created updated False 0 author)
        (D.field "slug" D.string)
        (D.field "title" D.string)
        (D.field "description" D.string)
        (D.oneOf [ D.field "body" D.string, D.succeed "" ])
        (D.field "tagList" (D.list D.string))
        (D.field "createdAt" D.string)
        (D.field "updatedAt" D.string)
        (D.field "author" profile)
        |> D.andThen (\a -> D.map2 (\liked count -> { a | favorited = liked, favorites = count }) (D.field "favorited" D.bool) (D.field "favoritesCount" D.int))


feed : Decoder Feed
feed =
    D.map2 Feed (D.field "articles" (D.list article)) (D.field "articlesCount" D.int)


comment : Decoder Comment
comment =
    D.map4 Comment (D.field "id" D.int) (D.field "body" D.string) (D.field "createdAt" D.string) (D.field "author" profile)


empty : Decoder ()
empty =
    D.succeed ()


problem : Error -> Remote.Problem
problem =
    .problem


submissionError : Error -> Submission.Error
submissionError error =
    if error.status == 422 then
        Submission.Rejected error.fields

    else
        Submission.Failed error.problem


get : String -> Decoder a -> (Result Error a -> msg) -> Cmd msg
get path decoder receive =
    request "GET" path Nothing decoder receive


request : String -> String -> Maybe E.Value -> Decoder a -> (Result Error a -> msg) -> Cmd msg
request method path body decoder receive =
    if method == "GET" then
        Http.request
            { method = method
            , headers = []
            , url = "/api" ++ path
            , body = Http.emptyBody
            , expect = Http.expectStringResponse receive (resolve decoder)
            , timeout = Just 15000
            , tracker = Nothing
            }

    else
        -- The server wants an Idempotency-Key on every change a browser makes. A change
        -- the user cannot resend from a form gets one made from the method, path and moment.
        Time.now
            |> Task.andThen
                (\now ->
                    Http.task
                        { method = method
                        , headers = [ Http.header "Idempotency-Key" (method ++ path ++ "@" ++ String.fromInt (Time.posixToMillis now)) ]
                        , url = "/api" ++ path
                        , body = Maybe.map Http.jsonBody body |> Maybe.withDefault (Http.stringBody "application/json" "")
                        , resolver = Http.stringResolver (resolve decoder)
                        , timeout = Just 15000
                        }
                )
            |> Task.attempt receive


{-| A create (POST) the user may send again: it carries an `Idempotency-Key`, so the
server answers a repeat of the same key with the first reply instead of creating twice.
-}
create : String -> String -> E.Value -> Decoder a -> (Result Error a -> msg) -> Cmd msg
create key path body decoder receive =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Idempotency-Key" key ]
        , url = "/api" ++ path
        , body = Http.jsonBody body
        , expect = Http.expectStringResponse receive (resolve decoder)
        , timeout = Just 15000
        , tracker = Nothing
        }


resolve : Decoder a -> Http.Response String -> Result Error a
resolve decoder response =
    let
        fail kind status detail fields =
            Err { status = status, problem = Remote.problem kind |> Remote.withDetail detail, fields = fields }
    in
    case response of
        Http.BadUrl_ _ ->
            fail Remote.unknown 0 "The request address is invalid." []

        Http.Timeout_ ->
            fail Remote.timeout 0 "The server took too long. Your draft is still here." []

        Http.NetworkError_ ->
            fail Remote.network 0 "Could not reach the local Go server. Check that it is running, then try again." []

        Http.BadStatus_ metadata body ->
            let
                fields =
                    D.decodeString (D.field "errors" (D.keyValuePairs (D.list D.string))) body
                        |> Result.withDefault []
                        |> List.concatMap (\( key, messages ) -> List.map (Submission.Problem key) messages)

                kind =
                    case metadata.statusCode of
                        401 ->
                            Remote.unauthorized

                        403 ->
                            Remote.forbidden

                        404 ->
                            Remote.notFound

                        422 ->
                            Remote.validation

                        _ ->
                            Remote.server
            in
            fail kind metadata.statusCode (List.map .message fields |> String.join " ") fields

        Http.GoodStatus_ metadata body ->
            D.decodeString decoder
                (if metadata.statusCode == 204 then
                    "null"

                 else
                    body
                )
                |> Result.mapError (\_ -> { status = 0, problem = Remote.problem Remote.unknown |> Remote.withDetail "The server returned an unexpected response.", fields = [] })
