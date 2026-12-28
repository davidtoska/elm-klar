module Klar.Api exposing
    ( Request, Answer(..), get, query, read
    , Keys, keys, write, writeAnew, Reply, settle, result, newKey, newKeys
    , submissionError, sessionEnded, code, fields
    , listParams, queryParams, pageDecoder
    , savePreferences
    , views, saveViews
    , Notification, Inbox, inbox, markRead, dismiss
    )

{-| The client side of a klar-go server: what to send, how to read every answer, and the
`Idempotency-Key` of every write.

Use when: the server is built on klar-go (the Go package in the Klar repository), or answers in the same way.
Do not use when: the server speaks another protocol. Map its errors to a `Remote.Problem` yourself, as `Remote.withBody` shows.
Quick path: `keys`, `get`, `write`, `settle`, `submissionError`

The module sends nothing. It makes a `Request`, which is plain data and the function that
reads the answer, and one small module of your application sends it: the adapter, the only
place that imports `elm/http`. Copy it as it is:

    module Transport exposing (answerOf, send)

    import Http
    import Klar.Api as Api
    import Klar.Locale as Locale exposing (Locale)

    send : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
    send locale request toMsg =
        Http.request
            { method = request.method
            , headers =
                Http.header "Accept-Language" (Locale.toCode locale)
                    :: List.map (\( name, value ) -> Http.header name value) request.headers
            , url = request.url
            , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
            , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
            , timeout = Just 20000
            , tracker = Nothing
            }

    either : Result a a -> a
    either result =
        case result of
            Ok a ->
                a

            Err a ->
                a

    answerOf : Http.Response String -> Api.Answer
    answerOf response =
        case response of
            Http.GoodStatus_ meta text ->
                Api.Answered meta.statusCode text

            Http.BadStatus_ meta text ->
                Api.Answered meta.statusCode text

            Http.Timeout_ ->
                Api.TimedOut

            Http.NetworkError_ ->
                Api.NoAnswer

            Http.BadUrl_ _ ->
                Api.Answered 0 ""

A page that reads a customer and saves the name, with that adapter:

    import Json.Decode as Decode exposing (Decoder)
    import Json.Encode as Encode
    import Klar.Api as Api
    import Klar.Form.Submission as Submission
    import Klar.Locale as Locale exposing (Locale)
    import Klar.Remote as Remote exposing (Remote)
    import Transport

    type alias Customer =
        { id : Int, name : String, revision : Int }

    type alias Model =
        { locale : Locale
        , keys : Api.Keys
        , customer : Remote Customer
        , submission : Submission.State
        }

    type Msg
        = GotCustomer (Result Remote.Problem Customer)
        | Save Customer
        | Saved Submission.Ticket (Api.Reply Customer)
        | SubmissionMsg Submission.Msg

    -- visit: a text that no other visit has, from the flags (see "The seed" below)
    init : String -> ( Model, Cmd Msg )
    init visit =
        ( { locale = Locale.default
          , keys = Api.keys visit
          , customer = Remote.Loading
          , submission = Submission.init "customer"
          }
        , Transport.send Locale.default (Api.get "/api/customers/7" customerDecoder) GotCustomer
        )

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            GotCustomer result ->
                ( { model | customer = Remote.settle model.customer result }, Cmd.none )

            Save customer ->
                let
                    attempt =
                        Submission.begin (Ok customer) model.submission

                    next =
                        { model | submission = attempt.state }
                in
                case attempt.request of
                    Just { ticket, values } ->
                        let
                            ( newKeys, request ) =
                                Api.write
                                    { method = "PUT"
                                    , url = "/api/customers/" ++ String.fromInt values.id
                                    , body = Just (encodeCustomer values)
                                    }
                                    customerDecoder
                                    model.keys
                        in
                        ( { next | keys = newKeys }
                        , Cmd.batch
                            [ Cmd.map SubmissionMsg attempt.cmd
                            , Transport.send model.locale request (Saved ticket)
                            ]
                        )

                    Nothing ->
                        ( next, Cmd.map SubmissionMsg attempt.cmd )

            Saved ticket reply ->
                let
                    ( newKeys, result ) =
                        Api.settle reply model.keys

                    ( submission, cmd ) =
                        Submission.finish ticket
                            (result |> Result.map (\_ -> "Saved.") |> Result.mapError Api.submissionError)
                            model.submission
                in
                ( { model
                    | keys = newKeys
                    , submission = submission
                    , customer = result |> Result.map Remote.Loaded |> Result.withDefault model.customer
                  }
                , Cmd.map SubmissionMsg cmd
                )

            SubmissionMsg inner ->
                Submission.update inner model.submission
                    |> Tuple.mapBoth (\state -> { model | submission = state }) (Cmd.map SubmissionMsg)

    customerDecoder : Decoder Customer
    customerDecoder =
        Decode.map3 Customer
            (Decode.field "id" Decode.int)
            (Decode.field "name" Decode.string)
            (Decode.field "revision" Decode.int)

    encodeCustomer : Customer -> Encode.Value
    encodeCustomer customer =
        Encode.object
            [ ( "name", Encode.string customer.name )
            , ( "revision", Encode.int customer.revision )
            ]


# Requests

**A `Request` holds a function, so it goes straight to the adapter**: never keep it in the
model or in a message (Elm cannot compare it, and the time travel of the debugger
cannot show it). What comes back, a `Result` or a `Reply`, is plain data.

The adapter may change a request with a record update, for example to put a prefix in front
of the address: `{ request | url = "/tenant" ++ request.url }`.

**The language** is the header `Accept-Language` that the adapter sends. A klar-go server
that keeps the person's preferences lets the stored language win.

**In a test** no server is needed: `read` of a request makes the answer, a reply too.

    request.read (Api.Answered 200 "{\"id\":7,\"name\":\"Fjord Foods\",\"revision\":2}")

@docs Request, Answer, get, query, read


# Writes

A klar-go server asks every write for an `Idempotency-Key` and writes once per key: the same
request with the same key gets the first answer again, for a day. So a key names one write
that the person means to make, and "Try again" after a lost answer must send the same key.
`Keys` does that: `write` gives the key, and `settle` reads the answer and decides whether
the key is used up. The answer to a write is a `Reply`: give each one to `settle`.

  - **Keep the new `Keys`** of `write` and of `settle` in the model. Without those of
    `write`, the next write gets the same key as this one.
  - **The seed** of `keys` is a text that no other visit has or had, made in JavaScript and
    given in the flags. With a repeated seed the server may answer a new write with an old
    answer, and write nothing. `crypto.randomUUID` exists only on https and on localhost, and a
    page that calls it on another address stays blank, so give it something to fall back on:
    `window.crypto && crypto.randomUUID ? crypto.randomUUID() : new Date().getTime().toString(36) + Math.random().toString(36).slice(2)`.
  - **Prefer one `Keys` in the root model**, handed to the pages with the session. A page
    with a `Keys` of its own needs a seed of its own, for each time it is opened: the
    visit, a counter, and a word when one page holds two (`visit ++ "-7-lines"`).
  - **`write` or `writeAnew`?** `write` for what adds something (an order, a payment, a
    message) or sends a record with its revision: the same write again, after a lost answer,
    must not do it twice. `writeAnew` for a press that sets how things shall be and may be
    done twice (close, deactivate, publish, "confirm all").
  - **Why it matters.** The answer to `POST /close` is lost, somebody opens the record again,
    and the person presses Close once more. With `write` the second press has the key of
    the first: the server repeats its old answer, the page says "closed", and the record is
    open. A "confirm all" pressed again leaves out the records that came in between.
  - **`writeAnew` runs the handler again**, so the handler must take a repeat well: no second
    message to anybody, and an ordinary answer, not a 409, when things are so already. The
    first press may have gone through without the person knowing.
  - **What does both** (it sets a state and pages somebody each time) needs `write`, and
    something in the body that every such change raises, such as the id of the record's newest
    event. A revision that only edits raise does not help. **Read it when the wish begins, and
    keep it until the server has answered**: at the first press, or when the dialog opens. The
    page often loads the record again after a lost answer, and then the first press has raised
    it already: read at each press, "Try again" is another write, and somebody is paged twice.
    The handler must know the field: `Ctx.Decode` of klar-go refuses one it does not declare.
  - **A form in a dialog that is opened again is a new wish.** Two orders with the same lines
    can be meant. Give the dialog a `Keys` of its own at each opening; then only "Try again"
    inside the open dialog is the same write. `newKeys` makes them from the page's `Keys`.
    Do not make them from the dialog's own: each opening would make the seed longer, and
    klar-go refuses a key that is too long.
  - **The time of the press does not belong in the body.** It makes every retry a new write.
    Send "for 60 minutes" and let the server read its clock.
  - **Another server than klar-go** may use `Keys` and `read` too, if it stores only the
    answers of writes that went well, as klar-go does. A server that stores refusals as
    well would repeat the old refusal to the same body, since the key is kept after one.

@docs Keys, keys, write, writeAnew, Reply, settle, result, newKey, newKeys


# Problems

Every failure is a `Remote.Problem`, so it goes to a `Remote`, a toast or a form as it is.
Its explanation is the server's `message`, in the language of the request, and the whole
body stays in it: the record as it is now, after a 409, is
`Remote.extension "current" customerDecoder problem`.

A session that ended is one question, asked where all the answers come in:

    if Api.sessionEnded problem then
        signOut model

    else
        ( { model | customer = Remote.settle model.customer (Err problem) }, Cmd.none )

When another person signs in without a reload, start from an empty model (keep the `Keys`), and
drop the answers that were asked for before: the views and the inbox of the one before must be
neither shown nor saved.

**Signing out** is a write as any other (`DELETE /api/session`). If its answer is lost and the
person signs in and out again, the same key is sent, and klar-go ends the new session too.
Go to the sign-in page after an `Ok`, or when `sessionEnded` is `True`. After any other failure
the session may still live, and whoever reloads the page is signed in: stay, say so, and let
the person try again.

**Signing in** is a `query`, not a write: it takes no key. A wrong password is a 401 too, but
no session has ended, so `sessionEnded` is `False` and `submissionError` gives the form the
server's text.

    signIn : String -> String -> Api.Request (Result Remote.Problem ())
    signIn email password =
        Api.query "/api/session"
            (Encode.object [ ( "email", Encode.string email ), ( "password", Encode.string password ) ])
            (Decode.succeed ())

@docs submissionError, sessionEnded, code, fields


# Lists

A [Klar.ServerList](Klar-ServerList) and the `Ctx.Page` of klar-go speak to each other
through `listParams` and `pageDecoder`:

    -- one of the `requests` of a step; the answer goes to `ServerList.got request result`
    if noOrder request then
        Task.perform (GotOrders request) (Task.succeed (Ok { rows = [], total = Just 0 }))

    else
        Transport.send model.locale
            (Api.get (ordersUrl request) (Api.pageDecoder orderDecoder))
            (GotOrders request)

The filter bar's rule becomes the parameters that the handler reads, such as
`status=open,packed`:

    import Klar.Rule as Rule exposing (Rule)
    import Klar.ServerList as ServerList
    import Url.Builder

    type alias Order =
        { id : Int, status : String }

    orderFields : List (Rule.Field Order)
    orderFields =
        [ Rule.choiceField "status"
            "Status"
            [ { value = "open", label = "Open" }, { value = "packed", label = "Packed" } ]
            .status
            |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
        ]

    ordersUrl : ServerList.Request -> String
    ordersUrl request =
        Url.Builder.absolute [ "api", "orders" ] (Api.listParams statusParam request)

    statusParam : Rule -> List Url.Builder.QueryParameter
    statusParam rule =
        case Rule.valuesOf orderFields "status" rule of
            Just ((_ :: _) as values) ->
                [ Url.Builder.string "status" (String.join "," values) ]

            _ ->
                []

    noOrder : ServerList.Request -> Bool
    noOrder request =
        Rule.valuesOf orderFields "status" request.rule == Just []

**A filter that no row can match** ("Status is Open" and "Status is Packed") gives
`Just []`. A parameter without values usually means "all" to a server, so such a request is
not sent: `noOrder` answers it with an empty page.

**A live tail** (a list that calls `ServerList.rowsAdded`) sends the `offset` and the
`limit` of the request itself, in place of `listParams`: while new rows wait at the top,
`offset` is moved past them and the page is not.

@docs listParams, queryParams, pageDecoder


# Preferences

For a server that has turned on `ServePreferences`. Reading them needs no request: they are
in the answer about the session, as `preferences`, and `Settings.preferencesDecoder` puts
them onto the settings the program has. `null`, for a person who never chose, keeps those.

An application with keys of its own (a theme, a time zone) sends them with `writeAnew`, as a
`PUT` to `/api/preferences`; the server lays the keys sent over the ones it has.

A page that loads text written by the server again when the language changes does so when
the answer to `savePreferences` has come, not beside it: before that the server
still answers in the old language.

@docs savePreferences


# Saved views

For a server that has turned on `ServeViews`. `views` gives what `ServerList.setViews`
takes, and `saveViews` takes the `save` of a `ServerList.Step` as it is. The views that
everybody has are constants of the application, locked (`builtIn` below); the server knows
only the person's own.

**Keep the answer as a `Remote`** and give it to the button, with a retry. A save writes the
whole list, so one that is made from a list that is not the server's removes views. Three rules
prevent it, and the code below follows them:

  - The `Remote` is `Loading` while the views are read, the second time too (not
    `Remote.refresh`, which leaves the changes open). The button offers no change until the
    views have come, but only when it knows.
  - The views are not read while a save is on its way or has failed, since the answer could be
    the list from before it. They are read when the save has gone well.
  - Only the answer to the latest question counts.

Read them again when the language changes: the names of the built-in views are put in when the
answer is read. **A step gives a save once.** When it fails, the change is on the screen and
not on the server, so say so, and offer to send the list again; the next change sends it too.

    import Html exposing (Html)
    import Klar.Api as Api
    import Klar.ErrorState as ErrorState
    import Klar.Locale as Locale exposing (Locale)
    import Klar.Remote as Remote exposing (Remote)
    import Klar.Rule as Rule
    import Klar.SavedViews as SavedViews exposing (SavedView)
    import Klar.ServerList as ServerList
    import Transport

    type alias Order =
        { id : Int, status : String }

    builtIn : Locale -> List SavedView
    builtIn locale =
        [ SavedViews.savedView (Locale.pick locale { en = "Open", nb = "Åpne" }) (Rule.is "status" "open")
            |> SavedViews.withKey "open"
            |> SavedViews.asLocked
        ]

    type alias Model =
        { locale : Locale
        , keys : Api.Keys
        , orders : ServerList.State Int Order
        , storedViews : Remote (List SavedView)
        , viewsSave : Remote () -- the latest save; Loaded () from the start
        , viewsTurn : Int -- the number of the latest read or save
        , readViewsLater : Bool
        }

    type Msg
        = OrdersMsg (ServerList.Msg Order)
        | LoadViews
        | GotViews Int (Result Remote.Problem (List SavedView))
        | SaveViewsAgain
        | ViewsSaved Int (Api.Reply ())

    -- at the start, for LoadViews, and when the language has changed
    loadViews : Model -> ( Model, Cmd Msg )
    loadViews model =
        let
            turn =
                model.viewsTurn + 1
        in
        case model.viewsSave of
            Remote.Loaded () ->
                ( { model | storedViews = Remote.Loading, viewsTurn = turn, readViewsLater = False }
                , Transport.send model.locale (Api.views "orders" (builtIn model.locale)) (GotViews turn)
                )

            _ ->
                ( { model | readViewsLater = True }, Cmd.none )

    -- the `save` of a step
    saveViews : List SavedView -> Model -> ( Model, Cmd Msg )
    saveViews all model =
        let
            turn =
                model.viewsTurn + 1

            ( newKeys, request ) =
                Api.saveViews "orders" all model.keys
        in
        ( { model | keys = newKeys, viewsSave = Remote.Loading, viewsTurn = turn }
        , Transport.send model.locale request (ViewsSaved turn)
        )

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            OrdersMsg inner ->
                follow model (ServerList.update inner model.orders)

            LoadViews ->
                loadViews model

            GotViews turn result ->
                let
                    next =
                        { model | storedViews = Remote.settle model.storedViews result }
                in
                if turn /= model.viewsTurn then
                    ( model, Cmd.none )

                else
                    case result of
                        Ok list ->
                            follow next (ServerList.setViews list next.orders)

                        Err _ ->
                            ( next, Cmd.none )

            SaveViewsAgain ->
                saveViews (ServerList.savedViews model.orders) model

            ViewsSaved turn reply ->
                let
                    ( newKeys, result ) =
                        Api.settle reply model.keys

                    next =
                        { model | keys = newKeys }
                in
                if turn /= model.viewsTurn then
                    ( next, Cmd.none )

                else
                    case result of
                        Ok () ->
                            if model.readViewsLater then
                                loadViews { next | viewsSave = Remote.Loaded () }

                            else
                                ( { next | viewsSave = Remote.Loaded () }, Cmd.none )

                        Err problem ->
                            ( { next | viewsSave = Remote.Failed problem }, Cmd.none )

    -- the one place that turns a step into commands; send `step.requests` here too
    follow : Model -> ServerList.Step Int Order -> ( Model, Cmd Msg )
    follow model step =
        let
            ( next, saving ) =
                case step.save of
                    Just all ->
                        saveViews all model

                    Nothing ->
                        ( model, Cmd.none )
        in
        ( { next | orders = step.state }, Cmd.batch [ Cmd.map OrdersMsg step.cmd, saving ] )

    viewViews : Model -> Html Msg
    viewViews model =
        Html.div []
            [ ServerList.viewSavedViews OrdersMsg
                [ SavedViews.remote model.storedViews, SavedViews.onRetry LoadViews ]
                model.orders
            , case model.viewsSave of
                Remote.Failed problem ->
                    ErrorState.view [ ErrorState.compact, ErrorState.onRetry SaveViewsAgain ] problem

                _ ->
                    Html.text ""
            ]

@docs views, saveViews


# Notifications

For a server that has turned on `ServeNotifications`: the data of a
[Klar.NotificationCenter](Klar-NotificationCenter). The server sends a `kind` and the
`params` of the sentence, and the application words them in the person's language and knows
which page `entity` and `entityId` open.

    import Klar.Locale as Locale exposing (Locale)

    sentence : Locale -> Api.Notification -> String
    sentence locale notice =
        let
            param name =
                Dict.get name notice.params |> Maybe.withDefault ""
        in
        case notice.kind of
            "bill.rejected" ->
                Locale.pick locale
                    { en = param "by" ++ " rejected bill " ++ param "number"
                    , nb = param "by" ++ " avviste regning " ++ param "number"
                    }

            _ ->
                notice.kind

"Mark all as read" is `markRead` with the ids that are on the screen, so a notice that came
meanwhile stays unread.

**The number on the bell stays right** when the page asks the server at intervals what has
changed, and that answer carries the numbers of `Ctx.Unread`. Compare them with what the inbox
shows, not with the numbers of the answer before: then an inbox that could not be read, or that
came from an older answer, is asked for again by itself. That is `syncInbox` below; call it once per
answer, not in every `update`.

**Marking answers the whole inbox**, so `inbox`, `markRead` and `dismiss` all end in one place.
Two of them can be on their way at once, and nothing says which of them the server answered
last: an older answer would bring a dismissed notice back. So an answer that comes while
another is awaited is passed over, and the inbox is asked for once more at the end.

**A mark that fails is not a failed read.** The inbox on the screen is as good as before, so its
problem does not go into the `Remote`: the bell would say "Old data" and offer to read again,
and nobody would learn that the notice was not dismissed. Keep it on its own and say so, as
`viewMarkFailed` does, or in a toast. When the answer was lost, the mark may have gone through: say
that it is not certain, and take the words away when the inbox has been read again.

    import Html exposing (Html)
    import Klar.Alert as Alert
    import Klar.Api as Api
    import Klar.Locale as Locale exposing (Locale)
    import Klar.Remote as Remote exposing (Remote)
    import Klar.Theme exposing (Tone(..))
    import Transport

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
        , Transport.send model.locale Api.inbox GotInbox
        )

    -- markInbox (Api.dismiss [ id ]) model
    markInbox : (Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Api.Inbox) )) -> Model -> ( Model, Cmd Msg )
    markInbox mark model =
        let
            ( newKeys, request ) =
                mark model.keys
        in
        ( { model | keys = newKeys, inboxAsked = model.inboxAsked + 1, markFailed = Nothing }
        , Transport.send model.locale request InboxMarked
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

@docs Notification, Inbox, inbox, markRead, dismiss

-}

