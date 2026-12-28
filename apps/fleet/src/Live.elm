module Live exposing (Model, Msg, News, Out, init, isPaused, mark, staleNotice, subscriptions, toggle, update)

{-| Live updates (COMMON 1.17): every ten seconds, while the tab is visible and the person has
not paused it, ask `GET /api/changes?since=` which kinds of record changed. The first answer
only sets where we are. A page whose record kind is named refreshes (see `LiveRefresh`); three
failures in a row show a stale notice, and the next success removes it.
-}

import Api
import Browser.Events
import Context exposing (Context)
import Copy exposing (pick)
import Html exposing (Html)
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Remote as Remote
import Time


type alias Model =
    { after : Maybe Int
    , paused : Bool
    , visible : Bool
    , busy : Bool
    , failures : Int
    , news : News
    }


{-| How many notifications are unread, the id of the newest, and the number of the answer that said so,
which tells two answers with the same numbers apart.
-}
type alias News =
    { unread : Int, newest : Int, answer : Int }


type Msg
    = Poll
    | Got (Result Remote.Problem Changes)
    | Visibility Browser.Events.Visibility
    | Toggle


type alias Changes =
    { latest : Int, entities : List String, unread : Int, newest : Int }


{-| What a step tells Main: the kinds of record that changed, and a failure that ends the session.
-}
type alias Out =
    { entities : List String, failure : Maybe Remote.Problem }


init : Model
init =
    { after = Nothing, paused = False, visible = True, busy = False, failures = 0, news = { unread = 0, newest = 0, answer = 0 } }


decoder : D.Decoder Changes
decoder =
    D.map4 Changes
        (D.field "latest" D.int)
        (D.field "entities" (D.list D.string))
        (D.field "unread" D.int)
        (D.field "newestNotification" D.int)


ask : Model -> Cmd Msg
ask model =
    Api.get
        ("/api/changes"
            ++ (case model.after of
                    Just id ->
                        "?since=" ++ String.fromInt id

                    Nothing ->
                        ""
               )
        )
        decoder
        Got


update : Msg -> Model -> ( Model, Cmd Msg, Out )
update msg model =
    case msg of
        Poll ->
            if model.busy || model.paused then
                ( model, Cmd.none, nothing )

            else
                ( { model | busy = True }, ask model, nothing )

        Got (Ok changes) ->
            ( { model
                | after = Just changes.latest
                , busy = False
                , failures = 0
                , news = { unread = changes.unread, newest = changes.newest, answer = model.news.answer + 1 }
              }
            , Cmd.none
            , { nothing | entities = changes.entities }
            )

        Got (Err failure) ->
            ( { model | busy = False, failures = model.failures + 1 }
            , Cmd.none
            , { nothing
                | failure =
                    if KlarApi.sessionEnded failure then
                        Just failure

                    else
                        Nothing
              }
            )

        Visibility visibility ->
            let
                visible =
                    visibility == Browser.Events.Visible
            in
            -- coming back to the tab asks at once instead of waiting for the next beat
            if visible && not model.paused && not model.busy then
                ( { model | visible = True, busy = True }, ask model, nothing )

            else
                ( { model | visible = visible }, Cmd.none, nothing )

        Toggle ->
            if model.paused && not model.busy then
                ( { model | paused = False, busy = True }, ask model, nothing )

            else
                ( { model | paused = not model.paused }, Cmd.none, nothing )


nothing : Out
nothing =
    { entities = [], failure = Nothing }


{-| Ticks only while someone is signed in, the tab is visible and the feed is not paused.
-}
subscriptions : Bool -> Model -> Sub Msg
subscriptions signedIn model =
    Sub.batch
        [ Browser.Events.onVisibilityChange Visibility
        , if signedIn && model.visible && not model.paused then
            Time.every 10000 (\_ -> Poll)

          else
            Sub.none
        ]


stale : Model -> Bool
stale model =
    model.failures >= 3


{-| The "Live" mark of the top bar; pressing it pauses and resumes.
-}
mark : Context -> (Msg -> msg) -> Model -> Html msg
mark ctx toMsg model =
    Button.view
        [ Button.ghost
        , Button.small
        , Button.id "live-toggle"
        , Button.icon
            (if model.paused then
                Icon.play

             else
                Icon.refresh
            )
        , Button.onClick (toMsg Toggle)
        , Button.settings ctx.settings
        ]
        (if model.paused then
            pick ctx.locale "Pauset" "Paused"

         else
            "Live"
        )


toggle : Msg
toggle =
    Toggle


{-| Whether the person paused the feed.
-}
isPaused : Model -> Bool
isPaused model =
    model.paused


{-| The text of the stale notice, when there is one.
-}
staleNotice : Context -> Model -> Maybe String
staleNotice ctx model =
    if stale model then
        Just (pick ctx.locale "Får ikke oppdateringer fra tjeneren. Det som vises kan være utdatert." "Cannot reach the server for updates. What you see may be out of date.")

    else
        Nothing
