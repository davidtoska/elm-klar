module Api.Csv exposing (get, url)

{-| The CSV file of a list: the list's own search, sort and filters, and no page.
-}

import Json.Decode as Decode
import Klar.Api as KlarApi
import Klar.Remote exposing (Problem)
import Klar.Table as Table
import Transport
import Url.Builder as Builder


{-| `url "events" filters query` is `api/events/export.csv?...`.
-}
url : String -> List ( String, String ) -> Table.Query -> String
url list filters query =
    Builder.relative [ "api", list, "export.csv" ]
        (KlarApi.queryParams query ++ List.map (\( name, value ) -> Builder.string name value) filters)


{-| Every matching row as a CSV text (the server guards a cell that starts with `=`).
-}
get : (Result Problem String -> msg) -> String -> Cmd msg
get toMsg address =
    Transport.send { method = "GET", url = address, headers = [], body = Nothing, read = read } toMsg


{-| The answer is no JSON when it went well, and as every other one when it did not.
-}
read : KlarApi.Answer -> Result Problem String
read answer =
    case answer of
        KlarApi.Answered status text ->
            if status >= 200 && status < 300 then
                Ok text

            else
                refused answer

        _ ->
            refused answer


refused : KlarApi.Answer -> Result Problem String
refused =
    KlarApi.read (Decode.fail "no file")