import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Time
import Url.Builder



-- REQUESTS


{-| What to send, and how to read what comes back: `read` turns the `Answer` into what the
message carries (a `Result` for `get` and `query`, a `Reply` for `write`). Give it to your
adapter at once; it holds a function, so it does not belong in a model or a message.
-}
type alias Request answer =
    { method : String
    , url : String
    , headers : List ( String, String )
    , body : Maybe Encode.Value
    , read : Answer -> answer
    }


{-| What came back, whatever sent the request: `Answered` with the status and the text of
the body, for good and bad statuses alike; `TimedOut` when the adapter stopped waiting;
`NoAnswer` when there was no contact.
-}
type Answer
    = Answered Int String
    | TimedOut
    | NoAnswer


{-| Reads something: a `GET` of the address. An answer with no body is read as `null`.

    Api.get "/api/customers/7" customerDecoder

-}
get : String -> Decoder a -> Request (Result Remote.Problem a)
get url decoder =
    { method = "GET", url = url, headers = [], body = Nothing, read = read decoder }


{-| Asks a question that needs a body: a `POST` without a key, for a route that klar-go
serves with `App.Query` and for signing in (`POST /api/session`). For anything that changes
data, use `write`.

    Api.query "/api/routes/plan" (encodeStops stops) planDecoder

-}
query : String -> Encode.Value -> Decoder a -> Request (Result Remote.Problem a)
query url body decoder =
    { method = "POST", url = url, headers = [], body = Just body, read = read decoder }


