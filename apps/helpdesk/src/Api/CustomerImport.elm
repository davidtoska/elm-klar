module Api.CustomerImport exposing (Check, Done, Row, check, confirm)

{-| The import of customers from a CSV file (X1): the check of the file, and the yes.
-}

import Api
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Transport


{-| One line of the file. `problems` is empty when the row will be imported.
-}
type alias Row =
    { line : Int, name : String, email : String, org : String, language : String, problems : List String }


type alias Check =
    { id : Int, fileName : String, ready : Int, rows : List Row }


type alias Done =
    { created : Int, skipped : Int }


checkDecoder : Decoder Check
checkDecoder =
    D.map4 Check
        (D.field "id" D.int)
        (D.field "fileName" D.string)
        (D.field "ready" D.int)
        (D.field "rows" (D.list row))


row : Decoder Row
row =
    D.map6 Row
        (D.field "line" D.int)
        (D.field "name" D.string)
        (D.field "email" D.string)
        (D.field "org" D.string)
        (D.field "language" D.string)
        (D.field "problems" (D.list (D.field "message" D.string)))


check : Locale -> String -> File -> (Result Remote.Problem Check -> msg) -> Cmd msg
check l key file =
    Transport.upload l
        { url = "/api/customer-imports", key = key, tracker = "import-" ++ key, parts = [ Http.filePart "file" file ] }
        checkDecoder


confirm : Locale -> Int -> (KlarApi.Reply Done -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
confirm l id =
    Api.write l
        { method = "POST", url = "/api/customer-imports/" ++ String.fromInt id ++ "/confirm", body = Nothing }
        (D.map2 Done (D.field "created" D.int) (D.field "skipped" D.int))
