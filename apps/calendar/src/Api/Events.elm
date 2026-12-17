module Api.Events exposing
    ( Row
    , csv
    , csvUrl
    , fetch
    , filterNames
    , getViews
    , putViews
    , rowDecoder
    , rowId
    )

{-| `GET api/events`, `GET api/events/export.csv` and the saved views of the list
(`api/saved-views/events`). The list is the library's: `ServerList` makes the request
(search, sort, page, the filter bar's rule), this module turns it into an address
and the answer into rows.

The one place that maps the library's `limit` and `offset` to the server's `pageSize`
and `page` is `Api.listUrl`; the one place that maps the filter bar's rule to the
server's parameters is `parameters`, which reads each filter with `Rule.valuesOf`.

-}

import Api
import Api.Occurrences as Occurrences exposing (Occurrence)
import Dict
import Http
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder as Builder


{-| One row of the list: an occurrence, the name of its calendar and whether it overlaps
another busy occurrence of the person.
-}
type alias Row =
    { occurrence : Occurrence
    , calendar : String
    , conflict : Bool
    }


rowId : Row -> String
rowId row =
    Occurrences.key row.occurrence


rowDecoder : Decoder Row
rowDecoder =
    Decode.map3 Row
        Occurrences.occurrenceDecoder
        (Decode.oneOf [ Decode.field "calendar" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "conflict" Decode.bool, Decode.succeed False ])


answerDecoder : Decoder (ServerList.Answer Row)
answerDecoder =
    Decode.map2 ServerList.Answer
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.map Just (Decode.field "total" Decode.int))


{-| The names of the filters that the server reads, and the fields of the filter bar that
carry them.
-}
filterNames : List String
filterNames =
    [ "response", "calendar", "hasRoom", "repeats", "conflict", "organizer", "period" ]


parameters : List (Rule.Field Row) -> Rule.Rule -> List ( String, String )
parameters fields rule =
    filterNames
        |> List.filterMap
            (\name ->
                Rule.valuesOf fields name rule
                    |> Maybe.map (\values -> ( name, String.join "," values ))
            )


{-| One page of the list.
-}
fetch : List (Rule.Field Row) -> ServerList.Request -> (Result Problem (ServerList.Answer Row) -> msg) -> Cmd msg
fetch fields request toMsg =
    Api.call { method = "GET", path = Api.listUrl "events" (parameters fields request.rule) request, key = Nothing, body = Nothing }
        answerDecoder
        (Result.mapError Api.toProblem >> toMsg)


{-| Every matching row as a CSV text (the server guards a cell that starts with `=`).
-}
csv : List (Rule.Field Row) -> { query : Table.Query, rule : Rule.Rule } -> (Result Problem String -> msg) -> Cmd msg
csv fields current toMsg =
    Http.request
        { method = "GET"
        , headers = []
        , url = csvUrl fields current
        , body = Http.emptyBody
        , expect =
            Http.expectStringResponse (Result.mapError Api.toProblem >> toMsg) <|
                \response ->
                    case response of
                        Http.GoodStatus_ _ body ->
                            Ok body

                        Http.BadStatus_ metadata _ ->
                            Err { status = metadata.statusCode, code = "http", message = "", fields = Dict.empty, current = "" }

                        Http.Timeout_ ->
                            Err { status = -1, code = "timeout", message = "", fields = Dict.empty, current = "" }

                        _ ->
                            Err { status = 0, code = "network", message = "", fields = Dict.empty, current = "" }
        , timeout = Just 20000
        , tracker = Nothing
        }


{-| The views the person saved (the built-in ones are the page's own).
-}
getViews : (Result Api.Failure (List SavedView) -> msg) -> Cmd msg
getViews toMsg =
    Api.call { method = "GET", path = "api/saved-views/events", key = Nothing, body = Nothing }
        (Decode.field "views" (Decode.list SavedViews.decoder))
        toMsg


putViews : String -> List SavedView -> (Result Api.Failure () -> msg) -> Cmd msg
putViews key views toMsg =
    Api.call { method = "PUT", path = "api/saved-views/events", key = Just key, body = Just (Encode.object [ ( "views", Encode.list SavedViews.encode views ) ]) }
        (Decode.succeed ())
        toMsg


{-| The address of the CSV: the list's own search, sort and filters, no page.
-}
csvUrl : List (Rule.Field Row) -> { query : Table.Query, rule : Rule.Rule } -> String
csvUrl fields current =
    let
        sort =
            case current.query.sort of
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
            if String.isEmpty (String.trim current.query.search) then
                []

            else
                [ Builder.string "q" (String.trim current.query.search) ]
    in
    Builder.relative [ "api", "events", "export.csv" ]
        (sort ++ search ++ List.map (\( name, value ) -> Builder.string name value) (parameters fields current.rule))
