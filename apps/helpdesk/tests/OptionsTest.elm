module OptionsTest exposing (suite)

{-| Who the Assignee and Followers lists offer.
-}

import Api.Session as Session
import Expect
import Json.Decode as D
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Options
import Test exposing (Test, describe, test)


people : Remote (List Session.User)
people =
    """{"items":[
      {"id":1,"email":"ada@x.test","name":"Ada","role":"agent","active":true,"workQueues":[1,2]},
      {"id":4,"email":"jonas@x.test","name":"Jonas","role":"agent","active":true,"workQueues":[2]},
      {"id":6,"email":"oda@x.test","name":"Oda","role":"observer","active":true,"workQueues":[]},
      {"id":7,"email":"vidar@x.test","name":"Vidar","role":"agent","active":false,"workQueues":[]}
    ]}"""
        |> D.decodeString Session.users
        |> Result.map Remote.Loaded
        |> Result.withDefault Remote.NotAsked


values : List Int -> Remote (List (Select.Option Int)) -> Expect.Expectation
values ids =
    Expect.equal (Remote.Loaded (List.map (\id -> Select.option id (name id) |> Select.withDescription (String.toLower (name id) ++ "@x.test")) ids))


name : Int -> String
name id =
    case id of
        1 ->
            "Ada"

        4 ->
            "Jonas"

        6 ->
            "Oda"

        _ ->
            "Vidar"


suite : Test
suite =
    describe "the people of a ticket"
        [ test "a lead can give a ticket to those who work in its queue" <|
            \_ -> Options.assignees { me = 2, others = True } (Just 1) people |> values [ 1 ]
        , test "the observer and the deactivated colleague are in no queue" <|
            \_ -> Options.assignees { me = 2, others = True } Nothing people |> values [ 1, 4 ]
        , test "an agent can only take a ticket" <|
            \_ -> Options.assignees { me = 4, others = False } (Just 2) people |> values [ 4 ]
        , test "an observer can follow a ticket, a deactivated colleague only when they do already" <|
            \_ ->
                Expect.all
                    [ \_ -> Options.followers [] people |> values [ 1, 4, 6 ]
                    , \_ -> Options.followers [ 7 ] people |> values [ 1, 4, 6, 7 ]
                    ]
                    ()
        ]
