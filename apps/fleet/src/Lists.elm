module Lists exposing (Followed, Kind, Msg(..), Out, Page, Place, Setup, answer, enter, follow, init, quick, update)

{-| The glue every `ServerList` page of Fleet shares (orders, vehicles, and the lists of later
slices): the page's state (the list, its status control, the window the server cut it to),
what to do with a step, and what to do with the server's answer.

Main keeps one `Page` per list, hands it the `Place` (is the list's own address shown, what is the
address's query now, and the person's settings with a seed for the keys of the saved views) and takes back an `Out`: the query to remember, an address to
write, or a failure that ends the session.

-}

import Api exposing (Paged)
import Json.Decode exposing (Decoder)
import Klar
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Page.ListViews as ListViews
import StatusRule
import Time


type alias Page row =
    { list : ServerList.State Int row
    , status : Select.State String
    , window : ( Int, Maybe String )
    , failedArea : String
    , views : ListViews.Model
    }


type Msg row
    = Table (ServerList.Msg row)
    | Status (Select.Msg String)
    | Got ServerList.Request (Result Remote.Problem (Paged row))
    | Quick String
    | Focused
    | Refresh
    | ViewsMsg ListViews.Msg
    | Settled


{-| What differs between the lists: the server's resource name (also the id prefix), the page's
path, the parameters the list owns, the row decoder, what a quick filter does and the name its saved
views have on the server, when it keeps any.
-}
type alias Kind row =
    { name : String
    , path : String
    , params : List String
    , decoder : Decoder row
    , quick : String -> List ( String, String ) -> List ( String, String )
    , ruled : Bool
    , views : Maybe String
    }


type alias Place =
    { onRoute : Bool, query : String, settings : Settings, seed : String }


type alias Out =
    { query : String, address : Maybe String, expired : Maybe Remote.Problem }


{-| A server list with the page's own parameters declared. `ServerList.init` always returns a
first request: before sign-in only its state is kept; `enter` asks when the page may ask.
-}
init : Kind row -> Page row
init kind =
    { list = (ServerList.init kind.name []).state |> ServerList.setParamNames kind.params
    , status = Select.init (kind.name ++ "-status")
    , window = ( 0, Nothing )
    , failedArea = ""
    , views = ListViews.init
    }


{-| The page was opened: the list takes its query from the address.
-}
enter : Kind row -> Place -> Page row -> ( Page row, Cmd (Msg row), Out )
enter kind place page =
    let
        ( opened, cmd, out ) =
            step kind place page (ServerList.fromQueryString place.query page.list)

        ( views, load ) =
            case source kind of
                Just of_ ->
                    ListViews.open of_ place.settings (place.seed ++ "-" ++ kind.name) opened.views

                Nothing ->
                    ( opened.views, Cmd.none )
    in
    ( { opened | views = views }, Cmd.batch [ cmd, Cmd.map ViewsMsg load ], out )


{-| The saved views of a list that keeps them. No list has views of its own for everybody.
-}
source : Kind row -> Maybe ListViews.Source
source kind =
    Maybe.map (\name -> { list = name, builtIn = \_ -> [] }) kind.views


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

        ViewsMsg inner ->
            case source kind of
                Just of_ ->
                    let
                        done =
                            ListViews.update of_ inner page.list page.views

                        ( next, cmd, out ) =
                            step kind place { page | views = done.views } done.step
                    in
                    ( next
                    , Cmd.batch [ Cmd.map ViewsMsg done.cmd, cmd ]
                    , if done.ended then
                        { out | expired = Just (Remote.problem Remote.unauthorized) }

                      else
                        out
                    )

                Nothing ->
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

        ( views, saving ) =
            case source kind of
                Just of_ ->
                    ListViews.keep of_ next.save page.views

                Nothing ->
                    ( page.views, Cmd.none )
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
        , views = views
      }
    , Cmd.batch [ done.cmd, Cmd.map ViewsMsg saving ]
    , { query = done.query, address = done.address, expired = Nothing }
    )


windowOf : Result Remote.Problem (Paged a) -> ( Int, Maybe String )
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
answer : ServerList.Request -> Result Remote.Problem (Paged row) -> Result Remote.Problem (ServerList.Msg row)
answer request result =
    case result of
        Ok paged ->
            Ok (ServerList.got request (Ok { rows = paged.items, total = Just paged.total }))

        Err failure ->
            if KlarApi.sessionEnded failure then
                Err failure

            else
                Ok (ServerList.got request (Err failure))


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
