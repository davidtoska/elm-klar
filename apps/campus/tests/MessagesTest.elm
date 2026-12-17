module MessagesTest exposing (suite)

import Api.Messages as Messages
import Expect
import Json.Decode as Decode
import Test exposing (Test, describe, test)


rowJson : String
rowJson =
    """{"id":3,"version":2,"subject":"Swimming","sender":"Marte Nygård","status":"sent","audience":[{"kind":"group","id":4,"label":"Group 10A"},{"kind":"school","id":0,"label":"Whole school"}],"createdAt":1765700000000,"sentAt":1765703600000,"recipientCount":12,"readCount":5}"""


suite : Test
suite =
    describe "Messages"
        [ test "a row reads its audience and its sent moment" <|
            \_ ->
                case Decode.decodeString Messages.messageRowDecoder rowJson of
                    Ok row ->
                        Expect.equal ( "Group 10A, Whole school", Just 1765703600000, 5 ) ( Messages.nodeText row.audience, row.sentAt, row.readCount )

                    Err error ->
                        Expect.fail (Decode.errorToString error)
        , test "a draft has no sent moment" <|
            \_ ->
                Decode.decodeString Messages.messageRowDecoder (String.replace "\"sentAt\":1765703600000," "" rowJson)
                    |> Result.map .sentAt
                    |> Expect.equal (Ok Nothing)
        , test "a moment is a calendar day" <|
            \_ -> Expect.equal "2026-12-14" (Messages.day 1797238800000)
        ]
