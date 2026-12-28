module Api.Postmortems exposing
    ( ActionItem
    , Comment
    , Detail
    , Person
    , Review
    , Row
    , Summary
    , activePeople
    , bulk
    , changeItem
    , comment
    , decoder
    , detailDecoder
    , itemDecoder
    , load
    , publish
    , requestReview
    , resolveComment
    , review
    , save
    , start
    , summary
    )

{-| Postmortems as the server sends them (plan X3): the list row, the whole document with its reviews,
comments and action items, and the writes. Every write answers with the document as it is after it.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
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


load : Locale -> Int -> (Result Remote.Problem Detail -> msg) -> Cmd msg
load locale id toMsg =
    Api.get locale (path id) detailDecoder toMsg


post : Locale -> String -> List ( String, E.Value ) -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
post locale to body toMsg =
    Api.send locale "POST" to (Just (E.object body)) detailDecoder toMsg


{-| Starts the postmortem of a resolved incident; the answer is the draft.
-}
start : Locale -> Int -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
start locale number =
    post locale ("/incidents/" ++ String.fromInt number ++ "/postmortem") []


requestReview : Locale -> Row -> List Int -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
requestReview locale row reviewers =
    post locale (path row.id ++ "/request-review") [ ( "reviewerIds", E.list E.int reviewers ), Api.seen (String.fromInt row.version) ]


{-| The decision is `approve` or `reject`; a rejection needs the reason.
-}
review : Locale -> Row -> String -> String -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
review locale row decision reason =
    post locale (path row.id ++ "/review") [ ( "decision", E.string decision ), ( "comment", E.string reason ), Api.seen (String.fromInt row.version) ]


publish : Locale -> Int -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
publish locale id =
    post locale (path id ++ "/publish") []


comment : Locale -> Int -> Maybe Int -> String -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
comment locale id parent body =
    post locale
        (path id ++ "/comments")
        [ ( "body", E.string body ), ( "parentId", Maybe.map E.int parent |> Maybe.withDefault E.null ) ]


resolveComment : Locale -> Int -> Bool -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
resolveComment locale id resolved =
    Api.sendAnew locale "POST" ("/postmortem-comments/" ++ String.fromInt id ++ "/resolve") (Just (E.object [ ( "resolved", E.bool resolved ) ])) detailDecoder


{-| Saves the draft with its action items as rows; a row without an id is a new item.
-}
save :
    Locale
    -> { id : Int, version : Int }
    -> { body : String, rootCause : String, items : List { id : Maybe Int, title : String, owner : Int, due : String, priority : String } }
    -> (KlarApi.Reply Detail -> msg)
    -> KlarApi.Keys
    -> ( KlarApi.Keys, Cmd msg )
save locale at values toMsg =
    let
        item i =
            E.object
                [ ( "id", E.int (Maybe.withDefault 0 i.id) )
                , ( "title", E.string i.title )
                , ( "ownerId", E.int i.owner )
                , ( "due", E.string i.due )
                , ( "priority", E.string i.priority )
                ]
    in
    Api.send locale
        "PUT"
        (path at.id)
        (Just
            (E.object
                [ ( "body", E.string values.body )
                , ( "rootCause", E.string values.rootCause )
                , ( "actionItems", E.list item values.items )
                , ( "version", E.int at.version )
                ]
            )
        )
        detailDecoder
        toMsg


type alias Summary =
    { open : Int, overdue : Int, closed : Int }


summary : Locale -> (Result Remote.Problem Summary -> msg) -> Cmd msg
summary locale toMsg =
    Api.get locale
        "/action-items/summary"
        (D.map3 Summary (D.field "open" D.int) (D.field "overdue" D.int) (D.field "closedLast30" D.int))
        toMsg


{-| Changes some fields of one item; the version is the one the person saw.
-}
changeItem : Locale -> ActionItem -> List ( String, E.Value ) -> (KlarApi.Reply ActionItem -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
changeItem locale item changes toMsg =
    Api.send locale
        "PATCH"
        ("/action-items/" ++ String.fromInt item.id)
        (Just (E.object (( "version", E.int item.version ) :: changes)))
        itemDecoder
        toMsg


{-| The answer is the ids that changed.
-}
bulk : Locale -> List ( String, E.Value ) -> (KlarApi.Reply (List Int) -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
bulk locale body toMsg =
    Api.send locale "POST" "/action-items/bulk" (Just (E.object body)) (D.field "done" (D.list D.int)) toMsg


{-| Who may own an action item: everyone active who works with incidents. The company has 64 people, so the
list is whole and the select searches it on the page.
-}
activePeople : Locale -> (Result Remote.Problem (List (Select.Option Int)) -> msg) -> Cmd msg
activePeople locale toMsg =
    let
        option =
            D.map3 (\id name role -> ( Select.option id name, role /= "viewer" ))
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "role" D.string)
    in
    Api.get locale
        "/users?active=1&pageSize=200&sort=name&dir=asc"
        (D.field "items" (D.list option) |> D.map (List.filter Tuple.second >> List.map Tuple.first))
        toMsg
