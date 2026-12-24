module Api.Document exposing (Certificate, Document, certificateDecoder, contentPath, decoder, listDecoder)

{-| Documents (S18b): the row every list shows and what a leave request says about its
medical certificate. The bytes are a download, never part of a list.
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)
import Time


{-| `expiry` is `""` (none), `expired`, `soon` (within 60 days) or `later`; the server says it.
-}
type alias Document =
    { id : Int
    , employeeId : Int
    , employeeName : String
    , category : String
    , title : String
    , fileName : String
    , size : Int
    , expiresOn : String
    , expiry : String
    , forEmployee : Bool
    , uploadedBy : String
    , uploadedAt : Time.Posix
    }


type alias Certificate =
    { items : List Document, canAttach : Bool }


decoder : Decoder Document
decoder =
    D.succeed Document
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "category" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "fileName" D.string)
        |> andMap (D.field "size" D.int)
        |> andMap (D.field "expiresOn" D.string)
        |> andMap (D.field "expiry" D.string)
        |> andMap (D.field "forEmployee" D.bool)
        |> andMap (D.field "uploadedBy" D.string)
        |> andMap (D.field "uploadedAt" Api.moment)


listDecoder : Decoder (List Document)
listDecoder =
    D.field "items" (D.list decoder)


certificateDecoder : Decoder Certificate
certificateDecoder =
    D.map2 Certificate (D.field "items" (D.list decoder)) (D.field "canAttach" D.bool)


contentPath : Int -> String
contentPath id =
    "/api/documents/" ++ String.fromInt id ++ "/content"
