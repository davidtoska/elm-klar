module Listing exposing (url)

{-| What every server list of the application shares: the server's own parameters for a
`ServerList.Request`. Search, sort, page and size are the same for every list; the
filters are the choice fields the list's filter bar has (`Rule.valuesOf`).
-}

import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Url.Builder as Builder


{-| `url path fields filterIds extra request`: `fields` are the filter bar's fields and
`filterIds` the ones sent as a parameter of the same name.
-}
url : String -> List (Rule.Field row) -> List String -> List Builder.QueryParameter -> ServerList.Request -> String
url path fields filterIds extra request =
    let
        query =
            request.query

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Builder.string "q" (String.trim query.search) ]

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Builder.string "sort" (Table.columnName column)
                    , Builder.string "dir"
                        (if direction == Table.Ascending then
                            "asc"

                         else
                            "desc"
                        )
                    ]

                [] ->
                    []

        filter name =
            case Rule.valuesOf fields name request.rule of
                Just ((_ :: _) as values) ->
                    [ Builder.string name (String.join "," values) ]

                _ ->
                    []
    in
    Builder.absolute [ "api", path ]
        (Builder.int "page" query.page
            :: Builder.int "pageSize" query.pageSize
            :: search
            ++ sort
            ++ List.concatMap filter filterIds
            ++ extra
        )
