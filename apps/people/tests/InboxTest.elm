module InboxTest exposing (suite)

import Api.Notifications as Feed
import Context
import Expect
import Html
import Klar.Api as KlarApi
import Klar.Popover as Popover
import Klar.Remote as Remote
import Klar.Settings as Settings
import Live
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
                ++ ""","at":0,"kind":"leave.approved","params":{},"entity":"leave","entityId":1,"unread":"""
                ++ (if List.member id unread then
                        "true}"

                    else
                        "false}"
                   )
    in
    KlarApi.Answered 200 ("""{"items":[""" ++ String.join "," (List.map item ids) ++ """],"unread":""" ++ String.fromInt (List.length unread) ++ "}")


read : KlarApi.Answer -> Live.Msg
read answer =
    Live.GotInbox (KlarApi.inbox.read answer)


marked : List Int -> KlarApi.Answer -> Live.Model -> Live.Msg
marked ids answer model =
    KlarApi.markRead ids model.keys |> Tuple.second |> (\request -> Live.Marked (request.read answer))


step : Live.Msg -> Live.Model -> Live.Model
step msg model =
    case Live.update Settings.default msg model of
        ( next, _, _ ) ->
            next


outs : Live.Msg -> Live.Model -> List Context.Out
outs msg model =
    case Live.update Settings.default msg model of
        ( _, _, told ) ->
            told


{-| The answer of one poll: the unread count and the newest notice.
-}
poll : Int -> Int -> Live.Msg
poll unread newest =
    Live.GotFeed (Ok (Feed.Feed 40 [] unread newest))


loaded : Live.Model
loaded =
    Live.init (KlarApi.keys "seed")
        |> step (poll 2 2)
        |> step Live.Reload
        |> step (read (body [ 2, 1 ] [ 2, 1 ]))


shown : Live.Model -> Maybe ( List Int, Int )
shown model =
    Remote.toMaybe model.inbox |> Maybe.map (\inbox -> ( List.map .id inbox.items, inbox.unread ))


suite : Test
suite =
    describe "the inbox behind the bell"
        [ test "nothing is asked before the panel has been opened, but the bell counts what the poll says" <|
            \_ ->
                Live.init (KlarApi.keys "seed")
                    |> step (poll 3 3)
                    |> (\model -> ( model.inboxAsked, Live.unread model ))
                    |> Expect.equal ( 0, 3 )
        , test "a poll with the same numbers asks for nothing, one with other numbers does" <|
            \_ ->
                [ poll 2 2, poll 2 3, poll 1 2 ]
                    |> List.map (\msg -> (step msg loaded).inboxAsked)
                    |> Expect.equal [ 0, 1, 1 ]
        , test "a poll that says what was marked here asks for nothing" <|
            \_ ->
                loaded
                    |> step (Live.MarkRead [ 2 ])
                    |> (\model -> step (marked [ 2 ] (body [ 2, 1 ] [ 1 ]) model) model)
                    |> step (poll 1 2)
                    |> (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal ( 0, Just ( [ 2, 1 ], 1 ) )
        , test "an inbox that could not be read is asked for again by the next poll" <|
            \_ ->
                let
                    failed =
                        loaded |> step (poll 3 3) |> step (read KlarApi.NoAnswer)
                in
                [ failed, step (poll 3 3) failed ]
                    |> List.map .inboxAsked
                    |> Expect.equal [ 0, 1 ]
        , test "an answer that comes while another is awaited is passed over, and the inbox is asked for once more" <|
            \_ ->
                let
                    waiting =
                        loaded |> step Live.Reload |> step (Live.Dismiss 2)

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
        , test "a mark that failed leaves the inbox as it was, which is no failed read, and is told until the next one" <|
            \_ ->
                let
                    failed =
                        loaded
                            |> step (Live.MarkRead [ 2 ])
                            |> (\model -> step (marked [ 2 ] KlarApi.NoAnswer model) model)

                    next =
                        step (Live.MarkRead [ 2 ]) failed
                in
                ( [ failed.inbox == loaded.inbox, next.inbox == loaded.inbox ]
                , List.map (\model -> ( model.inboxAsked, model.markFailed /= Nothing )) [ failed, next ]
                )
                    |> Expect.equal ( [ True, True ], [ ( 0, True ), ( 1, False ) ] )
        , test "a failed mark says in the bell that nothing was changed" <|
            \_ ->
                loaded
                    |> step (Live.Dismiss 2)
                    |> (\model -> step (marked [ 2 ] (KlarApi.Answered 503 """{"message":"Closed for the night."}""") model) model)
                    |> (\model -> { model | popover = Tuple.first (Popover.toggle model.popover) })
                    |> Live.view identity Settings.default
                    |> Html.div []
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The notifications were not changed", Selector.text "Closed for the night." ]
        , test "a mark with no answer is uncertain until the inbox is read well; a refusal stays" <|
            \_ ->
                let
                    after answer =
                        loaded
                            |> step (Live.Dismiss 2)
                            |> (\model -> step (marked [ 2 ] answer model) model)

                    texts model =
                        Live.view identity Settings.default { model | popover = Tuple.first (Popover.toggle model.popover) }
                            |> Html.div []
                            |> Query.fromHtml

                    readAgain model =
                        model |> step Live.Reload |> step (read (body [ 1 ] [ 1 ]))
                in
                Expect.all
                    [ \_ -> after KlarApi.NoAnswer |> texts |> Query.has [ Selector.text "It is not certain that the notifications were changed" ]
                    , \_ -> after KlarApi.TimedOut |> texts |> Query.has [ Selector.text "It is not certain that the notifications were changed" ]
                    , \_ -> (after KlarApi.NoAnswer |> readAgain).markFailed |> Expect.equal Nothing
                    , \_ -> after (KlarApi.Answered 503 "") |> readAgain |> texts |> Query.has [ Selector.text "The notifications were not changed" ]
                    ]
                    ()
        , test "a mark that failed after an answer was passed over asks for the inbox once more" <|
            \_ ->
                loaded
                    |> step Live.Reload
                    |> step (Live.Dismiss 2)
                    |> step (read (body [ 1 ] [ 1 ]))
                    |> (\model -> step (marked [ 2 ] KlarApi.NoAnswer model) model)
                    |> (\model -> ( model.inboxAsked, shown model ))
                    |> Expect.equal ( 1, Just ( [ 2, 1 ], 2 ) )
        , test "a session that has ended is told, also from a mark" <|
            \_ ->
                let
                    ended =
                        KlarApi.Answered 401 """{"code":"unauthorized"}"""
                in
                [ outs (read ended) loaded, outs (marked [ 2 ] ended loaded) loaded ]
                    |> Expect.equal [ [ Context.SessionEnded ], [ Context.SessionEnded ] ]
        ]
