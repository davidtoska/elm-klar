module ConversationTest exposing (suite)

import Api.Tickets as Api
import Expect
import Page.Ticket.Conversation as Conversation
import Test exposing (Test, describe, test)
import Time


message : Int -> String -> Int -> Api.Message
message id kind lineCount =
    { id = id
    , authorKind = kind
    , authorName = "Someone"
    , internal = False
    , body = List.repeat lineCount "A line of the mail." |> String.join "\n"
    , bodyNb = ""
    , createdAt = Time.millisToPosix 0
    , via = "email"
    , attachments = []
    }


suite : Test
suite =
    let
        thread =
            [ message 1 "customer" 40, message 2 "agent" 40, message 3 "customer" 5, message 4 "customer" 40 ]

        newest =
            Conversation.newestCustomer thread
    in
    describe "Which messages the conversation cuts with Show more"
        [ test "the newest customer message is the last one from the customer" <|
            \_ -> Expect.equal (Just 4) newest
        , test "a long earlier customer message is cut" <|
            \_ -> Expect.equal True (Conversation.isCut newest (message 1 "customer" 40))
        , test "a message of 5 lines is not cut" <|
            \_ -> Expect.equal False (Conversation.isCut newest (message 3 "customer" 5))
        , test "an agent message is never cut" <|
            \_ -> Expect.equal False (Conversation.isCut newest (message 2 "agent" 40))
        , test "the newest customer message is never cut" <|
            \_ -> Expect.equal False (Conversation.isCut newest (message 4 "customer" 40))
        ]
