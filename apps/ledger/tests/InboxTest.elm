module InboxTest exposing (suite)

import Expect
import Frame
import Klar.Api as KlarApi
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


{-| An answer of the inbox: the ids of the notices, and those of them that are unread.
-}
body : List Int -> List Int -> KlarApi.Answer
body ids unread =
    let
        item id =
            """{"id":"""
                ++ String.fromInt id
                ++ ""","at":0,"kind":"billApproved","params":{},"entity":"bill","entityId":1,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


read : KlarApi.Answer -> Frame.Msg
read answer =
    Frame.GotInbox (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Frame.Model -> Frame.Msg
marked ids answer model =
    KlarApi.markRead ids model.writes |> Tuple.second |> (\request -> Frame.InboxMarked (request.read answer))


step : Frame.Msg -> Frame.Model -> Frame.Model
step msg model =
    case Frame.update Settings.default msg model of
        ( next, _, _ ) ->
            next


out : Frame.Msg -> Frame.Model -> Frame.Out
out msg model =
    case Frame.update Settings.default msg model of
        ( _, _, told ) ->
            told


loaded : Frame.Model
loaded =
    Frame.init (KlarApi.keys "seed")
        |> Frame.syncLive { unread = 2, newest = 2, answer = 1 }
        |> Tuple.first
        |> step Frame.ReloadInbox
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Frame.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


refused : KlarApi.Answer
refused =
    KlarApi.Answered 403 """{"code":"forbidden"}"""


drawn : Frame.Model -> Query.Single Frame.Msg
drawn model =
    Query.fromHtml (Frame.viewNotifications Settings.default model)


suite : Test
suite =
    describe "the inbox behind the bell"
        [ test "a poll with the same numbers asks for nothing, one with a newer notice does" <|
            \_ ->
                [ { unread = 2, newest = 2, answer = 2 }, { unread = 2, newest = 3, answer = 2 }, { unread = 1, newest = 2, answer = 2 } ]
                    |> List.map (\news -> (Frame.syncLive news loaded |> Tuple.first).inboxAsked)
                    |> Expect.equal [ 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Frame.ReadNote 2)
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> Frame.syncLive { unread = 1, newest = 2, answer = 2 }
                    |> Tuple.first
                    |> (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll, though it says the same" <|
            \_ ->
                let
                    poll answer model =
                        Frame.syncLive { unread = 3, newest = 3, answer = answer } model |> Tuple.first

                    failed =
                        poll 2 loaded |> step (read KlarApi.NoAnswer)
                in
                [ failed, poll 2 failed, poll 3 failed ]
                    |> List.map .inboxAsked
                    |> Expect.equal [ 0, 0, 1 ]
        , test "an inbox older than the poll is asked for again by the next one" <|
            \_ ->
                loaded
                    |> (Frame.syncLive { unread = 3, newest = 3, answer = 2 } >> Tuple.first)
                    |> step (read (body [ 2, 1 ] [ 2, 1 ]))
                    |> (Frame.syncLive { unread = 3, newest = 3, answer = 3 } >> Tuple.first)
                    |> .inboxAsked
                    |> Expect.equal 1
        , test "a page message between two polls asks for nothing after a mark" <|
            \_ ->
                loaded
                    |> step (Frame.ReadNote 2)
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> (Frame.syncLive { unread = 2, newest = 2, answer = 1 } >> Tuple.first)
                    |> .inboxAsked
                    |> Expect.equal 0
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Frame.ReloadInbox |> step (Frame.DismissNote 2)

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
        , test "a mark that failed leaves the inbox as it was, and is told on its own until the next one" <|
            \_ ->
                let
                    failed answer =
                        loaded
                            |> step (Frame.ReadNote 2)
                            |> (\model -> step (marked [ 2 ] answer model) model)

                    again =
                        failed KlarApi.NoAnswer |> step (Frame.ReadNote 2)
                in
                [ failed KlarApi.NoAnswer, failed refused, again ]
                    |> List.map (\model -> ( model.inbox == loaded.inbox, model.inboxAsked, model.markFailed /= Nothing ))
                    |> Expect.equal [ ( True, 0, True ), ( True, 0, True ), ( True, 1, False ) ]
        , test "a mark that failed while the inbox is read: it is asked for once more. A refusal stays, a lost answer is told until then" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Frame.ReloadInbox |> step (Frame.ReadNote 2)

                    both answer =
                        waiting |> step (marked [ 2 ] answer waiting) |> step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ]))

                    after answer =
                        step (read (body [ 3, 2, 1 ] [ 3, 2, 1 ])) (both answer)
                in
                [ both refused, after refused, both KlarApi.NoAnswer, after KlarApi.NoAnswer ]
                    |> List.map (\model -> ( model.inboxAsked, shown model, model.markFailed /= Nothing ))
                    |> Expect.equal
                        [ ( 1, Just ( [ 2, 1 ], 2 ), True )
                        , ( 0, Just ( [ 3, 2, 1 ], 3 ), True )
                        , ( 1, Just ( [ 2, 1 ], 2 ), True )
                        , ( 0, Just ( [ 3, 2, 1 ], 3 ), False )
                        ]
        , test "a lost answer is told as uncertain and a refusal as not changed, also after an inbox that could not be read" <|
            \_ ->
                let
                    failed answer =
                        loaded |> step (Frame.ReadNote 2) |> (\model -> step (marked [ 2 ] answer model) model)

                    says yes no answer =
                        [ failed answer, failed answer |> step Frame.ReloadInbox |> step (read KlarApi.NoAnswer) ]
                            |> List.map (\model () -> drawn model |> Expect.all [ Query.has [ Selector.text yes ], Query.hasNot [ Selector.text no ] ])

                    uncertain =
                        "It is not certain that the notifications were changed"

                    unchanged =
                        "The notifications were not changed"
                in
                Expect.all
                    (List.concat
                        [ says uncertain unchanged KlarApi.NoAnswer
                        , says uncertain unchanged KlarApi.TimedOut
                        , says unchanged uncertain refused
                        ]
                    )
                    ()
        , test "a session that ended during a mark is no failed mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                loaded
                    |> step (Frame.ReadNote 2)
                    |> (\model -> step (marked [ 2 ] ended model) model)
                    |> (\model -> ( model.inbox == loaded.inbox, model.markFailed ))
                    |> Expect.equal ( True, Nothing )
        , test "a session that has ended is told, also from a mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                [ out (read ended) loaded, out (marked [ 2 ] ended loaded) loaded ]
                    |> Expect.equal [ Frame.EndSession, Frame.EndSession ]
        ]
