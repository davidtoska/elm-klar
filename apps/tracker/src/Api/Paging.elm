module Api.Paging exposing (listUrl)

{-| The address of a request for one page of a list.
-}

import Url.Builder


{-| The path and query of a list request. The server says `pageSize`, the table says page
size too; this is the one place that writes the parameters of the paging, sorting and search.
`extra` carries the filters.
-}
listUrl :
    String
    -> { sort : Maybe ( String, Bool ), page : Int, pageSize : Int, search : String }
    -> List Url.Builder.QueryParameter
    -> String
listUrl path request extra =
    Url.Builder.relative [ path ]
        (List.filterMap identity
            [ Maybe.map (\( column, _ ) -> Url.Builder.string "sort" column) request.sort
            , Maybe.map
                (\( _, ascending ) ->
                    Url.Builder.string "dir"
                        (if ascending then
                            "asc"

                         else
                            "desc"
                        )
                )
                request.sort
            , Just (Url.Builder.int "page" request.page)
            , Just (Url.Builder.int "pageSize" request.pageSize)
            , if request.search == "" then
                Nothing

              else
                Just (Url.Builder.string "q" request.search)
            ]
            ++ extra
        )
