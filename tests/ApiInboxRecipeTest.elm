module ApiInboxRecipeTest exposing (suite)

{-| The example "Notifications" in the documentation of `Klar.Api`, copied, with an adapter that
sends nothing: an older answer does not bring back a notice that was dismissed, and a mark that
fails leaves the inbox as it was and says so.
-}

import Dict
import Expect
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as Api
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


{-| The adapter: what is sent is seen in the model, and the answers are messages of the test.
-}
send : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
send _ _ _ =
    Cmd.none



-- THE EXAMPLE


type alias Model =
    { locale : Locale
    , keys : Api.Keys
    , inbox : Remote Api.Inbox
    , inboxAsked : Int -- the questions on their way
    , inboxPassed : Bool -- an answer was passed over
    , markFailed : Maybe Remote.Problem -- the latest mark or dismissal, when it failed
    }


type Msg
    = GotInbox (Result Remote.Problem Api.Inbox)
    | InboxMarked (Api.Reply Api.Inbox)


askInbox : Model -> ( Model, Cmd Msg )
askInbox model =
    ( { model | inbox = Remote.refresh model.inbox, inboxAsked = model.inboxAsked + 1 }
    , send model.locale Api.inbox GotInbox
    )



-- markInbox (Api.dismiss [ id ]) model


