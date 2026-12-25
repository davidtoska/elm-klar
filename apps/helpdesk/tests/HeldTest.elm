module HeldTest exposing (suite)

import Api.Inbox as Inbox
import Expect
import Json.Decode as D
import Page.Inbox.Held as Held
import Test exposing (Test, describe, test)


items : List Int -> List Inbox.Item
items ids =
    List.filterMap (\id -> D.decodeString Inbox.item (json id) |> Result.toMaybe) ids


json : Int -> String
json id =
    "{\"id\":"
        ++ String.fromInt id
        ++ ""","subject":"Charged twice","status":"open","priority":"high","queueId":1,"queue":"Billing",
    "assigneeId":3,"assignee":"Ada Lund","customerId":9,"customer":"Ingrid Solheim","orgId":4,"org":"Nordlys AS",
    "channel":"email","tags":[],"createdAt":1000,"updatedAt":1000,"firstResponseDueAt":1000,"resolutionDueAt":1000,
    "firstRespondedAt":null,"resolvedAt":null,"version":2,"csat":null,"csatComment":"","waitingOn":"","type":"question",
    "topicId":null,"topic":"","topicNb":"","awaiting":"agent","preview":"Hello","hasDraft":false,"snoozedUntilAt":null,
    "sla":{"state":"ok","clock":"resolution","dueAt":null,"remainingMinutes":180,"running":true,"planName":"Standard","calendarName":"Norway","asOf":1000,"resumesAt":null,"pausedMinutes":0}}"""


merged : { open : Maybe Int, held : Maybe Int, further : Bool } -> List Int -> List Int -> ( List Int, Maybe Int )
merged how old new =
    Held.merge how (items old) (items new) |> Tuple.mapFirst (List.map (.ticket >> .id))


suite : Test
suite =
    describe "The open ticket while the inbox changes"
        [ test "it keeps its place when the list no longer has it" <|
            \_ ->
                merged { open = Just 2, held = Nothing, further = False } [ 1, 2, 3 ] [ 1, 3, 4 ]
                    |> Expect.equal ( [ 1, 2, 3, 4 ], Just 2 )
        , test "it is the last one in a list that got shorter" <|
            \_ ->
                merged { open = Just 3, held = Just 3, further = False } [ 1, 2, 3 ] []
                    |> Expect.equal ( [ 3 ], Just 3 )
        , test "it is one of the list again when it is back" <|
            \_ ->
                merged { open = Just 2, held = Just 2, further = False } [ 1, 2 ] [ 2, 1 ]
                    |> Expect.equal ( [ 2, 1 ], Nothing )
        , test "other tickets leave the list" <|
            \_ ->
                merged { open = Just 1, held = Nothing, further = False } [ 1, 2, 3 ] [ 1, 3 ]
                    |> Expect.equal ( [ 1, 3 ], Nothing )
        , test "a further page brings no ticket twice" <|
            \_ ->
                merged { open = Just 2, held = Just 2, further = True } [ 1, 2, 3 ] [ 3, 4 ]
                    |> Expect.equal ( [ 1, 2, 3, 4 ], Just 2 )
        , test "a further page may hold the open ticket" <|
            \_ ->
                merged { open = Just 2, held = Just 2, further = True } [ 1, 2 ] [ 2, 3 ]
                    |> Expect.equal ( [ 1, 2, 3 ], Nothing )
        , test "the next one follows, the one before the last, and nothing after the only one" <|
            \_ ->
                [ Held.after 1 (items [ 1, 2, 3 ]), Held.after 3 (items [ 1, 2, 3 ]), Held.after 1 (items [ 1 ]) ]
                    |> Expect.equal [ Just 2, Just 2, Nothing ]
        , test "j and k stop at the ends and start at the first" <|
            \_ ->
                [ Held.step 1 (Just 2) (items [ 1, 2, 3 ]), Held.step 1 (Just 3) (items [ 1, 2, 3 ]), Held.step -1 (Just 1) (items [ 1, 2, 3 ]), Held.step 1 Nothing (items [ 1, 2 ]) ]
                    |> Expect.equal [ Just 3, Just 3, Just 1, Just 1 ]
        ]
