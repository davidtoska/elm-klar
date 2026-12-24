module Api.Postmortems exposing
    ( ActionItem
    , Comment
    , Detail
    , Person
    , Review
    , Row
    , comment
    , decoder
    , detailDecoder
    , itemDecoder
    , load
    , publish
    , requestReview
    , resolveComment
    , review
    , start
    )

{-| Postmortems as the server sends them (plan X3): the list row, the whole document with its reviews,
comments and action items, and the writes. Every write answers with the document as it is after it.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Time


type alias Person =
    { id : Int, name : String }


type alias Row =
    { id : Int
    , number : Int
    , title : String
    , severity : String
    , service : String
    , teamKey : String
    , teamName : String
    , status : String
    , rootCause : String
    , author : Person
    , openedAt : Time.Posix
    , publishedAt : Maybe Time.Posix
    , openItems : Int
    , version : Int
    }


type alias Review =
    { user : Person, decision : String, comment : String, at : Time.Posix }


type alias Comment =
    { id : Int, parent : Maybe Int, author : Person, body : String, at : Time.Posix, resolved : Bool }


type alias ActionItem =
    { id : Int
    , postmortemId : Int
    , number : Int
    , incident : String
    , team : String
    , title : String
    , owner : Person
    , due : String
    , priority : String
    , status : String
    , reason : String
    , overdue : Bool
    , version : Int
    }


type alias Detail =
    { row : Row
    , body : String
    , durationSeconds : Int
    , ackSeconds : Maybe Int
    , mitigateSeconds : Maybe Int
    , serviceCount : Int
    , reviews : List Review
    , comments : List Comment
    , items : List ActionItem
    , canReview : Bool
    , openThreads : Int
    , timeline : String
    }


andMap : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
andMap value fn =
    D.map2 (\f v -> f v) fn value


person : D.Decoder Person
person =
    D.map2 Person (D.field "id" D.int) (D.field "name" D.string)


decoder : D.Decoder Row
decoder =
    D.succeed Row
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "number" D.int)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "severity" D.string)
        |> andMap (D.at [ "service", "name" ] D.string)
        |> andMap (D.at [ "team", "key" ] D.string)
        |> andMap (D.at [ "team", "name" ] D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "rootCause" D.string)
        |> andMap (D.field "author" person)
        |> andMap (D.field "openedAt" Api.moment)
        |> andMap (D.field "publishedAt" (D.nullable Api.moment))
        |> andMap (D.field "openItems" D.int)
        |> andMap (D.field "version" D.int)


itemDecoder : D.Decoder ActionItem
itemDecoder =
    D.succeed ActionItem
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "postmortemId" D.int)
        |> andMap (D.field "number" D.int)
        |> andMap (D.field "incident" D.string)
        |> andMap (D.field "team" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "owner" person)
        |> andMap (D.field "due" D.string)
        |> andMap (D.field "priority" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "overdue" D.bool)
        |> andMap (D.field "version" D.int)


detailDecoder : D.Decoder Detail
detailDecoder =
    D.succeed Detail
        |> andMap decoder
        |> andMap (D.field "body" D.string)
        |> andMap (D.field "durationSeconds" D.int)
        |> andMap (D.field "ackSeconds" (D.nullable D.int))
        |> andMap (D.field "mitigateSeconds" (D.nullable D.int))
        |> andMap (D.field "serviceCount" D.int)
        |> andMap (D.field "reviews" (D.list (D.map4 Review (D.field "user" person) (D.field "decision" D.string) (D.field "comment" D.string) (D.field "at" Api.moment))))
        |> andMap (D.field "comments" (D.list commentDecoder))
        |> andMap (D.field "actionItems" (D.list itemDecoder))
        |> andMap (D.field "canReview" D.bool)
        |> andMap (D.field "unresolvedThreads" D.int)
        |> andMap (D.field "timeline" D.string)


commentDecoder : D.Decoder Comment
commentDecoder =
    D.map6 Comment
        (D.field "id" D.int)
        (D.field "parentId" (D.nullable D.int))
        (D.field "author" person)
        (D.field "body" D.string)
        (D.field "at" Api.moment)
        (D.field "resolved" D.bool)


path : Int -> String
path id =
    "/postmortems/" ++ String.fromInt id


load : Locale -> Int -> (Result Api.Failure Detail -> msg) -> Cmd msg
load locale id toMsg =
    Api.get locale (path id) detailDecoder toMsg


post : Locale -> String -> String -> List ( String, E.Value ) -> (Result Api.Failure Detail -> msg) -> Cmd msg
post locale key to body toMsg =
    Api.send locale "POST" to key (Just (E.object body)) detailDecoder toMsg


{-| Starts the postmortem of a resolved incident; the answer is the draft.
-}
start : Locale -> String -> Int -> (Result Api.Failure Detail -> msg) -> Cmd msg
start locale key number =
    post locale key ("/incidents/" ++ String.fromInt number ++ "/postmortem") []


requestReview : Locale -> String -> Int -> List Int -> (Result Api.Failure Detail -> msg) -> Cmd msg
requestReview locale key id reviewers =
    post locale key (path id ++ "/request-review") [ ( "reviewerIds", E.list E.int reviewers ) ]


{-| The decision is `approve` or `reject`; a rejection needs the reason.
-}
review : Locale -> String -> Int -> String -> String -> (Result Api.Failure Detail -> msg) -> Cmd msg
review locale key id decision reason =
    post locale key (path id ++ "/review") [ ( "decision", E.string decision ), ( "comment", E.string reason ) ]


publish : Locale -> String -> Int -> (Result Api.Failure Detail -> msg) -> Cmd msg
publish locale key id =
    post locale key (path id ++ "/publish") []


comment : Locale -> String -> Int -> Maybe Int -> String -> (Result Api.Failure Detail -> msg) -> Cmd msg
comment locale key id parent body =
    post locale
        key
        (path id ++ "/comments")
        [ ( "body", E.string body ), ( "parentId", Maybe.map E.int parent |> Maybe.withDefault E.null ) ]


resolveComment : Locale -> String -> Int -> Bool -> (Result Api.Failure Detail -> msg) -> Cmd msg
resolveComment locale key id resolved =
    post locale key ("/postmortem-comments/" ++ String.fromInt id ++ "/resolve") [ ( "resolved", E.bool resolved ) ]
