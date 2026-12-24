module Route.Query exposing (int, text, withQuery)

{-| One value of the query part of an address: `text "q" "q=late+invoice&page=2"`.
-}

import Url


{-| A path with its query part, when there is one.
-}
withQuery : String -> String -> String
withQuery path query =
    if query == "" then
        path

    else
        path ++ "?" ++ query


{-| The value of the first `name=` in the query, decoded.
-}
text : String -> String -> Maybe String
text name query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ key, value ] ->
                        if key == name then
                            Url.percentDecode (String.replace "+" " " value)

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


int : String -> String -> Maybe Int
int name query =
    text name query |> Maybe.andThen String.toInt
