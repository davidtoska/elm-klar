module InboxTest exposing (suite)

import Context
import Expect
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Paging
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
                ++ ""","at":0,"kind":"oncall.override","params":{},"entity":"schedule","entityId":7,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


ended : KlarApi.Answer
ended =
    KlarApi.Answered 401 """{"code":"unauthorized"}"""


read : KlarApi.Answer -> Paging.Msg
read answer =
    Paging.GotInbox (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Paging.Model -> Paging.Msg
marked ids answer model =
    KlarApi.markRead ids model.keys |> Tuple.second |> (\request -> Paging.InboxMarked (request.read answer))


poll : Int -> Int -> Paging.Msg
poll unread newest =
    Paging.GotMe (Ok { pages = [], unread = unread, newest = newest })


update : Paging.Msg -> Paging.Model -> ( Paging.Model, List Context.Out )
update msg model =
    case Paging.update Locale.en msg model of
        ( next, _, outs ) ->
            ( next, outs )


step : Paging.Msg -> Paging.Model -> Paging.Model
step msg model =
    Tuple.first (update msg model)


loaded : Paging.Model
loaded =
    Paging.init (KlarApi.keys "seed")
        |> Paging.start Locale.en
        |> Tuple.first
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Paging.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


toldNotChanged : Context.Out -> Bool
toldNotChanged =
    tells "The notifications were not changed. "


toldUncertain : Context.Out -> Bool
toldUncertain =
    tells "It is not certain that the notifications were changed. "


tells : String -> Context.Out -> Bool
tells beginning out =
    case out of
        Context.Notify _ text ->
            String.startsWith beginning text

        _ ->
            False


suite : Test
suite =
    describe "the bell and the banner"
        [ test "a poll with the same numbers asks for nothing, one that says something else does" <|
            \_ ->
                [ poll 2 2, poll 2 3, poll 1 2 ]
                    |> List.map (\msg -> (step msg loaded).inboxAsked)
                    |> Expect.equal [ 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Paging.Read [ 2 ])
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> step (poll 1 2)
                    |> (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll, also the first one" <|
            \_ ->
                let
                    never =
                        Paging.init (KlarApi.keys "seed") |> Paging.start Locale.en |> Tuple.first |> step (read KlarApi.NoAnswer)

                    later =
                        loaded |> step (poll 3 3) |> step (read KlarApi.NoAnswer)
                in
                [ never, step (poll 0 0) never, later, step (poll 3 3) later ]
                    |> List.map .inboxAsked
                    |> Expect.equal [ 0, 1, 0, 1 ]
        , test "an inbox older than the poll is asked for again by the next one" <|
            \_ ->
                loaded
                    |> step (poll 3 3)
                    |> step (read (body [ 2, 1 ] [ 2, 1 ]))
                    |> step (poll 3 3)
                    |> .inboxAsked
                    |> Expect.equal 1
        , test "a poll while the inbox is on its way asks for nothing more" <|
            \_ ->
                loaded |> step (poll 3 3) |> step (poll 4 4) |> .inboxAsked |> Expect.equal 1
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Paging.ReloadInbox |> step (Paging.Dismiss 2)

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
        , test "a mark that failed leaves the inbox as it was, and is told in words that say so" <|
            \_ ->
                let
                    asked =
                        step (Paging.Read [ 2 ]) loaded

                    after answer =
                        update (marked [ 2 ] answer asked) asked
                            |> (\( failed, outs ) -> ( failed.inbox == loaded.inbox, List.map toldNotChanged outs, List.map toldUncertain outs ))
                in
                ( asked.inbox == loaded.inbox, List.map after [ KlarApi.Answered 403 """{"code":"forbidden"}""", KlarApi.NoAnswer, KlarApi.TimedOut ] )
                    |> Expect.equal ( True, [ ( True, [ True ], [ False ] ), ( True, [ False ], [ True ] ), ( True, [ False ], [ True ] ) ] )
        , test "a mark that failed while the inbox is read: the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Paging.ReloadInbox |> step (Paging.Read [ 2 ])
                in
                waiting
                    |> step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ]))
                    |> step (marked [ 2 ] KlarApi.NoAnswer waiting)
                    |> (\model -> ( model.inboxAsked, model.inboxPassed, shown model ))
                    |> Expect.equal ( 1, False, Just ( [ 2, 1 ], 2 ) )
        , test "a session that has ended is told, also from a mark" <|
            \_ ->
                [ read ended, marked [ 2 ] ended loaded ]
                    |> List.map (\msg -> update msg loaded |> Tuple.second)
                    |> Expect.equal [ [ Context.SessionEnded ], [ Context.SessionEnded ] ]
        , test "a notice about the rota opens the rota, and is marked only when it is unread" <|
            \_ ->
                let
                    ( opened, outs ) =
                        update (Paging.Open 2) loaded

                    again =
                        loaded |> step (read (body [ 2, 1 ] [])) |> step (Paging.Open 2)
                in
                ( outs, opened.inboxAsked, again.inboxAsked )
                    |> Expect.equal ( [ Context.Go (Route.Schedule 7) ], 1, 0 )
        , test "Acknowledge for a later page of the same incident is another request than the one that was lost" <|
            \_ ->
                let
                    -- the next key tells how many were made
                    next revisions =
                        List.foldl (\revision -> step (Paging.Ack { number = 1, title = "", revision = revision })) loaded revisions
                            |> (.keys >> KlarApi.newKey >> Tuple.second)
                in
                ( next [ 1, 1 ] == next [ 1 ], next [ 1, 2 ] == next [ 1 ] )
                    |> Expect.equal ( True, False )
        ]
