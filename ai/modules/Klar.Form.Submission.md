# Klar.Form.Submission

A transport-neutral save lifecycle, shared by declared and hand-wired forms.

Import: `import Klar.Form.Submission as Submission` | Group: Forms

Types: `Msg`, `Error`, `State`, `Ticket`, `Problem`

## Signatures

```elm
-- Display
view : List (Form.Layout.Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
type Ticket  -- opaque: no constructors are exposed
type Error = Rejected (List Problem) | Failed Remote.Problem
type alias Problem = { field : String, message : String }
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )

-- Requests
begin :
    Result (List Problem) values
    -> State
    -> { state : State, cmd : Cmd Msg, request : Maybe { ticket : Ticket, values : values } }
finish : Ticket -> Result Error String -> State -> ( State, Cmd Msg )
edited : String -> State -> State
reset : State -> State
status : State -> Form.Layout.Status
problems : State -> List Problem
```

## Documentation

A transport-neutral save lifecycle, shared by declared and hand-wired forms.

Use when: a hand-wired form needs a save lifecycle, or you draw the submission status kept inside a declared form.
Do not use when: you are loading records (use `Klar.Remote`), or adding a second state to a declared form (use `Klar.Form.submit`, `finish` and `submission`).
Quick path: `init`, `begin`, send the returned request, `finish`, `view`.

    import Klar.Form.Layout as FormLayout
    import Klar.Settings as Settings

    type alias Model =
        { draft : String, submission : Submission.State, settings : Settings.Settings }

    type Msg
        = Save
        | SubmissionMsg Submission.Msg
        | Replied Submission.Ticket (Result Submission.Error String)

    initial : Model
    initial =
        { draft = "", submission = Submission.init "order-form", settings = Settings.default }

    -- In your Save branch:
    save : Model -> ( Model, Cmd Msg )
    save model =
        let
            attempt =
                Submission.begin (Ok model.draft) model.submission
        in
        ( { model | submission = attempt.state }
        , Cmd.batch
            [ Cmd.map SubmissionMsg attempt.cmd
            , attempt.request |> Maybe.map (\request -> send request.ticket request.values) |> Maybe.withDefault Cmd.none
            ]
        )

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            Save ->
                save model

            SubmissionMsg inner ->
                Submission.update inner model.submission
                    |> Tuple.mapBoth (\state -> { model | submission = state }) (Cmd.map SubmissionMsg)

            Replied ticket result ->
                Submission.finish ticket result model.submission
                    |> Tuple.mapBoth (\state -> { model | submission = state }) (Cmd.map SubmissionMsg)

    -- The application supplies its transport here:
    send : Submission.Ticket -> String -> Cmd Msg
    send _ _ =
        Cmd.none

    -- In the view, keep this region even when idle:
    viewStatus : Model -> Html.Html Msg
    viewStatus model =
        Submission.view [ FormLayout.onRetry Save, FormLayout.settings model.settings ] model.submission

`SubmissionMsg` wraps `Msg`, and `send` is the application's request function.
`Error` is a closed distinction between field rejection and request failure;
additional server error kinds belong in `Remote.Problem`, not more constructors.

Which server outcome goes where, when you build the `Result Error String`:

| Server outcome | Give `finish` | What the user sees |
|---|---|---|
| 200/201 saved | `Ok "Saved"` | the success text; the form is marked clean |
| 400/422 with field messages | `Err (Rejected [ { field = "email", message = "..." } ])` | each message on its field and in the summary (the field key is `Spec.serverKey`); focus moves to the summary |
| 400/422 without field keys | `Err (Rejected [ { field = "", message = "..." } ])` | a form-wide problem in the summary |
| 409 conflict | `Err (Failed (Remote.problem Remote.conflict))` | the failure status without "Try again" (a conflict does not go away by retrying) |
| network, timeout, 5xx, 429 | `Err (Failed (Remote.problem Remote.network))`, or `Remote.timeout`, `Remote.server`, `Remote.tooManyRequests` | the failure status with "Try again" when `onRetry` is given; the draft is kept |
| 401, 403 | `Err (Failed (Remote.problem Remote.unauthorized))` or `Remote.forbidden` | the failure status without "Try again" |
| 401 to the sign-in form itself (wrong password) | `Err (Rejected [ { field = "", message = "..." } ])`, the message the server's text | that message in the summary. No session has ended, so `Remote.unauthorized`, which says that it has, is wrong here |

Add `Remote.withTitle` or `Remote.withDetail` to the problem for a text of your
own: `withTitle` alone leaves the ready-made explanation of the kind under your
title, so set both. `Failed` is not field-keyed: only `Rejected` marks fields. For a 409 where the
user must merge their edit with the other person's, load the latest record and draw
a [`Klar.ConflictResolver`](Klar.ConflictResolver.md) beside the form; the form itself
only reports the failure.

Tickets reject duplicate and older replies within a state. Keep the state when
starting another attempt. The application must also correlate replies with the
record or editor session when it replaces that state with a new `init`.

## Display

### `view`

```elm
view : List (Form.Layout.Attribute msg) -> State -> Html msg
```

A stable status region using `Form.Layout`'s settings and retry attributes.
Its id comes from `init`; the caller supplies `Form.Layout.onRetry` to request
another attempt. Keep this region in the view even while idle.

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

Save state. It holds no field values or functions. Initially idle.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal focus acknowledgement. Wrap it in your application's message type.

### `Ticket`

```elm
type Ticket  -- opaque: no constructors are exposed
```

An attempt's identity. Return it unchanged with the server response.

### `Error`

```elm
type Error = Rejected (List Problem) | Failed Remote.Problem
```

A server rejection with field problems, or a request failure such as a timeout.
An unrecognized field must remain visible in the form's error summary.

### `Problem`

```elm
type alias Problem = { field : String, message : String }
```

A server field key and its message. An empty field identifies a form-wide problem.

### `init`

```elm
init : String -> State
```

Starts idle. The string is the form's DOM id, also used by its summary and status region.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Handles focus acknowledgements; does not change values or issue requests.

## Requests

### `begin`

```elm
begin :
    Result (List Problem) values
    -> State
    -> { state : State, cmd : Cmd Msg, request : Maybe { ticket : Ticket, values : values } }
```

Validates an attempt and returns at most one request with its ticket and values.
While submitting, returns no request. Invalid input focuses the summary; retrying
a failed request focuses the stable status region before its button disappears.
The caller sends the request and maps `cmd` through its message constructor.

### `finish`

```elm
finish : Ticket -> Result Error String -> State -> ( State, Cmd Msg )
```

Settles the matching pending request. `Ok` carries the success text to show.
Field rejections focus the summary (`Rejected []` has nothing to show there, so it moves no
focus); request failures keep the draft available for retry. Duplicate, older and non-pending replies leave the state untouched.

### `edited`

```elm
edited : String -> State -> State
```

Clears only this field's problems after its value changes, preserving all others.
Does nothing while a request is pending. Opening a picker is not a value change.

### `reset`

```elm
reset : State -> State
```

Clears status and problems and invalidates any outstanding reply without
reusing tickets. Use for an explicit discard or when loading another record.

### `status`

```elm
status : State -> Form.Layout.Status
```

Current presentation status, initially `Form.Layout.Idle`.
Compare with `Form.Layout.Submitting` for read-only controls and `aria-busy`.

### `problems`

```elm
problems : State -> List Problem
```

Validation or server field problems, initially empty. Unknown keys are retained.
