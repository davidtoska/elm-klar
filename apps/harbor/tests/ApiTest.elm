module ApiTest exposing (suite)

import Api
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Table as Table
import Test exposing (Test, describe, test)


{-| The failure the client makes of an answer that is no good one.
-}
failure : KlarApi.Answer -> Remote.Problem
failure answer =
    case KlarApi.read (D.fail "no good answer") answer of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.unknown


answered : Int -> String -> String -> Remote.Problem
answered status code message =
    failure (KlarApi.Answered status (E.encode 0 (E.object [ ( "code", E.string code ), ( "message", E.string message ), ( "fields", E.object [] ) ])))


query : Table.Query
query =
    { search = "", sort = [], filters = [], page = 1, pageSize = 25 }


listUrl : String -> Table.Query -> List ( String, String ) -> List String
listUrl kind asked params =
    (ServerList.init kind []).requests |> List.map (\request -> Api.listUrl kind { request | query = asked, params = params })


parts : Int -> List ( String, E.Value )
parts quantity =
    [ ( "action", E.string "change" ), ( "quantity", E.int quantity ) ]


suite : Test
suite =
    describe "Api"
        [ describe "endsSession"
            [ test "nobody is signed in" <|
                \_ -> Api.endsSession (answered 401 "unauthenticated" "Sign in.") |> Expect.equal True
            , test "the access was taken away" <|
                \_ -> Api.endsSession (answered 403 "revoked" "Your access was revoked.") |> Expect.equal True
            , test "the workspace was changed in another tab" <|
                \_ ->
                    [ answered 401 "sessionChanged" "", Api.problem Remote.forbidden { code = "sessionChanged", message = "", fields = Dict.empty } ]
                        |> List.map Api.endsSession
                        |> Expect.equal [ True, True ]
            , test "a refused command leaves the person signed in, and so does a wrong password" <|
                \_ ->
                    [ answered 403 "forbidden" "", answered 401 "badCredentials" "" ] |> List.map Api.endsSession |> Expect.equal [ False, False ]
            ]
        , describe "message"
            [ test "the server's own words come first" <|
                \_ -> Api.message Locale.en (answered 409 "conflict" "Somebody changed it.") |> Expect.equal "Somebody changed it."
            , test "a change without an answer may have been saved, and it says so" <|
                \_ ->
                    [ KlarApi.NoAnswer, KlarApi.TimedOut ]
                        |> List.map (failure >> Api.message Locale.en >> String.contains "may already have committed")
                        |> Expect.equal [ True, True ]
            , test "the words of an outcome that could not be read are no refusal" <|
                \_ ->
                    failure (KlarApi.Answered 200 """{"message":"Order released."}""")
                        |> Api.message Locale.en
                        |> String.contains "could not be read"
                        |> Expect.equal True
            ]
        , describe "problem"
            [ test "a refusal the client words itself is read as the server's" <|
                \_ ->
                    let
                        made =
                            Api.problem Remote.validation { code = "validation", message = "Not all lines.", fields = Dict.fromList [ ( "lines.1", "Too many." ) ] }
                    in
                    ( Api.message Locale.en made, KlarApi.fields made ) |> Expect.equal ( "Not all lines.", Dict.fromList [ ( "lines.1", "Too many." ) ] )
            ]
        , describe "toSubmission"
            [ test "a lost answer to a command stands by the button, and says that it may have been saved" <|
                \_ ->
                    case failure KlarApi.NoAnswer |> Api.toSubmission Locale.en of
                        Submission.Failed made ->
                            Remote.detail Locale.en made |> Maybe.withDefault "" |> String.contains "may already have committed" |> Expect.equal True

                        Submission.Rejected _ ->
                            Expect.fail "a lost answer is no error in a field"
            , test "a refusal that names no field is no error in the form" <|
                \_ -> answered 422 "validation" "Not now." |> Api.toSubmission Locale.en |> Expect.equal (Submission.Failed (answered 422 "validation" "Not now."))
            ]
        , describe "commandId"
            [ test "the same command has the same id" <|
                \_ -> Api.commandId "key" "orders/1/commands" (parts 3) |> Expect.equal (Api.commandId "key" "orders/1/commands" (parts 3))
            , test "another key, record or content is another command" <|
                \_ ->
                    [ Api.commandId "key-1" "orders/1/commands" (parts 3)
                    , Api.commandId "key" "orders/2/commands" (parts 3)
                    , Api.commandId "key" "orders/1/commands" (parts 4)
                    ]
                        |> List.member (Api.commandId "key" "orders/1/commands" (parts 3))
                        |> Expect.equal False
            , test "it starts with the key and stays short, however long the content is" <|
                \_ ->
                    Api.commandId "key" "orders" [ ( "lines", E.string (String.repeat 5000 "x") ) ]
                        |> Expect.all [ String.startsWith "key-" >> Expect.equal True, String.length >> Expect.atMost 14 ]
            ]
        , describe "the address of a list"
            [ test "the page, the sort, the search and the parameters that are set" <|
                \_ ->
                    listUrl "customers" { query | search = "a & b", page = 2, pageSize = 50, sort = [ ( Table.columnId "city", Table.Descending ) ] } [ ( "flag", "hold" ), ( "overdue", "" ) ]
                        |> Expect.equal [ "customers?page=2&pageSize=50&q=a%20%26%20b&sort=city&dir=desc&flag=hold" ]
            , test "a generic list is sorted by title until the person chooses" <|
                \_ -> Api.tableUrl "orders" query |> Expect.equal "orders?page=1&pageSize=25&sort=title&dir=asc"
            ]
        ]