{-| Reads an answer: the decoded body, or the `Remote.Problem` it stands for. `get`,
`query` and `write` use it; call it yourself for what you send yourself, such as an upload:
`Http.expectStringResponse toMsg (Transport.answerOf >> Api.read fileDecoder)`.

| Answer | Kind of the problem | Code drawn beside it |
|---|---|---|
| `NoAnswer`, `TimedOut` | `network`, `timeout` | none |
| 200-299 that does not decode | `unknown` | `decode` |
| 400, 413, 415, 422 | `validation` | none |
| 401, 403, 404, 409, 429 | `unauthorized`, `forbidden`, `notFound`, `conflict`, `tooManyRequests` | none |
| 500-599 | `server` | the `code` of the body, else the status |
| anything else | `unknown` | the status (none for 0) |

A 200-299 with an empty body (204) is read as `null`, so `Decode.succeed ()` fits it. The
explanation is the server's `message`; for a 422 it is the texts of `fields`, when there are
any. Another refusal is explained by its `fields` only when it has no `message`, and by the
ready-made text of the kind when it has neither. The body stays in the problem, for
`Remote.extension`.

-}
read : Decoder a -> Answer -> Result Remote.Problem a
read decoder answer =
    case answer of
        NoAnswer ->
            Err (Remote.problem Remote.network)

        TimedOut ->
            Err (Remote.problem Remote.timeout)

        Answered status text ->
            if status >= 200 && status < 300 then
                Decode.decodeString decoder
                    (if String.isEmpty (String.trim text) then
                        "null"

                     else
                        text
                    )
                    |> Result.mapError
                        (\_ ->
                            Remote.problem Remote.unknown
                                |> Remote.withCode undecodable
                                |> Remote.withBody (bodyOf text)
                        )

            else
                Err (refusal status text)


