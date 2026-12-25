module Api.Releases exposing
    ( Detail
    , Release
    , detailDecoder
    , draftDecoder
    , listDecoder
    , planned
    , releaseDecoder
    )

{-| Releases as the server answers them.
-}

import Api exposing (Issue)
import Json.Decode as D exposing (Decoder)
import Time


type alias Release =
    { id : Int
    , projectId : Int
    , projectKey : String
    , name : String
    , state : String
    , targetDate : String
    , releasedAt : Maybe Time.Posix
    , notes : String
    , version : Int
    , issueCount : Int
    , doneCount : Int
    , points : Int
    , donePoints : Int
    , archived : Bool
    }


type alias Detail =
    { release : Release, issues : List Issue, truncated : Bool }


planned : Release -> Bool
planned r =
    r.state == "planned"


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


releaseDecoder : Decoder Release
releaseDecoder =
    D.succeed Release
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "projectId" D.int)
        |> andMap (D.field "projectKey" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "state" D.string)
        |> andMap (D.field "targetDate" D.string)
        |> andMap (D.field "releasedAt" (D.nullable Api.momentDecoder))
        |> andMap (D.field "notes" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "issueCount" D.int)
        |> andMap (D.field "doneCount" D.int)
        |> andMap (D.field "points" D.int)
        |> andMap (D.field "donePoints" D.int)
        |> andMap (D.field "archived" D.bool)


listDecoder : Decoder (List Release)
listDecoder =
    D.field "items" (D.list releaseDecoder)


detailDecoder : Decoder Detail
detailDecoder =
    D.map3 Detail
        releaseDecoder
        (D.field "issues" (D.list Api.issueDecoder))
        (D.field "truncated" D.bool)


draftDecoder : Decoder String
draftDecoder =
    D.field "markdown" D.string
