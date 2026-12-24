module Api.CustomerImport exposing (Check, Done, Row, check, confirm)

{-| The import of customers from a CSV file (X1): the check of the file, and the yes.
-}

import Api
import File exposing (File)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale exposing (Locale)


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


check : Locale -> String -> File -> (Result Api.Failure Check -> msg) -> Cmd msg
check l key file receive =
    Api.upload l key ("import-" ++ key) "/api/customer-imports" [ Http.filePart "file" file ] checkDecoder receive


confirm : Locale -> String -> Int -> (Result Api.Failure Done -> msg) -> Cmd msg
confirm l key id receive =
    Api.write l "POST" key ("/api/customer-imports/" ++ String.fromInt id ++ "/confirm") (E.object []) (D.map2 Done (D.field "created" D.int) (D.field "skipped" D.int)) receive
