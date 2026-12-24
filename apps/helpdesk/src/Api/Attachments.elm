module Api.Attachments exposing (Attachment, decoder, path, remove, upload)

{-| The files of a ticket (S41): one request per file (`POST /api/attachments`), a download
address, and the removal of a file that is not sent yet.
-}

import Api
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale exposing (Locale)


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
upload : Locale -> { key : String, tracker : String, ticket : Maybe Int, file : File } -> (Result Api.Failure Attachment -> msg) -> Cmd msg
upload l options receive =
    let
        ticket =
            case options.ticket of
                Just id ->
                    [ Http.stringPart "ticketId" (String.fromInt id) ]

                Nothing ->
                    []
    in
    Api.upload l options.key options.tracker "/api/attachments" (ticket ++ [ Http.filePart "file" options.file ]) decoder receive


remove : Locale -> String -> Int -> (Result Api.Failure () -> msg) -> Cmd msg
remove l key id receive =
    Api.write l "DELETE" key (path id) (E.object []) (D.succeed ()) receive