{-| The code drawn beside an answer that went well and could not be read.
-}
undecodable : String
undecodable =
    "decode"


bodyOf : String -> Encode.Value
bodyOf text =
    Decode.decodeString Decode.value text |> Result.withDefault Encode.null


{-| The problem of an answer outside 200-299.
-}
refusal : Int -> String -> Remote.Problem
refusal status text =
    let
        problem =
            Remote.problem (kindOf status) |> Remote.withBody (bodyOf text)

        fieldTexts =
            if isKeyProblem problem then
                []

            else
                fields problem |> Dict.values |> List.filter isWritten |> distinct

        ofFields =
            if List.isEmpty fieldTexts then
                Nothing

            else
                Just (String.join " " fieldTexts)

        -- a 422 says what is wrong field by field; in another refusal the message is the whole
        -- sentence, and a field may hold a part of it, or a value for the program
        detail =
            if status == 422 then
                firstOf ofFields (message problem)

            else
                firstOf (message problem) ofFields

        drawnCode =
            if status >= 500 && status < 600 then
                if isWritten (code problem) then
                    Just (code problem)

                else
                    Just (String.fromInt status)

            else if kindOf status == Remote.unknown && status /= 0 then
                Just (String.fromInt status)

            else
                Nothing
    in
    problem
        |> with Remote.withDetail detail
        |> with Remote.withCode drawnCode


