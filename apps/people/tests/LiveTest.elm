module LiveTest exposing (suite)

import Api.Notifications as Notifications
import Copy.Live as Copy
import Dict
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


params : Dict.Dict String String
params =
    Dict.fromList [ ( "type", "vacation" ), ( "startDate", "2027-01-11" ), ( "by", "Henrik Solberg" ), ( "years", "6" ) ]


suite : Test
suite =
    describe "Live and the bell"
        [ test "the feed decodes the newest id, the entities, the unread count and the newest notification" <|
            \_ ->
                D.decodeString Notifications.feedDecoder """{"latest":12,"entities":["leave","employee"],"unread":3,"newestNotification":9}"""
                    |> Expect.equal (Ok { latest = 12, entities = [ "leave", "employee" ], unread = 3, newest = 9 })
        , test "a notification keeps numbers and texts in its params as text" <|
            \_ ->
                KlarApi.inbox.read (KlarApi.Answered 200 """{"items":[{"id":4,"kind":"work.anniversary","params":{"years":6,"by":"x"},"entity":"employee","entityId":30,"at":1781074802000,"unread":true}],"unread":1}""")
                    |> Result.map (\answer -> List.map (\item -> ( item.id, Dict.get "years" item.params, item.unread )) answer.items)
                    |> Expect.equal (Ok [ ( 4, Just "6", True ) ])
        , test "a decision reads as a sentence in each language" <|
            \_ ->
                Expect.equal
                    ( Copy.title Locale.en "leave.approved" params, Copy.title Locale.nb "leave.approved" params )
                    ( "Your leave is approved", "Fraværet er godkjent" )
        , test "the body names the leave type, the day and who decided" <|
            \_ ->
                Copy.body Locale.en "leave.approved" params
                    |> Expect.equal "Vacation, 2027-01-11, by Henrik Solberg"
        , test "an anniversary says the years" <|
            \_ ->
                Copy.title Locale.nb "work.anniversary" params
                    |> Expect.equal "6 år i selskapet"
        , test "a kind the client does not know shows its code, never nothing" <|
            \_ ->
                Copy.title Locale.en "something.new" params
                    |> Expect.equal "something.new"
        , test "the bell's description counts in words" <|
            \_ ->
                Expect.equal ( Copy.bellCount Locale.en 1, Copy.bellCount Locale.nb 3 ) ( "1 unread notification", "3 uleste varsler" )
        ]
