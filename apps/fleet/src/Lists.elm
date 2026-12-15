module Lists exposing (Followed, Setup, answer, follow, quick)

{-| The glue every `ServerList` page of Fleet shares (orders, vehicles, and the lists of later
slices): what to do with a step, and what to do with the server's answer.
-}

import Api exposing (Failure, Paged)
import Klar.Date as Date
import Klar.ServerList as ServerList
import Time


type alias Setup row msg =
    { path : String
    , onRoute : Bool
    , current : String
    , toMsg : ServerList.Msg row -> msg
    , fetch : ServerList.Request -> Cmd msg
    }


type alias Followed row msg =
    { state : ServerList.State Int row
    , status : Maybe String
    , query : String
    , cmd : Cmd msg
    , address : Maybe String
    }


{-| Turns a step into the new state, the status the page's control shows, the address text
the commands (the list's own, one request each) and the address to write, if any. The address is written
only by a step that asks, only on the list's own page, and only when it differs from the address
the page already has: before its first answer a list asks again for every address it is given,
so without the comparison the address and the list would call each other forever.
-}
follow : Setup row msg -> ServerList.Step Int row -> Followed row msg
follow setup step =
    let
        address =
            ServerList.toQueryString step.state

        asks =
            not (List.isEmpty step.requests)
    in
    { state = step.state
    , status = Api.paramValue "status" (ServerList.params step.state)
    , query =
        if asks then
            address

        else
            setup.current
    , cmd =
        Cmd.batch
            [ Cmd.map setup.toMsg step.cmd
            , Cmd.batch (List.map setup.fetch step.requests)
            ]
    , address =
        if asks && setup.onRoute && address /= setup.current then
            Just (setup.path ++ "?" ++ address)

        else
            Nothing
    }


{-| The list's message for an answer, or the failure when it is a 401 (the session is over:
the list is not told, the sign-in page takes over).
-}
answer : ServerList.Request -> Result Failure (Paged row) -> Result Failure (ServerList.Msg row)
answer request result =
    case result of
        Ok paged ->
            Ok (ServerList.got request (Ok { rows = paged.items, total = Just paged.total }))

        Err failure ->
            if failure.status == 401 then
                Err failure

            else
                Ok (ServerList.got request (Err (Api.failureProblem failure)))


{-| The quick filters of the orders list as parameters of the list: each replaces the status
and the dates and keeps the rest.
-}
quick : Time.Zone -> Time.Posix -> String -> List ( String, String ) -> List ( String, String )
quick zone now name params =
    let
        cleared =
            params |> Api.withParam "status" Nothing |> Api.withParam "from" Nothing |> Api.withParam "to" Nothing |> Api.withParam "window" Nothing

        today =
            Date.fromPosix zone now |> Date.toIso
    in
    case name of
        "unplanned" ->
            Api.withParam "status" (Just "new") cleared

        "failed" ->
            Api.withParam "status" (Just "failed") cleared

        "hold" ->
            Api.withParam "status" (Just "on_hold") cleared

        "today" ->
            cleared |> Api.withParam "from" (Just today) |> Api.withParam "to" (Just today)

        _ ->
            cleared
