module LiveTest exposing (suite)

import Api.Live as Live
import Copy.Live as Text
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


itemJson : String -> String
itemJson issue =
    "{\"id\":7,\"issue\":" ++ issue ++ ",\"key\":\"WEB-1\",\"kind\":\"mention\",\"title\":\"x\",\"at\":1765879200000,\"unread\":2,\"count\":3,\"actors\":[\"Ola Haugen\"],\"to\":\"\"}"


suite : Test
suite =
    describe "Live"
        [ test "the change poll answer decodes" <|
            \_ ->
                D.decodeString Live.changesDecoder "{\"latest\":42,\"entities\":[\"issue\",\"comment\"],\"unread\":3,\"untriaged\":5}"
                    |> Expect.equal (Ok { latest = 42, entities = [ "issue", "comment" ], unread = 3, untriaged = 5 })
        , test "an inbox decodes with its unread count" <|
            \_ ->
                D.decodeString Live.inboxDecoder ("{\"items\":[" ++ itemJson "12" ++ "],\"unread\":1}")
                    |> Result.map (\inbox -> ( inbox.unread, List.map Live.itemKey inbox.items ))
                    |> Expect.equal (Ok ( 1, [ 12 ] ))
        , test "an item without an issue is keyed by its negated row id" <|
            \_ ->
                D.decodeString Live.inboxDecoder ("{\"items\":[" ++ itemJson "null" ++ "],\"unread\":1}")
                    |> Result.map (\inbox -> List.map Live.itemKey inbox.items)
                    |> Expect.equal (Ok [ -7 ])
        , test "the profile encodes the version it was read with" <|
            \_ ->
                Live.profileEncoder { name = "Mia", title = "Dev", color = "#2f6fdd", version = 4 }
                    |> D.decodeValue (D.field "version" D.int)
                    |> Expect.equal (Ok 4)
        , test "more actors than names read as +N more" <|
            \_ ->
                Text.actorsLine Locale.en 2 [ "Ola Haugen", "Ivar Berg" ]
                    |> Expect.equal "+2 more · Ola Haugen, Ivar Berg"
        , test "no more actors, just the names" <|
            \_ ->
                Text.actorsLine Locale.nb 0 [ "Ola Haugen" ] |> Expect.equal "Ola Haugen"
        , test "a mention reads in both languages" <|
            \_ ->
                [ Text.itemTitle Locale.en { kind = "mention", key = "WEB-1", actors = [ "Ola" ], title = "", to = "" }
                , Text.itemTitle Locale.nb { kind = "mention", key = "WEB-1", actors = [ "Ola" ], title = "", to = "" }
                ]
                    |> Expect.equal [ "Ola mentioned you on WEB-1", "Ola nevnte deg på WEB-1" ]
        , test "the bell label counts in the person's language" <|
            \_ ->
                [ Text.bellLabel Locale.en 1, Text.bellLabel Locale.nb 3 ]
                    |> Expect.equal [ "1 unread notification", "3 uleste varsler" ]
        ]
