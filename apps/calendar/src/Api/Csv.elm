module Api.Csv exposing (get, url)

{-| The CSV file of a list: the list's own search, sort and filters, and no page.
-}

import Api
import Dict
import Http
import Klar.Remote exposing (Problem)
import Klar.Table as Table
import Url.Builder as Builder


{-| `url "events" filters query` is `api/events/export.csv?...`.
-}
url : String -> List ( String, String ) -> Table.Query -> String
url list filters query =
    let
        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Builder.string "sort" (Table.columnName column)
                    , Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Builder.string "q" (String.trim query.search) ]
    in
    Builder.relative [ "api", list, "export.csv" ]
        (sort ++ search ++ List.map (\( name, value ) -> Builder.string name value) filters)


{-| Every matching row as a CSV text (the server guards a cell that starts with `=`).
-}
get : (Result Problem String -> msg) -> String -> Cmd msg
get toMsg address =
    let
        failed status code =
            Err { status = status, code = code, message = "", fields = Dict.empty, current = "" }
    in
    Http.request
        { method = "GET"
        , headers = []
        , url = address
        , body = Http.emptyBody
        , expect =
            Http.expectStringResponse (Result.mapError Api.toProblem >> toMsg) <|
                \response ->
                    case response of
                        Http.GoodStatus_ _ body ->
                            Ok body

                        Http.BadStatus_ metadata _ ->
                            failed metadata.statusCode "http"

                        Http.Timeout_ ->
                            failed -1 "timeout"

                        _ ->
                            failed 0 "network"
        , timeout = Just 20000
        , tracker = Nothing
        }
