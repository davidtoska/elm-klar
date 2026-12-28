module Klar.ServerList.Address exposing (..)

{-| The text of the address of a `Klar.ServerList`: sort, filters and parameters
as they are written into and read from a query string. Not exposed.
-}

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Internal as Internal
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder.Support as Support
import Klar.Table as Table
import Url


{-| Two rules that filter the same way as an address says them: without node ids, and
every empty rule as one (`toQueryString` writes none of them).
-}
sameRule : Rule -> Rule -> Bool
sameRule a b =
    (Rule.isEmpty a && Rule.isEmpty b) || Support.same a b


{-| The largest page size an address can ask for; a larger one counts as missing.
-}
maxPageSize : Int
maxPageSize =
    500


sortText : ( Table.ColumnId, Table.Direction ) -> String
sortText ( column, direction ) =
    let
        name =
            Internal.percentEncode (Table.columnName column)

        -- a name that starts with "-" must not read as descending
        safe =
            if String.startsWith "-" name then
                "%2D" ++ String.dropLeft 1 name

            else
                name
    in
    case direction of
        Table.Descending ->
            "-" ++ safe

        Table.Ascending ->
            safe


parseSort : String -> List ( Table.ColumnId, Table.Direction )
parseSort value =
    String.split "," value
        |> List.filterMap
            (\part ->
                if String.startsWith "-" part then
                    decode (String.dropLeft 1 part) |> Maybe.map (\name -> ( Table.columnId name, Table.Descending ))

                else
                    decode part |> Maybe.map (\name -> ( Table.columnId name, Table.Ascending ))
            )
        |> List.filter (\( column, _ ) -> Table.columnName column /= "")


filtersText : Table.Query -> String
filtersText q =
    Table.encodeQuery q
        |> Decode.decodeValue (Decode.field "filters" Decode.value)
        |> Result.map (Encode.encode 0)
        |> Result.withDefault "[]"


parseFilters : String -> List ( Table.ColumnId, Table.Filter )
parseFilters value =
    case Decode.decodeString (Decode.list Decode.value) value of
        Ok filters ->
            Encode.object [ ( "filters", Encode.list identity filters ) ]
                |> Decode.decodeValue Table.queryDecoder
                |> Result.map .filters
                |> Result.withDefault []

        Err _ ->
            []


parseParams : String -> List ( String, String )
parseParams text =
    (if String.startsWith "?" text then
        String.dropLeft 1 text

     else
        text
    )
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.indexes "=" pair of
                    at :: _ ->
                        Just ( String.left at pair, String.dropLeft (at + 1) pair )

                    [] ->
                        if String.isEmpty pair then
                            Nothing

                        else
                            Just ( pair, "" )
            )


decode : String -> Maybe String
decode value =
    Url.percentDecode (String.replace "+" " " value)


{-| The parameters a list writes into the address itself.
-}
reservedParams : List String
reservedParams =
    [ "view", "search", "sort", "rule", "filters", "page", "size" ]


{-| The pairs of `given` with a declared name and a value, sorted, each once.
-}
ownParams : List String -> List ( String, String ) -> List ( String, String )
ownParams names given =
    given
        |> List.filter (\( name, value ) -> value /= "" && List.member name names)
        |> List.sort
        |> dropRepeats


dropRepeats : List a -> List a
dropRepeats items =
    case items of
        first :: ((second :: _) as rest) ->
            if first == second then
                dropRepeats rest

            else
                first :: dropRepeats rest

        _ ->
            items
