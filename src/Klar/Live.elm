module Klar.Live exposing
    ( State, Msg, Event(..), init, isRunning, isPaused, isVisible, cursor, setCursor
    , pause, resume, toggle, update, subscriptions
    , button, Attribute, id, settings
    )

{-| A pure-Elm polling and page-visibility state machine for live feeds and views,
together with a localized Live / Paused toggle button.

Use when: a page polls an endpoint periodically while the tab is visible and lets the
user pause or resume live updates.
Do not use when: fetching a one-shot resource (use `Klar.Remote`).
Quick path: `init`, `subscriptions`, `update`, `button`

    -- model: live : Live.State  (Live.init 5000)
    -- subscriptions: Sub.map LiveMsg (Live.subscriptions model.live)
    -- update:
    LiveMsg inner ->
        let
            ( live, event ) =
                Live.update inner model.live
        in
        case event of
            Live.Poll since ->
                ( { model | live = live }, fetchChanges since )

            Live.NoEvent ->
                ( { model | live = live }, Cmd.none )


# State

@docs State, Msg, Event, init, isRunning, isPaused, isVisible, cursor, setCursor


# Controlling updates

@docs pause, resume, toggle, update, subscriptions


# Toggle button

@docs button, Attribute, id, settings

-}

import Browser.Events
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Time


{-| The current live-polling state: paused flag, tab visibility, cursor, and interval.
-}
type State
    = State
        { paused : Bool
        , visible : Bool
        , cursor : Int
        , intervalMs : Float
        }


{-| Internal messages driven by `subscriptions` and `button`.
-}
type Msg
    = Tick
    | VisibilityChanged Browser.Events.Visibility
    | Toggled


{-| What the application should do after an `update`: poll from the given cursor, or
nothing.
-}
type Event
    = NoEvent
    | Poll Int


{-| Creates a running, visible live-polling state with the given interval in
milliseconds (clamped to at least 1000 ms).
-}
init : Float -> State
init intervalMs =
    State
        { paused = False
        , visible = True
        , cursor = 0
        , intervalMs = max 1000 intervalMs
        }


{-| Reports whether polling is active (not paused and tab is visible).
-}
isRunning : State -> Bool
isRunning (State s) =
    not s.paused && s.visible


{-| Reports whether the user has paused live updates.
-}
isPaused : State -> Bool
isPaused (State s) =
    s.paused


{-| Reports whether the browser tab is currently visible.
-}
isVisible : State -> Bool
isVisible (State s) =
    s.visible


{-| The latest sequence cursor seen from the server.
-}
cursor : State -> Int
cursor (State s) =
    s.cursor


{-| Advances the stored cursor.
-}
setCursor : Int -> State -> State
setCursor value (State s) =
    State { s | cursor = value }


{-| Pauses live polling.
-}
pause : State -> State
pause (State s) =
    State { s | paused = True }


{-| Resumes live polling.
-}
resume : State -> State
resume (State s) =
    State { s | paused = False }


{-| Toggles between paused and running.
-}
toggle : State -> State
toggle (State s) =
    State { s | paused = not s.paused }


{-| Processes a tick, tab visibility change, or toggle click. When resuming into a
visible tab, emits `Poll cursor` so stale screens refresh right away.
-}
update : Msg -> State -> ( State, Event )
update msg (State s) =
    case msg of
        Tick ->
            if not s.paused && s.visible then
                ( State s, Poll s.cursor )

            else
                ( State s, NoEvent )

        VisibilityChanged Browser.Events.Visible ->
            if not s.visible && not s.paused then
                ( State { s | visible = True }, Poll s.cursor )

            else
                ( State { s | visible = True }, NoEvent )

        VisibilityChanged Browser.Events.Hidden ->
            ( State { s | visible = False }, NoEvent )

        Toggled ->
            let
                nextPaused =
                    not s.paused
            in
            ( State { s | paused = nextPaused }
            , if not nextPaused && s.visible then
                Poll s.cursor

              else
                NoEvent
            )


{-| Subscribes to tab visibility changes and, while running, periodic ticks.
-}
subscriptions : State -> Sub Msg
subscriptions ((State s) as state) =
    Sub.batch
        [ Browser.Events.onVisibilityChange VisibilityChanged
        , if isRunning state then
            Time.every s.intervalMs (\_ -> Tick)

          else
            Sub.none
        ]


{-| Configuration for `button`.
-}
type Attribute
    = Attribute (Config -> Config)


type alias Config =
    { id : String
    , settings : Settings
    }


configure : List Attribute -> Config
configure attributes =
    List.foldl (\(Attribute fn) cfg -> fn cfg)
        { id = "live-toggle"
        , settings = Settings.default
        }
        attributes


{-| Sets the DOM id of the toggle button. Defaults to `"live-toggle"`.
-}
id : String -> Attribute
id value =
    Attribute (\cfg -> { cfg | id = value })


{-| Supplies the application `Settings` for localized labels.
-}
settings : Settings -> Attribute
settings value =
    Attribute (\cfg -> { cfg | settings = value })


{-| Renders a compact Live / Paused toggle button for a toolbar or app bar.
-}
button : (Msg -> msg) -> List Attribute -> State -> Html msg
button toMsg attributes (State s) =
    let
        cfg =
            configure attributes

        lang =
            Settings.locale cfg.settings

        label =
            if s.paused then
                Locale.pick lang { nb = "Satt på pause", en = "Paused" }

            else
                Locale.pick lang { nb = "Live", en = "Live" }

        hint =
            if s.paused then
                Locale.pick lang { nb = "Sett oppdateringene i gang igjen", en = "Resume live updates" }

            else
                Locale.pick lang { nb = "Sett oppdateringene på pause", en = "Pause live updates" }
    in
    Button.view
        [ Button.ghost
        , Button.small
        , Button.id cfg.id
        , Button.icon
            (if s.paused then
                Icon.pause

             else
                Icon.activity
            )
        , Button.pressed (not s.paused)
        , Button.ariaLabel hint
        , Button.onClick (toMsg Toggled)
        , Button.settings cfg.settings
        ]
        label
