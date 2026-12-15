module Route exposing (Route, href, parse)

{-| Today's fragment routes `#/{org}/{kind}/{record}`. H7 replaces this with the typed
route list of COMMON 1.15.
-}

import Url exposing (Url)


type alias Route =
    { org : String, kind : String, record : String }


parse : Url -> Route
parse url =
    case url.fragment |> Maybe.withDefault "" |> String.split "/" |> List.filter ((/=) "") of
        org :: kind :: record :: _ ->
            Route org kind record

        org :: kind :: _ ->
            Route org kind ""

        _ ->
            Route "harbor" "work" ""


href : Route -> String
href route =
    "#/"
        ++ route.org
        ++ "/"
        ++ route.kind
        ++ (if route.record == "" then
                ""

            else
                "/" ++ route.record
           )
