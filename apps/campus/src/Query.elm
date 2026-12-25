module Query exposing (param, tab, withTab)

{-| The small things a page keeps in its address beside a list's own query: one named value, and the open
tab (`/students/12?tab=notes`), so that a reload and a shared link open the same view.
-}

import Url


{-| The value of `name` in `a=1&name=value`.
-}
param : String -> String -> Maybe String
param name query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ key, value ] ->
                        if key == name then
                            Url.percentDecode value

                        else
                            Nothing

                    _ ->
                        Nothing
            )
        |> List.head


{-| The tab the address names, else the first of the page's tabs.
-}
tab : ( tab, List ( String, tab ) ) -> String -> tab
tab ( first, others ) query =
    param "tab" query
        |> Maybe.andThen (\name -> others |> List.filter (\( key, _ ) -> key == name) |> List.head)
        |> Maybe.map Tuple.second
        |> Maybe.withDefault first


{-| The address of the page with this tab open. The first tab is the page's own address.
-}
withTab : ( tab, List ( String, tab ) ) -> tab -> String -> String
withTab ( _, others ) open address =
    others
        |> List.filter (\( _, value ) -> value == open)
        |> List.head
        |> Maybe.map (\( name, _ ) -> address ++ "?tab=" ++ name)
        |> Maybe.withDefault address
