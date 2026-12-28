# Klar.Live

A pure-Elm polling and page-visibility state machine for live feeds and views, together with a localized Live / Paused toggle button.

Import: `import Klar.Live as Live` | Group: Data and utilities

Types: `Msg`, `Event`, `State`, `Attribute`

## Signatures

```elm
-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
type Event = NoEvent | Poll Int
init : Float -> State
isRunning : State -> Bool
isPaused : State -> Bool
isVisible : State -> Bool
cursor : State -> Int
setCursor : Int -> State -> State

-- Controlling updates
pause : State -> State
resume : State -> State
toggle : State -> State
update : Msg -> State -> ( State, Event )
subscriptions : State -> Sub Msg

-- Toggle button
type Attribute  -- opaque: no constructors are exposed
button : (Msg -> msg) -> List Attribute -> State -> Html msg
id : String -> Attribute
settings : Settings.Settings -> Attribute
```

## Documentation

A pure-Elm polling and page-visibility state machine for live feeds and views,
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

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The current live-polling state: paused flag, tab visibility, cursor, and interval.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal messages driven by `subscriptions` and `button`.

### `Event`

```elm
type Event = NoEvent | Poll Int
```

What the application should do after an `update`: poll from the given cursor, or
nothing.

### `init`

```elm
init : Float -> State
```

Creates a running, visible live-polling state with the given interval in
milliseconds (clamped to at least 1000 ms).

### `isRunning`

```elm
isRunning : State -> Bool
```

Reports whether polling is active (not paused and tab is visible).

### `isPaused`

```elm
isPaused : State -> Bool
```

Reports whether the user has paused live updates.

### `isVisible`

```elm
isVisible : State -> Bool
```

Reports whether the browser tab is currently visible.

### `cursor`

```elm
cursor : State -> Int
```

The latest sequence cursor seen from the server.

### `setCursor`

```elm
setCursor : Int -> State -> State
```

Advances the stored cursor.

## Controlling updates

### `pause`

```elm
pause : State -> State
```

Pauses live polling.

### `resume`

```elm
resume : State -> State
```

Resumes live polling.

### `toggle`

```elm
toggle : State -> State
```

Toggles between paused and running.

### `update`

```elm
update : Msg -> State -> ( State, Event )
```

Processes a tick, tab visibility change, or toggle click. When resuming into a
visible tab, emits `Poll cursor` so stale screens refresh right away.

### `subscriptions`

```elm
subscriptions : State -> Sub Msg
```

Subscribes to tab visibility changes and, while running, periodic ticks.

## Toggle button

### `Attribute`

```elm
type Attribute  -- opaque: no constructors are exposed
```

Configuration for `button`.

### `button`

```elm
button : (Msg -> msg) -> List Attribute -> State -> Html msg
```

Renders a compact Live / Paused toggle button for a toolbar or app bar.

### `id`

```elm
id : String -> Attribute
```

Sets the DOM id of the toggle button. Defaults to `"live-toggle"`.

### `settings`

```elm
settings : Settings.Settings -> Attribute
```

Supplies the application `Settings` for localized labels.
