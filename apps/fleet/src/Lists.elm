module Lists exposing (Followed, Kind, Msg(..), Out, Page, Place, Setup, answer, enter, follow, init, quick, update)

{-| The glue every `ServerList` page of Fleet shares (orders, vehicles, and the lists of later
slices): the page's state (the list, its status control, the window the server cut it to),
what to do with a step, and what to do with the server's answer.

Main keeps one `Page` per list, hands it the `Place` (is the list's own address shown, and
what is the address's query now) and takes back an `Out`: the query to remember, an address to
write, or a failure that ends the session.

-}

import Api exposing (Failure, Paged)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar
import Klar.Date as Date
import Klar.Remote as Remote exposing (Remote)
import Klar.SavedViews as SavedViews
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Table as Table
import StatusRule
import Time


type alias Page row =
    { list : ServerList.State Int row
    , status : Select.State String
    , window : ( Int, Maybe String )
    , failedArea : String
    , views : Remote ()
    , saves : Int
    }


type Msg row
    = Table (ServerList.Msg row)
    | Status (Select.Msg String)
    | Got ServerList.Request (Result Failure (Paged row))
    | Quick String
    | Focused
    | Refresh
    | GotViews (Result Failure (List SavedViews.SavedView))
    | RetryViews
    | Settled
    | Saved (Result Failure ())


{-| What differs between the lists: the server's resource name (also the id prefix), the page's
path, the parameters the list owns, the row decoder and what a quick filter does.
-}
type alias Kind row =
    { name : String
    , path : String
    , params : List String
    , decoder : Decoder row
    , quick : String -> List ( String, String ) -> List ( String, String )
    , ruled : Bool
    , views : Maybe String
    , keyBase : String
    }


type alias Place =
    { onRoute : Bool, query : String }


type alias Out =
    { query : String, address : Maybe String, expired : Maybe Failure }


{-| A server list with the page's own parameters declared. `ServerList.init` always returns a
first request: before sign-in only its state is kept; `enter` asks when the page may ask.
-}
init : Kind row -> Page row
init kind =
    { list = (ServerList.init kind.name []).state |> ServerList.setParamNames kind.params
    , status = Select.init (kind.name ++ "-status")
    , window = ( 0, Nothing )
    , failedArea = ""
    , views = Remote.NotAsked
    , saves = 0
    }


{-| The page was opened: the list takes its query from the address.
-}
enter : Kind row -> Place -> Page row -> ( Page row, Cmd (Msg row), Out )
enter kind place page =
    let
        ( opened, cmd, out ) =
            step kind place page (ServerList.fromQueryString place.query page.list)

        ( loaded, load ) =
            loadViews kind opened
    in
    ( loaded, Cmd.batch [ cmd, load ], out )


{-| The saved views of a list that keeps them, asked for when the page opens and not yet there.
-}
loadViews : Kind row -> Page row -> ( Page row, Cmd (Msg row) )
loadViews kind page =
    case kind.views of
        Just name ->
            if Remote.isLoaded page.views || Remote.isLoading page.views then
                ( page, Cmd.none )

            else
                ( { page | views = Remote.Loading }
                , Api.get ("/api/views/" ++ name) (D.list (D.oneOf [ D.map Just SavedViews.decoder, D.succeed Nothing ]) |> D.map (List.filterMap identity)) GotViews
                )

        Nothing ->
            ( page, Cmd.none )


{-| A step, then a second one on the state it left: the requests of the second are the ones to
send, the first one's only when the second asks nothing.
-}
chain : ServerList.Step Int row -> (ServerList.State Int row -> ServerList.Step Int row) -> ServerList.Step Int row
chain first next =
    let
        second =
            next first.state
    in
    { second
        | cmd = Cmd.batch [ first.cmd, second.cmd ]
        , requests =
            if List.isEmpty second.requests then
                first.requests

            else
                second.requests
        , save =
            if second.save == Nothing then
                first.save

            else
                second.save
    }


setStatus : Kind row -> Maybe String -> ServerList.State Int row -> ServerList.Step Int row
setStatus kind value list =
    if kind.ruled then
        ServerList.setRule (StatusRule.withStatus value (ServerList.rule list)) list

    else
        ServerList.setParams (Api.withParam "status" value (ServerList.params list)) list


{-| A quick filter. In a list whose status is in the rule it sets the rule's status and the
page's other parameters, in two steps that ask once.
-}
quickStep : Kind row -> String -> ServerList.State Int row -> ServerList.Step Int row
quickStep kind name list =
    if kind.ruled then
        let
            before =
                Api.withParam "status" (StatusRule.status (ServerList.rule list)) (ServerList.params list)

            after =
                kind.quick name before
        in
        chain (ServerList.setParams (Api.withParam "status" Nothing after) list)
            (\state -> ServerList.setRule (StatusRule.withStatus (Api.paramValue "status" after) (ServerList.rule state)) state)

    else
        ServerList.setParams (kind.quick name (ServerList.params list)) list


update : Kind row -> Place -> Msg row -> Page row -> ( Page row, Cmd (Msg row), Out )
update kind place msg page =
    case msg of
        Table inner ->
            step kind place page (ServerList.update inner page.list)

        Status inner ->
            -- The status control changed: the list takes the new status as its own parameter (and
            -- goes back to page 1). A message that left the value as it was only opens or closes
            -- the control and asks nothing.
            let
                ( status, cmd ) =
                    Select.update inner page.status

                ( next, more, out ) =
                    if Select.value status /= Select.value page.status then
                        step kind place { page | status = status } (setStatus kind (Select.value status) page.list)

                    else
                        ( { page | status = status }, Cmd.none, unchanged place )
            in
            ( next, Cmd.batch [ Cmd.map Status cmd, more ], out )

        Quick name ->
            let
                ( next, cmd, out ) =
                    step kind place page (quickStep kind name page.list)
            in
            if String.startsWith "clear" name then
                -- the chip that was pressed is gone, so the focus goes to the filter beside it
                ( next, Cmd.batch [ cmd, Klar.focus (kind.name ++ "-status") Focused ], out )

            else
                ( next, cmd, out )

        Focused ->
            ( page, Cmd.none, unchanged place )

        Refresh ->
            step kind place page (ServerList.refresh page.list)

        Settled ->
            -- A bulk action changed rows on the server: the selection is spent, the list asks again.
            step kind place page (chain (ServerList.mapTable Table.clearSelection page.list) ServerList.refresh)

        RetryViews ->
            let
                ( next, cmd ) =
                    loadViews kind { page | views = Remote.NotAsked }
            in
            ( next, cmd, unchanged place )

        GotViews result ->
            case result of
                Ok views ->
                    step kind place { page | views = Remote.Loaded () } (ServerList.setViews views page.list)

                Err failure ->
                    if failure.status == 401 then
                        ( page, Cmd.none, { query = place.query, address = Nothing, expired = Just failure } )

                    else
                        ( { page | views = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unchanged place )

        Saved result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( page, Cmd.none, { query = place.query, address = Nothing, expired = Just failure } )

                    else
                        ( { page | views = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unchanged place )

                Ok () ->
                    ( page, Cmd.none, unchanged place )

        Got request result ->
            case answer request result of
                Ok inner ->
                    step kind place { page | window = windowOf result, failedArea = Result.map .failedArea result |> Result.withDefault "" } (ServerList.update inner page.list)

                Err failure ->
                    ( page, Cmd.none, { query = place.query, address = Nothing, expired = Just failure } )


unchanged : Place -> Out
unchanged place =
    { query = place.query, address = Nothing, expired = Nothing }


step : Kind row -> Place -> Page row -> ServerList.Step Int row -> ( Page row, Cmd (Msg row), Out )
step kind place page next =
    let
        done =
            follow
                { path = kind.path
                , onRoute = place.onRoute
                , current = place.query
                , toMsg = Table
                , fetch = \request -> Api.get (Api.listUrl kind.name request) (Api.pagedDecoder kind.decoder) (Got request)
                }
                next
    in
    ( { page
        | list = done.state
        , status =
            Select.setValue
                (if kind.ruled then
                    StatusRule.status (ServerList.rule done.state)

                 else
                    done.status
                )
                page.status
        , saves =
            if next.save == Nothing then
                page.saves

            else
                page.saves + 1
      }
    , Cmd.batch [ done.cmd, saveCmd kind page next.save ]
    , { query = done.query, address = done.address, expired = Nothing }
    )


{-| The user's views, stored whole: one write, one key.
-}
saveCmd : Kind row -> Page row -> Maybe (List SavedViews.SavedView) -> Cmd (Msg row)
saveCmd kind page save =
    case ( kind.views, save ) of
        ( Just name, Just views ) ->
            Api.send "PUT" ("/api/views/" ++ name) (Just (kind.keyBase ++ "-views-" ++ String.fromInt page.saves)) (Just (E.list SavedViews.encode views)) (D.succeed ()) Saved

        _ ->
            Cmd.none


windowOf : Result Failure (Paged a) -> ( Int, Maybe String )
windowOf result =
    case result of
        Ok paged ->
            ( paged.windowDays, paged.windowFrom )

        Err _ ->
            ( 0, Nothing )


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
follow setup next =
    let
        address =
            ServerList.toQueryString next.state

        asks =
            not (List.isEmpty next.requests)
    in
    { state = next.state
    , status = Api.paramValue "status" (ServerList.params next.state)
    , query =
        if asks then
            address

        else
            setup.current
    , cmd =
        Cmd.batch
            [ Cmd.map setup.toMsg next.cmd
            , Cmd.batch (List.map setup.fetch next.requests)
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
and the dates and keeps the rest. `allDates` only lifts the server's default window.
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
        "allDates" ->
            Api.withParam "window" (Just "all") params

        "clearCustomer" ->
            Api.withParam "customer" Nothing params

        "clearImport" ->
            Api.withParam "import" Nothing params

        "clearFailedOn" ->
            Api.withParam "failedOn" Nothing params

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
