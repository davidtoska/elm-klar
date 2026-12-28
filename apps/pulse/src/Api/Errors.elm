module Api.Errors exposing (Deploy, Detail, Frame, Hour, Incident, Row, Share, bulk, detailDecoder, get, patch, rowDecoder)

{-| The error group routes (screen 29).
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Time


type alias Row =
    { id : Int
    , title : String
    , culprit : String
    , level : String
    , service : { key : String, name : String, team : String }
    , status : String
    , inNextDeploy : Bool
    , regressed : Bool
    , assignee : Maybe ( Int, String )
    , events : Int
    , firstSeen : Time.Posix
    , lastSeen : Time.Posix
    , version : Int
    , days : List Float
    }


type alias Deploy =
    { versionTag : String, authorName : String, at : Time.Posix }


type alias Frame =
    { function : String, file : String, line : Int, inApp : Bool }


type alias Hour =
    { at : Time.Posix, events : Float, deploys : Float }


type alias Share =
    { name : String, n : Float }


type alias Incident =
    { number : Int, title : String, severity : String, status : String }


type alias Detail =
    { row : Row
    , frames : List Frame
    , introduced : Maybe Deploy
    , regressedBy : Maybe Deploy
    , regressedAt : Maybe Time.Posix
    , hours : List Hour
    , byHost : List Share
    , byVersion : List Share
    , newest : Maybe ( String, D.Value )
    , incidents : List Incident
    }


and : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
and =
    D.map2 (|>)


rowDecoder : D.Decoder Row
rowDecoder =
    D.succeed Row
        |> and (D.field "id" D.int)
        |> and (D.field "title" D.string)
        |> and (D.field "culprit" D.string)
        |> and (D.field "level" D.string)
        |> and (D.map3 (\key name team -> { key = key, name = name, team = team }) (D.field "serviceKey" D.string) (D.field "serviceName" D.string) (D.field "teamKey" D.string))
        |> and (D.field "status" D.string)
        |> and (D.field "inNextDeploy" D.bool)
        |> and (D.field "regressed" D.bool)
        |> and (D.map2 (\id name -> Maybe.map (\i -> ( i, name )) id) (D.field "assigneeId" (D.nullable D.int)) (D.field "assigneeName" D.string))
        |> and (D.field "events" D.int)
        |> and (D.field "firstSeen" Api.moment)
        |> and (D.field "lastSeen" Api.moment)
        |> and (D.field "version" D.int)
        |> and (D.field "days" (D.list D.float))


deployDecoder : D.Decoder Deploy
deployDecoder =
    D.map3 Deploy (D.field "versionTag" D.string) (D.field "authorName" D.string) (D.field "at" Api.moment)


shareDecoder : D.Decoder Share
shareDecoder =
    D.map2 Share (D.field "name" D.string) (D.field "n" D.float)


detailDecoder : D.Decoder Detail
detailDecoder =
    D.succeed Detail
        |> and rowDecoder
        |> and (D.field "frames" (D.list (D.map4 Frame (D.field "function" D.string) (D.field "file" D.string) (D.field "line" D.int) (D.field "inApp" D.bool))))
        |> and (D.field "introduced" (D.nullable deployDecoder))
        |> and (D.field "regressedBy" (D.nullable deployDecoder))
        |> and (D.field "regressedAt" (D.nullable Api.moment))
        |> and (D.field "hours" (D.list (D.map3 Hour (D.field "at" Api.moment) (D.field "events" D.float) (D.field "deploys" D.float))))
        |> and (D.field "byHost" (D.list shareDecoder))
        |> and (D.field "byVersion" (D.list shareDecoder))
        |> and (D.field "newest" (D.nullable (D.map2 Tuple.pair (D.field "message" D.string) D.value)))
        |> and
            (D.field "incidents"
                (D.list (D.map4 Incident (D.field "number" D.int) (D.field "title" D.string) (D.field "severity" D.string) (D.field "status" D.string)))
            )


get : Locale -> Int -> (Result Remote.Problem Detail -> msg) -> Cmd msg
get l id toMsg =
    Api.get l ("/errors/" ++ String.fromInt id) detailDecoder toMsg


{-| One decision about a group, over the version it was read at.
-}
patch : Locale -> Row -> List ( String, E.Value ) -> (KlarApi.Reply Detail -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
patch l row change toMsg =
    Api.send l "PATCH" ("/errors/" ++ String.fromInt row.id) (Just (E.object (( "version", E.int row.version ) :: change))) detailDecoder toMsg


{-| The target is `ids`, or `matching` with the query. The answer is the ids that changed and the status they all had ("" when they differed).
-}
bulk : Locale -> String -> List ( String, E.Value ) -> (KlarApi.Reply ( List Int, String ) -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
bulk l status target toMsg =
    Api.send l "POST" "/errors/bulk" (Just (E.object (( "status", E.string status ) :: target))) (D.map2 Tuple.pair (D.field "done" (D.list D.int)) (D.field "before" D.string)) toMsg
