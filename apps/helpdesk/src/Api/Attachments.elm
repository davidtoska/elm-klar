module Api.Attachments exposing (Attachment, decoder, path, remove, upload)

{-| The files of a ticket (S41): one request per file (`POST /api/attachments`), a download
address, and the removal of a file that is not sent yet.
-}

import Api
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Transport


type alias Attachment =
    { id : Int, name : String, mime : String, size : Int }


decoder : Decoder Attachment
decoder =
    D.map4 Attachment (D.field "id" D.int) (D.field "name" D.string) (D.field "mime" D.string) (D.field "size" D.int)


path : Int -> String
path id =
    "/api/attachments/" ++ String.fromInt id


{-| Send one file, for a ticket's reply box or (without a ticket) for the new-ticket form.
A repeat with the same key and the same file answers the stored file.
-}
upload : Locale -> { key : String, tracker : String, ticket : Maybe Int, file : File } -> (Result Remote.Problem Attachment -> msg) -> Cmd msg
upload l options toMsg =
    let
        ticket =
            case options.ticket of
                Just id ->
                    [ Http.stringPart "ticketId" (String.fromInt id) ]

                Nothing ->
                    []
    in
    Transport.upload l
        { url = "/api/attachments", key = options.key, tracker = options.tracker, parts = ticket ++ [ Http.filePart "file" options.file ] }
        decoder
        toMsg


remove : Locale -> Int -> (KlarApi.Reply () -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
remove l id =
    Api.write l { method = "DELETE", url = path id, body = Nothing } Api.empty
