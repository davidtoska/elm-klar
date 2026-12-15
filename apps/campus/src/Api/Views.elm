module Api.Views exposing (bulk, bulkCount, countDecoder, getViews, putViews, viewsDecoder)

{-| Saved views per user and list, and the bulk actions of the students list.
-}

import Api
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.SavedViews as SavedViews exposing (SavedView)


{-| `{ "views": [...] }`, or `null` when the person never saved any.
-}
viewsDecoder : Decoder (Maybe (List SavedView))
viewsDecoder =
    Decode.field "views" (Decode.nullable (Decode.list SavedViews.decoder))


getViews : String -> String -> (Result Api.Failure (Maybe (List SavedView)) -> msg) -> Cmd msg
getViews language list toMsg =
    Api.get language ("/api/saved-views/" ++ list) viewsDecoder toMsg


putViews : String -> String -> String -> List SavedView -> (Result Api.Failure (Maybe (List SavedView)) -> msg) -> Cmd msg
putViews language key list views toMsg =
    Api.request
        { language = language
        , method = "PUT"
        , path = "/api/saved-views/" ++ list
        , key = key
        , body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode views ) ])
        , decoder = viewsDecoder
        , toMsg = toMsg
        }


countDecoder : Decoder Int
countDecoder =
    Decode.field "count" Decode.int


{-| How many students a selection holds, asked of the server (`body` is the selection).
-}
bulkCount : String -> Encode.Value -> (Result Api.Failure Int -> msg) -> Cmd msg
bulkCount language body toMsg =
    Api.request
        { language = language
        , method = "POST"
        , path = "/api/students/bulk/count"
        , key = ""
        , body = Just body
        , decoder = countDecoder
        , toMsg = toMsg
        }


bulk : String -> String -> Encode.Value -> (Result Api.Failure Int -> msg) -> Cmd msg
bulk language key body toMsg =
    Api.request
        { language = language
        , method = "POST"
        , path = "/api/students/bulk"
        , key = key
        , body = Just body
        , decoder = countDecoder
        , toMsg = toMsg
        }
