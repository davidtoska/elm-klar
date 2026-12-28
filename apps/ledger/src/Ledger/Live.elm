module Ledger.Live exposing (Model, Msg, News, init, isPaused, news, pause, start, subscriptions, update)

{-| Polling for changes made by others (COMMON 1.17, plan S23). While a person is signed in and
the tab is visible, `GET /api/changes?since=<audit id>` is asked every ten seconds. The first
answer only fixes the starting point; each later answer names the entities somebody else wrote,
and `update` hands them to the caller, who refreshes the pages that show them. The Live mark and its pause are drawn by `Frame`.
-}

import Browser.Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Remote as Remote
import Time
import Ui


type alias Model =
    { active : Bool
    , visible : Bool
    , asking : Bool
    , latest : Maybe Int
    , paused : Bool
    , news : News
    }


{-| How many notifications are unread, the id of the newest, and the number of the answer that said so,
which tells two answers with the same numbers apart.
-}
type alias News =
    { unread : Int
    , newest : Int
    , answer : Int
    }


type Msg
    = Tick
    | VisibilityChanged Browser.Events.Visibility
    | Got (Result Remote.Problem Changes)
    | Pause Bool


type alias Changes =
    { latest : Int
    , entities : List String
    , unread : Int
    , newest : Int
    }


init : Model
init =
    { active = False, visible = True, asking = False, latest = Nothing, paused = False, news = { unread = 0, newest = 0, answer = 0 } }


{-| A person is signed in: begin to poll, and fix the starting point at once.
-}
start : Model -> ( Model, Cmd Msg )
start model =
    if model.active then
        ( model, Cmd.none )

    else
        ( { model | active = True, asking = True }, ask Nothing )


subscriptions : Model -> Sub Msg
subscriptions model =
    if model.active then
        Sub.batch
            [ Browser.Events.onVisibilityChange VisibilityChanged
            , if model.visible && not model.paused then
                Time.every 10000 (always Tick)

              else
                Sub.none
            ]

    else
        Sub.none


{-| Stop or resume the polling (the Live mark of the top bar).
-}
pause : Bool -> Msg
pause =
    Pause


isPaused : Model -> Bool
isPaused model =
    model.paused


{-| What the last answer said of the person's notifications.
-}
news : Model -> News
news model =
    model.news


{-| The entities changed by someone else since the last answer come back as the last part.
-}
update : Msg -> Model -> ( Model, Cmd Msg, List String )
update msg model =
    case msg of
        Tick ->
            if model.active && model.visible && not model.paused && not model.asking then
                ( { model | asking = True }, ask model.latest, [] )

            else
                ( model, Cmd.none, [] )

        VisibilityChanged visibility ->
            ( { model | visible = visibility == Browser.Events.Visible }, Cmd.none, [] )

        Got (Ok changes) ->
            ( { model | asking = False, latest = Just changes.latest, news = { unread = changes.unread, newest = changes.newest, answer = model.news.answer + 1 } }
            , Cmd.none
            , if model.latest == Nothing then
                []

              else
                changes.entities
            )

        Pause paused ->
            ( { model | paused = paused }, Cmd.none, [] )

        Got (Err _) ->
            ( { model | asking = False }, Cmd.none, [] )


ask : Maybe Int -> Cmd Msg
ask latest =
    Ui.get ("/api/changes?since=" ++ String.fromInt (Maybe.withDefault 0 latest)) decoder Got


decoder : Decoder Changes
decoder =
    Decode.map4 Changes
        (Decode.field "latest" Decode.int)
        (Decode.field "entities" (Decode.list Decode.string))
        (Decode.field "unread" Decode.int)
        (Decode.field "newestNotification" Decode.int)
