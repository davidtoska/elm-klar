module ListUrlTest exposing (suite)

import Api
import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.ServerList as ServerList
import Page.Tickets
import Test exposing (Test, describe, test)
import Url.Builder as Builder


{-| The address the list asks the server for, from what the browser address holds.
-}
url : String -> String
url query =
    let
        fresh =
            ServerList.init "tickets" []

        step =
            if String.isEmpty query then
                fresh

            else
                ServerList.fromQueryString query fresh.state
    in
    step.requests
        |> List.head
        |> Maybe.map (KlarApi.listParams (Api.filterParams (Page.Tickets.fields Locale.en { queues = [], topics = [], users = [], tags = [] }) [ "status", "priority" ]) >> Builder.absolute [ "api", "tickets" ])
        |> Maybe.withDefault "no request"


suite : Test
suite =
    describe "the address of the ticket list"
        [ test "the first request asks for page 1 of /api/tickets" <|
            \_ ->
                url ""
                    |> Expect.all
                        [ String.startsWith "/api/tickets?" >> Expect.equal True
                        , String.contains "page=1" >> Expect.equal True
                        , String.contains "pageSize=" >> Expect.equal True
                        ]
        , test "the search in the address becomes the server's q parameter" <|
            \_ ->
                url "search=ada"
                    |> String.contains "q=ada"
                    |> Expect.equal True
        , test "no filter, no filter parameter" <|
            \_ ->
                url ""
                    |> String.contains "status="
                    |> Expect.equal False
        ]
