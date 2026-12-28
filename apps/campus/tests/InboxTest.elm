module InboxTest exposing (suite)

{-| What the bell asks for, and when (`Klar.Api`, "Notifications").
-}

import Bell
import Expect
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Settings as Settings
import Route
import Test exposing (Test, describe, test)


{-| An answer of the inbox: the ids of the notices, and those of them that are unread.
-}
body : List Int -> List Int -> KlarApi.Answer
body ids unread =
    let
        item id =
            """{"id":"""
                ++ String.fromInt id
                ++ ""","at":0,"kind":"coverAssigned","params":{},"entity":"lesson","entityId":4,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


read : KlarApi.Answer -> Bell.Msg
read answer =
    Bell.GotInbox (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Bell.Model -> Bell.Msg
marked ids answer model =
    KlarApi.markRead ids model.keys |> Tuple.second |> (\request -> Bell.Marked (request.read answer))


step : Bell.Msg -> Bell.Model -> Bell.Model
step msg model =
    case Bell.update Settings.default msg model of
        ( next, _, _ ) ->
            next


out : Bell.Msg -> Bell.Model -> Bell.Out
out msg model =
    case Bell.update Settings.default msg model of
        ( _, _, told ) ->
            told


{-| An answer of the poll: how many are unread, and the newest.
-}
poll : Int -> Int -> Bell.Model -> Bell.Model
poll unread newest =
    step (Bell.GotNews (Ok { latest = 100, unread = unread, newest = newest }))


loaded : Bell.Model
loaded =
    Bell.init (KlarApi.keys "seed")
        |> poll 2 2
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Bell.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


suite : Test
suite =
    describe "the inbox behind the bell"
        [ test "the first poll reads it, and one with the same numbers asks for nothing" <|
            \_ ->
                [ Bell.init (KlarApi.keys "seed") |> poll 0 0, loaded, poll 2 2 loaded, poll 2 3 loaded, poll 1 2 loaded ]
                    |> List.map .inboxAsked
                    |> Expect.equal [ 1, 0, 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Bell.Read [ 2 ])
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> poll 1 2
                    |> (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll, though it says the same" <|
            \_ ->
                let
                    failed =
                        poll 3 3 loaded |> step (read KlarApi.NoAnswer)

                    never =
                        Bell.init (KlarApi.keys "seed") |> poll 1 1 |> step (read KlarApi.NoAnswer)
                in
                [ failed, poll 3 3 failed, never, poll 1 1 never ]
                    |> List.map .inboxAsked
                    |> Expect.equal [ 0, 1, 0, 1 ]
        , test "an inbox older than the poll is asked for again by the next one" <|
            \_ ->
                loaded
                    |> poll 3 3
                    |> step (read (body [ 2, 1 ] [ 2, 1 ]))
                    |> poll 3 3
                    |> .inboxAsked
                    |> Expect.equal 1
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Bell.Retry |> step (Bell.Dismiss 2)

                    first =
                        step (marked [ 2 ] (body [ 1 ] [ 1 ]) waiting) waiting

                    old =
                        step (read (body [ 2, 1 ] [ 2, 1 ])) first

                    last =
                        step (read (body [ 1 ] [ 1 ])) old
                in
                [ waiting, first, old, last ]
                    |> List.map (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal
                        [ ( 2, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 1, Just ( [ 2, 1 ], 2 ) )
                        , ( 0, Just ( [ 1 ], 1 ) )
                        ]
        , test "a mark that failed leaves the inbox as it was" <|
            \_ ->
                loaded
                    |> step (Bell.Read [ 2 ])
                    |> (\model -> step (marked [ 2 ] KlarApi.NoAnswer model) model)
                    |> shown
                    |> Expect.equal (Just ( [ 2, 1 ], 2 ))
        , test "a notice that is opened is marked, and one that was read is not marked again" <|
            \_ ->
                let
                    model =
                        loaded |> step Bell.Retry |> step (read (body [ 2, 1 ] [ 2 ]))
                in
                ( List.map (\id -> (step (Bell.OpenItem id) model).inboxAsked) [ 2, 1 ], out (Bell.OpenItem 1) model )
                    |> Expect.equal ( [ 1, 0 ], Bell.Open (Route.Register 4) )
        , test "only a moved audit trail refreshes the page, not the first poll" <|
            \_ ->
                [ Bell.init (KlarApi.keys "seed"), loaded ]
                    |> List.map (out (Bell.GotNews (Ok { latest = 101, unread = 2, newest = 2 })))
                    |> Expect.equal [ Bell.Stay, Bell.Moved ]
        , test "a session that has ended is told, also from a mark and a poll" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                [ read ended, marked [ 2 ] ended loaded, Bell.GotNews (Err (Remote.problem Remote.unauthorized)) ]
                    |> List.map (\msg -> out msg loaded)
                    |> Expect.equal [ Bell.Ended, Bell.Ended, Bell.Ended ]
        , test "the bell of the next person starts empty and goes on with the keys" <|
            \_ ->
                let
                    used =
                        step (Bell.Read [ 2 ]) loaded
                in
                Bell.reset used |> (\next -> ( next.inbox, next.unread, next.keys == used.keys )) |> Expect.equal ( Remote.NotAsked, 0, True )
        ]
