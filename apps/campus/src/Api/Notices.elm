module Api.Notices exposing
    ( Notice
    , Saved
    , noticeDecoder
    , previewDecoder
    , savedDecoder
    )

{-| The types and decoders of absence notices (S13): a row of the list, the answer of saving one
and the preview sentence's number. No transport here.
-}

import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)


type alias Notice =
    { id : Int
    , version : Int
    , studentId : Int
    , student : String
    , number : String
    , group : String
    , from : String
    , to : String
    , reason : String
    , text : String
    , source : String
    , reportedBy : String
    , recordedBy : String
    }


{-| What saving or deleting answers: the notice (none after a delete) and how many marks changed.
-}
type alias Saved =
    { notice : Maybe Notice, marksChanged : Int }


noticeDecoder : Decoder Notice
noticeDecoder =
    Decode.succeed Notice
        |> req "id" Decode.int
        |> req "version" Decode.int
        |> req "studentId" Decode.int
        |> req "student" Decode.string
        |> req "number" Decode.string
        |> req "group" Decode.string
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "reason" Decode.string
        |> req "text" Decode.string
        |> req "source" Decode.string
        |> req "reportedBy" Decode.string
        |> req "recordedBy" Decode.string


savedDecoder : Decoder Saved
savedDecoder =
    Decode.map2 Saved
        (Decode.oneOf [ Decode.field "notice" (Decode.map Just noticeDecoder), Decode.succeed Nothing ])
        (Decode.field "marksChanged" Decode.int)


previewDecoder : Decoder Int
previewDecoder =
    Decode.field "marksChanged" Decode.int
