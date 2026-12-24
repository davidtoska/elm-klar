module Api.Import exposing (Plan, Row, get, headers, rowProblems, samples, send)

{-| The price import (H42): the plan the server made of a file, and what the page reads in the file
itself to let a person choose the columns. The server reads the file for real.
-}

import Api exposing (Failure)
import Api.Records exposing (Outcome)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Row =
    { row : Int, sku : String, title : String, before : Int, after : Int, currency : String }


{-| `needs` says who must commit when the prices need an approval, else it is empty.
-}
type alias Plan =
    { id : String, revision : Int, rows : List Row, unchanged : Int, count : Int, up : Int, down : Int, needs : String }


decoder : Decoder Plan
decoder =
    D.map8 Plan
        (D.at [ "record", "id" ] D.string)
        (D.at [ "record", "revision" ] D.int)
        (D.at [ "record", "data", "rows" ] (D.list rowDecoder))
        (D.at [ "record", "data", "unchanged" ] D.int)
        (D.at [ "record", "data", "count" ] D.int)
        (D.at [ "record", "data", "up" ] D.int)
        (D.at [ "record", "data", "down" ] D.int)
        (D.at [ "view", "needs" ] D.string)


rowDecoder : Decoder Row
rowDecoder =
    D.map6 Row
        (D.field "row" D.int)
        (D.field "sku" D.string)
        (D.field "title" D.string)
        (D.field "before" D.int)
        (D.field "after" D.int)
        (D.field "currency" D.string)


get : (String -> String) -> String -> (Result Failure Plan -> msg) -> Cmd msg
get scope id toMsg =
    Api.get (scope ("imports/" ++ id)) decoder toMsg


{-| A command on an import, or `create` with `id` empty.
-}
send : (String -> String) -> { key : String, id : String, revision : Int, action : String, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope
            (if command.id == "" then
                "imports"

             else
                "imports/" ++ command.id ++ "/commands"
            )
        )
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


{-| The names in the first line, as the server divides it: by the character it has most of.
-}
headers : String -> List String
headers text =
    String.lines text |> List.head |> Maybe.map (cells (delimiter text)) |> Maybe.withDefault [] |> List.filter ((/=) "")


{-| The first values of a column, to recognize it by.
-}
samples : String -> String -> List String
samples text name =
    let
        divided =
            String.left 4000 text |> String.lines |> List.take 4 |> List.map (cells (delimiter text))

        at =
            divided |> List.head |> Maybe.withDefault [] |> List.indexedMap Tuple.pair |> List.filter (\( _, h ) -> h == name) |> List.head |> Maybe.map Tuple.first
    in
    case at of
        Just index ->
            divided |> List.drop 1 |> List.filterMap (List.drop index >> List.head) |> List.filter ((/=) "")

        Nothing ->
            []


delimiter : String -> String
delimiter text =
    let
        first =
            String.lines text |> List.head |> Maybe.withDefault ""

        times mark =
            List.length (String.indexes mark first)
    in
    List.foldl
        (\mark best ->
            if times mark > times best then
                mark

            else
                best
        )
        ","
        [ ";", "\t" ]


{-| One line in cells; a cell in quotation marks may hold the dividing character.
-}
cells : String -> String -> List String
cells mark line =
    let
        step part ( done, open ) =
            case open of
                Just start ->
                    if closes part then
                        ( (start ++ mark ++ part) :: done, Nothing )

                    else
                        ( done, Just (start ++ mark ++ part) )

                Nothing ->
                    if closes part then
                        ( done, Just part )

                    else
                        ( part :: done, Nothing )

        closes part =
            modBy 2 (List.length (String.indexes "\"" part)) == 1

        ( all, rest ) =
            line |> String.split mark |> List.foldl step ( [], Nothing )
    in
    (Maybe.map (\open -> open :: all) rest |> Maybe.withDefault all)
        |> List.reverse
        |> List.map (String.trim >> unquote >> String.replace "\u{FEFF}" "")


unquote : String -> String
unquote text =
    if String.startsWith "\"" text && String.endsWith "\"" text && String.length text > 1 then
        String.slice 1 -1 text |> String.replace "\"\"" "\""

    else
        text


{-| The rows a refusal names, in the order of the file.
-}
rowProblems : Dict String String -> List ( Int, String )
rowProblems fields =
    Dict.toList fields
        |> List.filterMap
            (\( key, message ) ->
                if String.startsWith "row:" key then
                    String.dropLeft 4 key |> String.toInt |> Maybe.map (\row -> ( row, message ))

                else
                    Nothing
            )
        |> List.sortBy Tuple.first
