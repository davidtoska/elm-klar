module ListAddress exposing (opened)

{-| A list whose query stands in the address. The route coming to its page asks once
(`opened`); an address change while the page stays open, the list's own included, goes to
`ServerList.fromQueryString`, which asks only when the address says something new.
-}

import Klar.Remote as Remote
import Klar.ServerList as ServerList


{-| The page opens at this query: rows already shown for it are refreshed, another query is
read from the address.
-}
opened : String -> ServerList.State id row -> ServerList.Step id row
opened query list =
    if ServerList.toQueryString list == query && not (Remote.isFailed (ServerList.rows list)) && Remote.toMaybe (ServerList.rows list) /= Nothing then
        ServerList.refresh list

    else
        let
            fromAddress =
                ServerList.fromQueryString query list
        in
        if List.isEmpty fromAddress.requests then
            ServerList.refresh fromAddress.state

        else
            fromAddress