firstOf : Maybe a -> Maybe a -> Maybe a
firstOf first second =
    if first == Nothing then
        second

    else
        first


with : (String -> Remote.Problem -> Remote.Problem) -> Maybe String -> Remote.Problem -> Remote.Problem
with set maybeText problem =
    case maybeText of
        Just text ->
            set text problem

        Nothing ->
            problem


kindOf : Int -> Remote.Kind
kindOf status =
    case status of
        400 ->
            Remote.validation

        401 ->
            Remote.unauthorized

        403 ->
            Remote.forbidden

        404 ->
            Remote.notFound

        409 ->
            Remote.conflict

        413 ->
            Remote.validation

        415 ->
            Remote.validation

        422 ->
            Remote.validation

        429 ->
            Remote.tooManyRequests

        _ ->
            if status >= 500 && status < 600 then
                Remote.server

            else
                Remote.unknown


isWritten : String -> Bool
isWritten text =
    not (String.isEmpty (String.trim text))


{-| Each text once, at its first place.
-}
distinct : List String -> List String
distinct texts =
    List.foldl
        (\text kept ->
            if List.member text kept then
                kept

            else
                text :: kept
        )
        []
        texts
        |> List.reverse



-- WRITES


{-| The writes that are on their way or failed, one per method and address, each with its
key. Make it with `keys` and keep it in the model: it is plain data.
-}
type Keys
    = Keys { seed : String, count : Int, open : Dict String { body : String, key : String } }


{-| No writes yet. The `String` is the seed that every key starts with: a text of 1 to 80
letters, digits and hyphens that no other `Keys` has or had, made in JavaScript and given in the
flags ("The seed" above has the line). An empty or longer seed gives empty keys, which the server refuses at the first
write (400 `idempotencyKeyRequired`), so the mistake is seen at once.

    Api.keys flags.visit

-}
keys : String -> Keys
keys seed =
    let
        trimmed =
            String.trim seed
    in
    Keys
        { seed =
            if String.length trimmed > 80 then
                ""

            else
                trimmed
        , count = 0
        , open = Dict.empty
        }


