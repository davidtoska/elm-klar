module ApiTest exposing (suite)

{-| What the calendar adds to `Klar.Api`: the errors of the Google-shaped routes, the keys of a dialog, the seeds of
the keys, and what belongs to a person's sign-in.
-}

import Api
import App
import Expect
import Json.Decode as Decode
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Test exposing (Test, describe, test)


failure : Int -> String -> Problem
failure status body =
    case KlarApi.read (Decode.fail "no good answer") (Api.fromGoogle (KlarApi.Answered status body)) of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.unknown


keyOf : KlarApi.Keys -> String
keyOf keys =
    KlarApi.write { method = "DELETE", url = "api/feeds/1", body = Nothing } (Decode.succeed ()) keys
        |> Tuple.second
        |> .headers
        |> List.filter (\( name, _ ) -> name == "Idempotency-Key")
        |> List.map Tuple.second
        |> String.concat


listUrl : Table.Query -> List String
listUrl asked =
    (ServerList.init "people" []).requests
        |> List.map (\request -> Api.listUrl "people" (\_ -> [ ( "role", "admin" ), ( "team", "" ) ]) { request | query = asked })


suite : Test
suite =
    describe "Api"
        [ test "the text of a Google-shaped error is shown as the server's own" <|
            \_ ->
                failure 403 """{"error":{"code":403,"message":"You may not write here."}}"""
                    |> (\problem -> ( Api.message Locale.en problem, Api.serverText problem, Remote.kind problem == Remote.forbidden ))
                    |> Expect.equal ( "You may not write here.", Just "You may not write here.", True )
        , test "an error of the calendar's own routes is left as it is, and its message is the explanation" <|
            \_ ->
                failure 409 """{"code":"roomBusy","message":"The room is taken.","fields":{"rooms":"Taken."}}"""
                    |> (\problem -> ( Api.message Locale.en problem, KlarApi.code problem, KlarApi.fields problem |> Debug.toString ))
                    |> Expect.equal ( "The room is taken.", "roomBusy", "Dict.fromList [(\"rooms\",\"Taken.\")]" )
        , test "a form that is wrong is explained by the words about its fields" <|
            \_ ->
                failure 422 """{"code":"validation","message":"Some fields are wrong.","fields":{"rooms":"Taken."}}"""
                    |> Api.message Locale.en
                    |> Expect.equal "Taken."
        , test "a lost answer has no words of the server, and still says something" <|
            \_ ->
                case KlarApi.read (Decode.succeed ()) (Api.fromGoogle KlarApi.NoAnswer) of
                    Err problem ->
                        ( Api.serverText problem, String.isEmpty (Api.message Locale.en problem) ) |> Expect.equal ( Nothing, False )

                    Ok () ->
                        Expect.fail "no answer is no success"
        , test "a dialog that is opened again confirms with a new key, and pressed twice with the same" <|
            \_ ->
                let
                    ( openings, first ) =
                        KlarApi.newKeys (KlarApi.keys "seed")

                    ( _, second ) =
                        KlarApi.newKeys openings

                    ( pressed, sent ) =
                        KlarApi.write { method = "DELETE", url = "api/feeds/1", body = Nothing } (Decode.succeed ()) first
                in
                ( keyOf pressed == keyOf first, keyOf first == keyOf second, List.isEmpty sent.headers ) |> Expect.equal ( True, False, False )
        , test "a page of a list names its page, its size, its sort, its search and the filters that are set" <|
            \_ ->
                listUrl { search = "a & b", sort = [ ( Table.columnId "name", Table.Descending ) ], filters = [], page = 2, pageSize = 25 }
                    |> Expect.equal [ "api/people?page=2&pageSize=25&q=a%20%26%20b&sort=name&dir=desc&role=admin" ]
        , test "what the shell asked for is nobody's; what a page asked for is the person's" <|
            \_ ->
                [ App.GotConfig (Ok { googleClientId = "", demo = [] }), App.Reload, App.From { person = 1, signIns = 1, visit = 0 } App.Reload, App.GotPeople (Ok []) ]
                    |> List.map App.isOfSession
                    |> Expect.equal [ False, True, True, True ]
        ]