markInbox : (Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Api.Inbox) )) -> Model -> ( Model, Cmd Msg )
markInbox mark model =
    let
        ( newKeys, request ) =
            mark model.keys
    in
    ( { model | keys = newKeys, inboxAsked = model.inboxAsked + 1, markFailed = Nothing }
    , send model.locale request InboxMarked
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotInbox result ->
            gotInbox result model

        InboxMarked reply ->
            let
                ( newKeys, result ) =
                    Api.settle reply model.keys

                next =
                    { model | keys = newKeys }
            in
            case result of
                Ok _ ->
                    gotInbox result next

                Err problem ->
                    -- no failed read: the inbox stays as it was
                    answered identity { next | markFailed = Just problem }


gotInbox : Result Remote.Problem Api.Inbox -> Model -> ( Model, Cmd Msg )
gotInbox result =
    answered
        (\model ->
            { model
                | inbox = Remote.settle model.inbox result
                , markFailed =
                    case ( result, Maybe.map isLost model.markFailed ) of
                        ( Ok _, Just True ) ->
                            -- the inbox shows now what became of the mark
                            Nothing

                        _ ->
                            model.markFailed
            }
        )



-- the answer never came, so the mark may have gone through


isLost : Remote.Problem -> Bool
isLost problem =
    List.member (Remote.kind problem) [ Remote.network, Remote.timeout ]


answered : (Model -> Model) -> Model -> ( Model, Cmd Msg )
answered change model =
    if model.inboxAsked > 1 then
        ( { model | inboxAsked = model.inboxAsked - 1, inboxPassed = True }, Cmd.none )

    else if model.inboxPassed then
        askInbox { model | inboxAsked = 0, inboxPassed = False }

    else
        ( change { model | inboxAsked = 0 }, Cmd.none )



-- with every answer about changes that carries the numbers of `Ctx.Unread`


syncInbox : { unread : Int, newest : Int } -> Model -> ( Model, Cmd Msg )
syncInbox news model =
    case Remote.toMaybe model.inbox of
        Just current ->
            if model.inboxAsked == 0 && news /= { unread = current.unread, newest = newestIn current } then
                askInbox model

            else
                ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


newestIn : Api.Inbox -> Int
newestIn current =
    List.head current.items |> Maybe.map .id |> Maybe.withDefault 0



-- in the bell, above the notices


viewMarkFailed : Model -> Html Msg
viewMarkFailed model =
    case model.markFailed of
        Just problem ->
            Alert.view
                [ Alert.tone Danger
                , Alert.title
                    (Locale.pick model.locale
                        (if isLost problem then
                            { en = "It is not certain that the notifications were changed", nb = "Det er ikke sikkert at varslene ble endret" }

                         else
                            { en = "The notifications were not changed", nb = "Varslene ble ikke endret" }
                        )
                    )
                ]
                (Remote.detail model.locale problem |> Maybe.withDefault (Remote.title model.locale problem))

        Nothing ->
            Html.text ""



-- THE TESTS


inboxOf : List Int -> Api.Inbox
inboxOf ids =
    { items = List.map (\id -> { id = id, at = Time.millisToPosix 0, kind = "k", params = Dict.empty, entity = "", entityId = 0, unread = True }) ids
    , unread = List.length ids
    }


run : Msg -> Model -> Model
run msg model =
    Tuple.first (update msg model)


loaded : Model
loaded =
    { locale = Locale.en, keys = Api.keys "visit", inbox = Remote.Loading, inboxAsked = 0, inboxPassed = False, markFailed = Nothing }
        |> (askInbox >> Tuple.first)
        |> run (GotInbox (Ok (inboxOf [ 2, 1 ])))


{-| The answer to a dismissal of notice 1, with the inbox as text.
-}
dismissed : Model -> Msg
dismissed model =
    (Tuple.second (Api.dismiss [ 1 ] model.keys)).read
        (Api.Answered 200 """{"items":[{"id":2,"at":0,"kind":"k","params":{},"entity":"","entityId":0,"unread":true}],"unread":1}""")
        |> InboxMarked


{-| A dismissal of notice 1 that got this answer.
-}
refused : Api.Answer -> Model -> Msg
refused answer model =
    (Tuple.second (Api.dismiss [ 1 ] model.keys)).read answer |> InboxMarked


marked : Model -> Model
marked =
    markInbox (Api.dismiss [ 1 ]) >> Tuple.first


forbidden : Api.Answer
forbidden =
    Api.Answered 403 """{"code":"forbidden","message":"Not while you act for somebody else."}"""


shown : Model -> ( List Int, Bool )
shown model =
    ( Remote.toMaybe model.inbox |> Maybe.map (.items >> List.map .id) |> Maybe.withDefault [], Remote.isRefreshing model.inbox )


suite : Test
suite =
    describe "the notifications example of Klar.Api"
        [ test "one answer is shown as it is" <|
            \_ ->
                let
                    asked =
                        Tuple.first (markInbox (Api.dismiss [ 1 ]) loaded)
                in
                run (dismissed asked) asked |> shown |> Expect.equal ( [ 2 ], False )
        , test "an older answer that comes last is passed over, and the inbox is asked for again" <|
            \_ ->
                let
                    asked =
                        loaded |> (askInbox >> Tuple.first) |> (markInbox (Api.dismiss [ 1 ]) >> Tuple.first)

                    both =
                        asked |> run (dismissed asked) |> run (GotInbox (Ok (inboxOf [ 2, 1 ])))
                in
                Expect.equal
                    [ ( both.inboxAsked, shown both ), ( 0, shown (run (GotInbox (Ok (inboxOf [ 2 ]))) both) ) ]
                    [ ( 1, ( [ 2, 1 ], True ) ), ( 0, ( [ 2 ], False ) ) ]
        , test "the order of the answers makes no difference" <|
            \_ ->
                let
                    asked =
                        loaded |> (askInbox >> Tuple.first) |> (markInbox (Api.dismiss [ 1 ]) >> Tuple.first)
                in
                asked
                    |> run (GotInbox (Ok (inboxOf [ 2, 1 ])))
                    |> run (dismissed asked)
                    |> (\model -> ( model.inboxAsked, model.inboxPassed ))
                    |> Expect.equal ( 1, False )
        , test "the numbers of the server ask for the inbox when it shows others, and only then" <|
            \_ ->
                [ { unread = 2, newest = 2 }, { unread = 3, newest = 3 }, { unread = 1, newest = 2 }, { unread = 2, newest = 3 } ]
                    |> List.map (\news -> (syncInbox news loaded |> Tuple.first).inboxAsked)
                    |> Expect.equal [ 0, 1, 1, 1 ]
        , test "a refresh that failed is asked for again by the next answer with the same numbers" <|
            \_ ->
                let
                    news =
                        { unread = 3, newest = 3 }

                    failed =
                        syncInbox news loaded |> Tuple.first |> run (GotInbox (Api.inbox.read Api.NoAnswer))
                in
                ( failed.inboxAsked, (syncInbox news failed |> Tuple.first).inboxAsked )
                    |> Expect.equal ( 0, 1 )
        , test "while an answer is awaited the numbers ask for nothing" <|
            \_ ->
                loaded
                    |> (askInbox >> Tuple.first)
                    |> (syncInbox { unread = 3, newest = 3 } >> Tuple.first)
                    |> .inboxAsked
                    |> Expect.equal 1
        , test "a mark that fails leaves the inbox as it was, and is told on its own" <|
            \_ ->
                [ Api.NoAnswer, forbidden, Api.Answered 500 "" ]
                    |> List.map (\answer -> marked loaded |> run (refused answer loaded))
                    |> List.map (\model -> ( model.inbox == loaded.inbox, model.inboxAsked, model.markFailed /= Nothing ))
                    |> Expect.equal (List.repeat 3 ( True, 0, True ))
        , test "it leaves an inbox that is old as old as it was" <|
            \_ ->
                let
                    old =
                        loaded |> (askInbox >> Tuple.first) |> run (GotInbox (Api.inbox.read Api.TimedOut))
                in
                (marked old |> run (refused forbidden old)).inbox
                    |> Expect.equal old.inbox
        , test "a mark that fails while the inbox is read: the inbox is asked for once more, and the failure stays" <|
            \_ ->
                let
                    asked =
                        loaded |> (askInbox >> Tuple.first) |> marked

                    both =
                        asked |> run (refused forbidden loaded) |> run (GotInbox (Ok (inboxOf [ 3, 2, 1 ])))

                    after =
                        both |> run (GotInbox (Ok (inboxOf [ 3, 2, 1 ])))
                in
                Expect.equal
                    [ ( both.inboxAsked, shown both, both.markFailed /= Nothing ), ( after.inboxAsked, shown after, after.markFailed /= Nothing ) ]
                    [ ( 1, ( [ 2, 1 ], True ), True ), ( 0, ( [ 3, 2, 1 ], False ), True ) ]
        , test "a mark whose answer was lost is not certain, and an inbox that is read later settles it" <|
            \_ ->
                let
                    lost answer =
                        marked loaded |> run (refused answer loaded)

                    readAgain result =
                        lost Api.NoAnswer |> (askInbox >> Tuple.first) |> run (GotInbox result)

                    doubt =
                        "It is not certain that the notifications were changed"

                    alertOf model =
                        Html.div [] [ viewMarkFailed model ] |> Query.fromHtml
                in
                Expect.all
                    [ \_ -> alertOf (lost Api.NoAnswer) |> Query.has [ Selector.text doubt ]
                    , \_ -> alertOf (lost Api.TimedOut) |> Query.has [ Selector.text doubt ]
                    , \_ -> alertOf (readAgain (Api.inbox.read Api.NoAnswer)) |> Query.has [ Selector.text doubt ]
                    , \_ -> alertOf (readAgain (Ok (inboxOf [ 2 ]))) |> Query.hasNot [ Selector.text doubt ]
                    , \_ -> alertOf (lost forbidden) |> Query.hasNot [ Selector.text doubt ]
                    ]
                    ()
        , test "a read that fails is no failed mark" <|
            \_ ->
                loaded
                    |> (askInbox >> Tuple.first)
                    |> run (GotInbox (Api.inbox.read Api.NoAnswer))
                    |> (\model -> ( Remote.isStale model.inbox, model.markFailed ))
                    |> Expect.equal ( True, Nothing )
        , test "the bell says that the notices were not changed, and why, until the next mark" <|
            \_ ->
                let
                    failed =
                        marked loaded |> run (refused forbidden loaded)

                    sees texts model =
                        Html.div [] [ viewMarkFailed model ] |> Query.fromHtml |> Query.has (List.map Selector.text texts)
                in
                Expect.all
                    [ sees [ "The notifications were not changed", "Not while you act for somebody else." ]
                    , \model -> sees [ "Varslene ble ikke endret" ] { model | locale = Locale.nb }
                    , \model -> (marked model).markFailed |> Expect.equal Nothing
                    ]
                    failed
        , test "an empty inbox and no notice are the same" <|
            \_ ->
                loaded
                    |> run (GotInbox (Ok (inboxOf [])))
                    |> (syncInbox { unread = 0, newest = 0 } >> Tuple.first)
                    |> .inboxAsked
                    |> Expect.equal 0
        ]