{-| A `POST`, `PUT`, `PATCH` or `DELETE`, with its `Idempotency-Key`. The same body to the
same address as a write that is still open (on its way, lost or refused) is that write
again and gets its key; anything else is a new write with a new key. `body = Nothing` sends
no body.

    ( newKeys, request ) =
        Api.write { method = "DELETE", url = "/api/orders/7", body = Nothing } (Decode.succeed ()) model.keys

Keep the new `Keys`, and give the `Reply` that comes back to `settle`. Make the write when
the form is valid, not before. Many different writes at once to one address (a queue of
uploads) take their keys from `newKey`, since only the latest per address is remembered.

A value in the body that the page reads again by itself (the last message seen, a version) is
taken when the wish begins, at the first press or when the dialog opens, and kept until the
server has answered. Read at each press, it makes "Try again" another write, with another key.

-}
write : { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> Keys -> ( Keys, Request (Reply a) )
write options decoder ((Keys state) as current) =
    let
        address =
            options.method ++ " " ++ options.url

        body =
            options.body |> Maybe.map (Encode.encode 0) |> Maybe.withDefault ""

        ( next, key ) =
            case Dict.get address state.open |> Maybe.andThen (sameBody body) of
                Just open ->
                    ( current, open )

                Nothing ->
                    let
                        ( Keys counted, fresh ) =
                            newKey current
                    in
                    ( Keys { counted | open = Dict.insert address { body = body, key = fresh } counted.open }, fresh )
    in
    ( next
    , { method = options.method
      , url = options.url
      , headers = [ ( "Idempotency-Key", key ) ]
      , body = options.body
      , read = \answer -> Reply { address = address, key = key, result = read decoder answer }
      }
    )


{-| As `write`, but every call is a new write with a new key, whatever is open. Use it for a
change that says how things shall be, and that does no harm when it is done twice:
deactivate, acknowledge, publish, "confirm all of these".

    ( newKeys, request ) =
        Api.writeAnew { method = "POST", url = "/api/users/7/deactivate", body = Nothing } (Decode.succeed ()) model.keys

With `write` such a press could be taken for the one before, whose answer was lost, and be
answered as that one was: the page says "done" and nothing has happened, though somebody has
undone the first one since. What adds something each time (an order, a comment, a payment)
is made with `write`, so that a retry does not add it twice.

`settle` reads the `Reply` as for `write`. Two presses can be on their way at once, and the
later one counts: disable the button until the answer has come when that matters. Use only
one of the two functions for the same method and address.

-}
writeAnew : { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> Keys -> ( Keys, Request (Reply a) )
writeAnew options decoder (Keys state) =
    write options decoder (Keys { state | open = Dict.remove (options.method ++ " " ++ options.url) state.open })


sameBody : String -> { body : String, key : String } -> Maybe String
sameBody body open =
    if open.body == body then
        Just open.key

    else
        Nothing


{-| The answer to a write. Its `Result` comes out with `settle`. It is plain data and
belongs in a message: `Saved (Api.Reply Order)`.
-}
type Reply a
    = Reply { address : String, key : String, result : Result Remote.Problem a }


{-| Reads the answer to a write, and frees its key when the write is done. Keep the new
`Keys`.

    Saved reply ->
        let
            ( newKeys, result ) =
                Api.settle reply model.keys
        in
        ( { model | keys = newKeys, order = result |> Result.map Remote.Loaded |> Result.withDefault model.order }
        , Cmd.none
        )

A write that failed is no failed read, so the record on the screen stays as it is: say what went
wrong in the form (`submissionError`) or in a toast, not in the `Remote`.

The key is freed by an `Ok`, and by the codes `alreadyDone` and `idempotencyKeyReused`,
after which the same key can never succeed. After every other failure it is kept, so the
same write sent again is known to the server if the first one arrived after all. An answer
that comes late does not touch the key of a newer write.

-}
settle : Reply a -> Keys -> ( Keys, Result Remote.Problem a )
settle (Reply reply) ((Keys state) as current) =
    let
        isOpen =
            Dict.get reply.address state.open |> Maybe.map .key |> (==) (Just reply.key)

        isDone =
            case reply.result of
                Ok _ ->
                    True

                Err problem ->
                    List.member (code problem) [ "alreadyDone", "idempotencyKeyReused" ]
    in
    ( if isOpen && isDone then
        Keys { state | open = Dict.remove reply.address state.open }

      else
        current
    , reply.result
    )


{-| What a write was answered, without touching any key: for a parent that looks at the
message of a page (has the session ended, where to go after the save), while the page itself
gives the `Reply` to `settle`. The module that made the write always settles it: `result`
alone would leave the key of a finished write open, and the same write made again would not
be done.

    case Api.result reply of
        Err problem ->
            if Api.sessionEnded problem then
                signOut model

            else
                ( model, Cmd.none )

        Ok _ ->
            ( model, Cmd.none )

-}
result : Reply a -> Result Remote.Problem a
result (Reply reply) =
    reply.result


{-| A key that you keep yourself, with the thing it belongs to: a file in an upload queue,
an item in an offline queue. Send it as the header `Idempotency-Key`, and the same one when
that item is tried again. `Keys` only counts it, and `settle` has nothing to do with it.

    ( newKeys, key ) =
        Api.newKey model.keys

-}
newKey : Keys -> ( Keys, String )
newKey (Keys state) =
    let
        count =
            state.count + 1
    in
    ( Keys { state | count = count }
    , if state.seed == "" then
        ""

      else
        state.seed ++ "-" ++ String.fromInt count
    )


{-| `Keys` of their own for a dialog or a drawer that is opened: the first part takes the
place of the `Keys` given, the second is the dialog's.

    open model =
        let
            ( kept, forDialog ) =
                Api.newKeys model.keys
        in
        { model | keys = kept, dialog = Just { keys = forDialog, form = Form.init form } }

What is saved in a dialog that has been closed and opened again is a new wish, also when it
reads as the one before; only "Try again" inside the open dialog is the same write. The writes
of the page behind keep their keys.

-}
newKeys : Keys -> ( Keys, Keys )
newKeys current =
    let
        -- a page may have the seed "<visit>-3", so a dialog's seed must be one that no counter gives
        seedOf name =
            if name == "" then
                ""

            else
                name ++ "d"
    in
    newKey current |> Tuple.mapSecond (seedOf >> keys)



-- PROBLEMS


{-| The failure of a save, for `Form.finish` and `Submission.finish`: `Rejected` with a text
per field when the server says which fields are wrong (`Spec.serverKey` ties a field of the
form to its name), `Rejected` with one text for the whole form when it refused what was sent
without naming a field (a wrong password too), and `Failed` for everything else.

    result |> Result.map (\_ -> "Saved.") |> Result.mapError Api.submissionError

A refused `Idempotency-Key` is `Failed`: it is no fault of the person's. So is the code
`conflict`, somebody else saved the record first, whatever `fields` holds. `Rejected` always
has something to show: a field with a blank text is left out.

-}
submissionError : Remote.Problem -> Submission.Error
submissionError problem =
    if isKeyProblem problem || code problem == "conflict" then
        Submission.Failed problem

    else
        case fields problem |> Dict.filter (\_ text -> isWritten text) |> Dict.toList of
            [] ->
                case message problem of
                    Just text ->
                        if Remote.kind problem == Remote.validation || code problem == "badCredentials" then
                            Submission.Rejected [ { field = "", message = text } ]

                        else
                            Submission.Failed problem

                    Nothing ->
                        Submission.Failed problem

            named ->
                Submission.Rejected (List.map (\( field, text ) -> { field = field, message = text }) named)


{-| Whether the person must sign in again: the server answered 401, and not because of a
wrong password (`badCredentials`). Ask it of every failure, in one place.
-}
sessionEnded : Remote.Problem -> Bool
sessionEnded problem =
    Remote.kind problem == Remote.unauthorized && code problem /= "badCredentials"


{-| The `code` the server gave the failure, such as `"alreadyDone"`, for a `case` of your
own; `""` when there is none. It is not `Remote.code`, the text drawn beside the problem.
-}
code : Remote.Problem -> String
code problem =
    ofRefusal "code" Decode.string problem |> Maybe.withDefault ""


{-| The texts the server gave per field, by the name of the field; empty when there are
none. A form gets them from `submissionError`.
-}
fields : Remote.Problem -> Dict String String
fields problem =
    ofRefusal "fields" (Decode.dict (Decode.maybe Decode.string)) problem
        |> Maybe.withDefault Dict.empty
        |> justValues


message : Remote.Problem -> Maybe String
message problem =
    case ofRefusal "message" Decode.string problem of
        Just text ->
            if isWritten text then
                Just text

            else
                Nothing

        Nothing ->
            Nothing


{-| A member of the body of a refusal. An answer that went well and could not be read keeps
its body too, but a `code` or `fields` in it is data (the code of a product), not a failure.
-}
ofRefusal : String -> Decoder a -> Remote.Problem -> Maybe a
ofRefusal name decoder problem =
    if Remote.kind problem == Remote.unknown && Remote.code problem == Just undecodable then
        Nothing

    else
        Remote.extension name decoder problem


{-| The server refused the `Idempotency-Key` itself. Its `fields` name the header.
-}
isKeyProblem : Remote.Problem -> Bool
isKeyProblem problem =
    String.startsWith "idempotencyKey" (code problem)


justValues : Dict String (Maybe String) -> Dict String String
justValues values =
    Dict.foldl
        (\name value kept ->
            case value of
                Just text ->
                    Dict.insert name text kept

                Nothing ->
                    kept
        )
        Dict.empty
        values



-- LISTS


{-| The parameters of a list, as the `Ctx.Page` of klar-go reads them: `page`, `pageSize`,
those of `queryParams`, what the first argument makes of the filter bar's rule, and the
page's own (`request.params`, set with `ServerList.setParams`). Those are in already: do not
add them again.

`request.offset` and `request.limit` are not read, since the page comes from
`request.query`. Only a live tail needs them, and it sends them itself (see above).

The first argument is yours, since only the application knows which fields the server
filters on: see the example above. With no filter bar it is `\_ -> []`.

    Url.Builder.absolute [ "api", "customers" ] (Api.listParams (\_ -> []) request)

The column filters of the table (`request.query.filters`) are not sent: in a `ServerList`
the filters are those of the filter bar. If the columns have filters all the same, add
them as under `queryParams`.

-}
listParams : (Rule -> List Url.Builder.QueryParameter) -> ServerList.Request -> List Url.Builder.QueryParameter
listParams toParams request =
    List.concat
        [ [ Url.Builder.int "page" request.query.page
          , Url.Builder.int "pageSize" request.query.pageSize
          ]
        , queryParams request.query
        , toParams request.rule
        , request.params
            |> List.filter (\( _, value ) -> value /= "")
            |> List.map (\( name, value ) -> Url.Builder.string name value)
        ]


{-| The search and the sort of a table, without the page: `q` (left out when nothing is
searched), and `sort` and `dir` (`asc` or `desc`) of the first sorted column, since klar-go
sorts by one. The name in `sort` is the column's `Table.columnId`. Use it for the link to
an export of all the rows, or for a plain `Table` with `Table.server`.

    Url.Builder.absolute [ "api", "orders.csv" ] (Api.queryParams (ServerList.query model.orders))

The column filters (`filters`) are not sent, since each server names them in its own way.
This is the line that adds them, for columns with `Table.filterSelect`:

    import Url.Builder


    -- Api.queryParams tableQuery ++ List.filterMap filterParam tableQuery.filters
    filterParam : ( Table.ColumnId, Table.Filter ) -> Maybe Url.Builder.QueryParameter
    filterParam ( column, filter ) =
        case filter of
            Table.OneOf values ->
                Just (Url.Builder.string (Table.columnName column) (String.join "," values))

            _ ->
                Nothing

-}
queryParams : Table.Query -> List Url.Builder.QueryParameter
queryParams tableQuery =
    let
        search =
            String.trim tableQuery.search
    in
    (if search == "" then
        []

     else
        [ Url.Builder.string "q" search ]
    )
        ++ (case tableQuery.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (case direction of
                            Table.Ascending ->
                                "asc"

                            Table.Descending ->
                                "desc"
                        )
                    ]

                [] ->
                    []
           )


{-| One page of a list, `{ "items": [...], "total": 120 }`, as the `Answer` that
`ServerList.got` takes. The argument reads one row. A missing or `null` total is `Nothing`:
the server does not count.
-}
pageDecoder : Decoder row -> Decoder (ServerList.Answer row)
pageDecoder row =
    Decode.map2 ServerList.Answer
        (Decode.field "items" (Decode.list row))
        (optional "total" Decode.int)


{-| A member that may be missing or `null`. One that is there and is something else fails.
-}
optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder =
    Decode.maybe (Decode.field name Decode.value)
        |> Decode.andThen
            (\present ->
                case present of
                    Just _ ->
                        Decode.field name (Decode.nullable decoder)

                    Nothing ->
                        Decode.succeed Nothing
            )



-- PREFERENCES


{-| Stores the person's language, mode and density: `PUT /api/preferences` with
`Settings.encodePreferences`. Send it after each change the person makes: every call is a new
write, as with `writeAnew`.

    ( newKeys, request ) =
        Api.savePreferences newSettings model.keys

-}
savePreferences : Settings -> Keys -> ( Keys, Request (Reply ()) )
savePreferences settings =
    writeAnew
        { method = "PUT"
        , url = "/api/preferences"
        , body = Just (Settings.encodePreferences settings)
        }
        (Decode.succeed ())



-- SAVED VIEWS


{-| The saved views of a list, ready for `ServerList.setViews`. The `String` is the name the
server gave the list in `ServeViews`; the views are the ones built into the application.

  - The locked ones (`SavedViews.asLocked`) are always there, first.
  - Those that are not locked are a start for a person who has never saved a view. From the
    first save on the person's own list counts, also when it is empty.
  - Then the person's own views. One with the name of a view before it gets " (2)" after its
    name (the next " (3)"), so no view is lost when a new built-in view, or its name in
    another language, takes a name that the person has used. The old name then means the
    built-in view, also in a link (`?view=Open`) and as the view that is active. Give the
    built-in views names that people are unlikely to choose themselves.
  - The default is the one the person chose. A person who never saved has the default of the
    built-in views.

Give a built-in view a key (`SavedViews.withKey`) when its name follows the language: the
server keeps a locked default by its key, or else by its name.

A stored view that cannot be read fails the whole request (kind `unknown`, code
`decode`): shown without it, the next save would delete it.

-}
views : String -> List SavedView -> Request (Result Remote.Problem (List SavedView))
views list builtIn =
    get (viewsUrl list)
        (Decode.map2 (mergeViews builtIn)
            (Decode.field "views" (Decode.nullable (Decode.list SavedViews.decoder)))
            (optional "default" Decode.string)
        )


viewsUrl : String -> String
viewsUrl list =
    Url.Builder.absolute [ "api", "saved-views", list ] []


mergeViews : List SavedView -> Maybe (List SavedView) -> Maybe String -> List SavedView
mergeViews builtIn stored default =
    let
        locked =
            List.filter .isLocked builtIn

        chosen =
            default |> Maybe.andThen (lockedDefault locked)

        noDefault =
            List.map (\saved -> { saved | isDefault = False })
    in
    case ( stored, chosen ) of
        ( Nothing, Nothing ) ->
            locked ++ List.filter (not << .isLocked) builtIn

        ( Nothing, Just name ) ->
            (locked ++ List.filter (not << .isLocked) builtIn)
                |> List.map (\saved -> { saved | isDefault = saved.isLocked && saved.name == name })

        ( Just own, Nothing ) ->
            noDefault locked ++ ownViews locked own

        ( Just own, Just name ) ->
            List.map (\saved -> { saved | isDefault = saved.name == name }) locked
                ++ noDefault (ownViews locked own)


{-| The name of the locked view that the stored default means: by key, else by name.
-}
lockedDefault : List SavedView -> String -> Maybe String
lockedDefault locked default =
    let
        first test =
            locked |> List.filter test |> List.head |> Maybe.map .name
    in
    case first (\saved -> saved.key == Just default) of
        Just name ->
            Just name

        Nothing ->
            first (\saved -> saved.name == default)


{-| The person's own views, each with a name of its own. They are never locked: a locked view
is left out when the views are saved.
-}
ownViews : List SavedView -> List SavedView -> List SavedView
ownViews locked own =
    let
        -- a new name must not be one that a later view of the person already has
        reserved =
            List.map (.name >> nameKey) own

        step saved ( taken, kept ) =
            let
                name =
                    if List.member (nameKey saved.name) taken then
                        freeName 2 (String.trim saved.name) (taken ++ reserved)

                    else
                        saved.name
            in
            ( nameKey name :: taken, { saved | name = name, isLocked = False } :: kept )
    in
    List.foldl step ( List.map (.name >> nameKey) locked, [] ) own
        |> Tuple.second
        |> List.reverse


freeName : Int -> String -> List String -> String
freeName number name taken =
    let
        candidate =
            name ++ " (" ++ String.fromInt number ++ ")"
    in
    if List.member (nameKey candidate) taken then
        freeName (number + 1) name taken

    else
        candidate


{-| A name as `SavedViews` compares names.
-}
nameKey : String -> String
nameKey name =
    String.toLower (String.trim name)


{-| Stores the views of a list: the `save` of a `ServerList.Step`, or `SavedViews.views` of
a `SavedViews.State` of your own. Give it all the views, the locked ones too: it leaves them
out of what it stores, and stores which of them is the default. The `String` is the name of
the list, as for `views`.

    Api.saveViews "orders" all model.keys

It replaces what the server has, so save only when the views have come, and do not read them
again before the answer (see the example above). A save that failed is not given again by the
next step unless something changes: send it again yourself. Every call is a new write, as with
`writeAnew`.

-}
saveViews : String -> List SavedView -> Keys -> ( Keys, Request (Reply ()) )
saveViews list all =
    let
        ( locked, own ) =
            List.partition .isLocked all

        default =
            locked
                |> List.filter .isDefault
                |> List.head
                |> Maybe.map (\saved -> Encode.string (Maybe.withDefault saved.name saved.key))
                |> Maybe.withDefault Encode.null
    in
    writeAnew
        { method = "PUT"
        , url = viewsUrl list
        , body =
            Just
                (Encode.object
                    [ ( "views", Encode.list SavedViews.encode own )
                    , ( "default", default )
                    ]
                )
        }
        (Decode.succeed ())



-- NOTIFICATIONS


{-| One notice. `kind` says what happened (`"bill.rejected"`) and `params` holds the parts of
the sentence as text: a number as `String.fromFloat` writes it, a boolean as `"true"` or
`"false"`. `entity` and `entityId` are the record it is about (`""` and `0` for none).
-}
type alias Notification =
    { id : Int
    , at : Time.Posix
    , kind : String
    , params : Dict String String
    , entity : String
    , entityId : Int
    , unread : Bool
    }


{-| The notices, newest first, and how many are unread in all. A long inbox lists only the
newest, so `unread` can be more than the list shows.
-}
type alias Inbox =
    { items : List Notification
    , unread : Int
    }


{-| The person's inbox: `GET /api/notifications`. Ask for it when the bell is first drawn,
and again when the server says that something changed.
-}
inbox : Request (Result Remote.Problem Inbox)
inbox =
    get "/api/notifications" inboxDecoder


{-| Marks the notices with these ids as read, and answers the inbox as it is then. Ids of
notices that are read or gone change nothing, so every call is a new write, as with `writeAnew`.

    Api.markRead (inbox.items |> List.filter .unread |> List.map .id) model.keys

-}
markRead : List Int -> Keys -> ( Keys, Request (Reply Inbox) )
markRead =
    mark "/api/notifications/read"


{-| Takes the notices with these ids out of the inbox, and answers the inbox as it is then. A
notice that is dismissed also counts as read. Every call is a new write, as for `markRead`.
-}
dismiss : List Int -> Keys -> ( Keys, Request (Reply Inbox) )
dismiss =
    mark "/api/notifications/dismiss"


mark : String -> List Int -> Keys -> ( Keys, Request (Reply Inbox) )
mark url ids =
    writeAnew
        { method = "POST"
        , url = url
        , body = Just (Encode.object [ ( "ids", Encode.list Encode.int ids ) ])
        }
        inboxDecoder


inboxDecoder : Decoder Inbox
inboxDecoder =
    Decode.map2 Inbox
        (Decode.field "items" (Decode.list notificationDecoder))
        (Decode.field "unread" Decode.int)


notificationDecoder : Decoder Notification
notificationDecoder =
    Decode.map7 Notification
        (Decode.field "id" Decode.int)
        (Decode.field "at" (Decode.map Time.millisToPosix Decode.int))
        (Decode.field "kind" Decode.string)
        (Decode.field "params" (Decode.map justValues (Decode.dict paramDecoder)))
        (Decode.field "entity" Decode.string)
        (Decode.field "entityId" Decode.int)
        (Decode.field "unread" Decode.bool)


{-| A part of a sentence as text; `Nothing` for a list, an object or `null`.
-}
paramDecoder : Decoder (Maybe String)
paramDecoder =
    Decode.oneOf
        [ Decode.map Just Decode.string
        , Decode.map (String.fromFloat >> Just) Decode.float
        , Decode.map
            (\yes ->
                Just
                    (if yes then
                        "true"

                     else
                        "false"
                    )
            )
            Decode.bool
        , Decode.succeed Nothing
        ]
