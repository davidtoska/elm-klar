module Klar.CopyField exposing
    ( view
    , State, Msg, init, update
    , Attribute, label, labelHidden, hint, settings
    )

{-| A read-only text with a Copy button: an invitation link, an API key's id, an order
reference that a person pastes somewhere else.

Use when: the person needs an exact text from the application in their clipboard.
Do not use when: the text is long source or a payload to read (use `Klar.CodeBlock`), or
the person edits it (use `Klar.TextInput`).
Quick path: a port, `init`, `update` with the port, `view` with the text

A browser only lets JavaScript write to the clipboard, and a package has no JavaScript,
so the button copies through a port of the application: declare
`port copyToClipboard : String -> Cmd msg` in a `port module`, give it to `update`, and
subscribe to it with one line of JavaScript:

    import Klar.CopyField as CopyField

    type alias Model =
        { acceptLink : CopyField.State }

    init : Model
    init =
        { acceptLink = CopyField.init "invite-accept-link" }

    -- update
    AcceptLinkMsg inner ->
        let
            ( acceptLink, cmd ) =
                CopyField.update copyToClipboard inner model.acceptLink
        in
        ( { model | acceptLink = acceptLink }, Cmd.map AcceptLinkMsg cmd )

    -- view
    CopyField.view AcceptLinkMsg
        [ CopyField.label "Accept link"
        , CopyField.hint "Send it to the person you invited. It works once."
        , CopyField.settings model.settings
        ]
        invitation.acceptUrl
        model.acceptLink

```js
const app = Elm.Main.init({ node: document.getElementById("app") });
app.ports.copyToClipboard?.subscribe(text => navigator.clipboard?.writeText(text));
```

`navigator.clipboard` exists only on `https://` pages and on `localhost`. The port is
called during the click, so the browser counts it as the person's own action (Elm calls
it in the click handler; if another message of the application was handled in the same
event, a tick later, still within the browser's few seconds of user activation). The
field cannot know whether the browser then wrote the text ("Copied" means the text went
to the port); where it refuses, selecting the text and the browser's own copy still work.

**What the person sees and hears.** The button says "Copy"; after a press it says
"Copied" with a check mark for two seconds, and a live region says "Copied" for screen
readers (on a second press within the two seconds its text changes, so that it can be
read again). The button is described by the field's label ("Copy, Accept link"), so
several copy fields on a page can be told apart. The text itself is in a read-only
input: a mouse press in it while it does not have the focus selects all of it and
focuses it; once it has the focus, the mouse selects as usual (a part, a word). The
browser's own copy (Ctrl+C, Cmd+C, the context menu) works on it with or without the
port, and that copy is announced as "Copied" too. Keyboard: Tab reaches the input (the
browser selects all of it) and then the button; Enter or Space presses it.

The state holds only the feedback (whether "Copied" is showing); the text comes from
your model at every `view`, so a new link needs no setter. The built-in texts ("Copy",
"Copied") follow `settings`.

@docs view


# State

@docs State, Msg, init, update


# Attributes

@docs Attribute, label, labelHidden, hint, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.TextField as TextField
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Process
import Task



-- STATE


{-| The state of a copy field: whether "Copied" is showing. Make one with `init`, keep
it in your model and give it to `view` and `update`.
-}
type State
    = State Fields


type alias Fields =
    { id : String
    , copied : Bool
    , round : Int
    , selects : Int
    , focused : Bool
    }


{-| A copy field that shows "Copy". The `String` is the DOM id of the input; it must be
unique on the page, because the label and hint point at it.
-}
init : String -> State
init id =
    State { id = id, copied = False, round = 0, selects = 0, focused = False }


{-| The messages of a copy field: the Copy button (with the text to copy), a copy by
the browser's own command, a mouse press in the text, its focus and the end of the
"Copied" feedback. `view` wraps them with the function you give it; hand them to
`update`.
-}
type Msg
    = Copy String
    | CopiedByBrowser
    | Pressed
    | Focused Bool
    | Settle Int
    | NoOp


{-| Moves the field on after one of its messages. The first argument is the
application's port (`port copyToClipboard : String -> Cmd msg`): a press of the button
sends the text through it. Pass the `Cmd` on with `Cmd.map`.
-}
update : (String -> Cmd Msg) -> Msg -> State -> ( State, Cmd Msg )
update copyToClipboard msg (State state) =
    case msg of
        Copy text ->
            let
                ( next, settle ) =
                    copied state
            in
            ( next, Cmd.batch [ copyToClipboard text, settle ] )

        CopiedByBrowser ->
            copied state

        Pressed ->
            -- The press was kept from placing a caret (and from focusing); the next view
            -- selects all of the text, and the input gets the focus a frame later, which
            -- keeps the selection.
            ( State { state | selects = state.selects + 1 }, Internal.focus state.id NoOp )

        Focused on ->
            ( State { state | focused = on }, Cmd.none )

        NoOp ->
            ( State state, Cmd.none )

        Settle round ->
            if round == state.round then
                ( State { state | copied = False }, Cmd.none )

            else
                ( State state, Cmd.none )


{-| Show "Copied" and start the timer that takes it away; a newer copy makes an older
timer do nothing.
-}
copied : Fields -> ( State, Cmd Msg )
copied state =
    let
        round =
            state.round + 1
    in
    ( State { state | copied = True, round = round }
    , Process.sleep 2000 |> Task.perform (\_ -> Settle round)
    )



-- ATTRIBUTES


{-| A setting of a copy field. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


type alias Config =
    { field : Field.Config
    , locale : Locale
    }


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { field = Field.empty, locale = Locale.default }
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| The label shown above the field, and the name screen readers read for the input.
Give every copy field a label, or hide it with `labelHidden`.
-}
label : String -> Attribute msg
label text =
    updateField (Field.setLabel text)


{-| Hides the label from the eye but keeps it for screen readers, for a field whose
purpose is clear from what is around it.
-}
labelHidden : Attribute msg
labelHidden =
    updateField Field.setLabelHidden


{-| A short help text under the field, read by screen readers with the input: where
the text goes, how long it is valid.
-}
hint : String -> Attribute msg
hint text =
    updateField (Field.setHint text)


{-| The shared settings of the application; the field reads its language from them
("Copy" and "Copied"). The default is English.
-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\config -> { config | locale = Settings.locale value })



-- VIEW


{-| Draws the field: the label, the text in a read-only input with the Copy button at
its end, the hint and a live region. The `String` is the text to show and copy, from
your model.

    CopyField.view AcceptLinkMsg
        [ CopyField.label "Accept link", CopyField.settings model.settings ]
        "https://example.com/invitations/7f3a/accept"
        model.acceptLink

-}
view : (Msg -> msg) -> List (Attribute msg) -> String -> State -> Html msg
view toMsg attributes text (State state) =
    let
        config =
            configure attributes

        field =
            Field.setId state.id config.field

        buttonText =
            if state.copied then
                Locale.pick config.locale { en = "Copied", nb = "Kopiert" }

            else
                Locale.pick config.locale { en = "Copy", nb = "Kopier" }

        notice =
            if state.copied then
                -- a no-break space on every other copy, so that a second copy changes the
                -- text and can be read again
                Locale.pick config.locale { en = "Copied", nb = "Kopiert" }
                    ++ (if modBy 2 state.round == 0 then
                            "\u{00A0}"

                        else
                            ""
                       )

            else
                ""
    in
    Field.view field
        (Html.div [ Internal.cls [ "klar-copy-field" ] ]
            [ Html.div [ Internal.cls [ "klar-input", "klar-input--md", "klar-input--readonly" ] ]
                [ Html.input
                    (TextField.controlAttributes field { describedBy = [], invalid = False }
                        ++ [ Internal.cls [ "klar-input__control", "klar-copy-field__text" ]
                           , Attr.type_ "text"
                           , Attr.readonly True
                           , Attr.value text
                           , Attr.attribute "autocomplete" "off"
                           , Attr.attribute "spellcheck" "false"

                           -- Select all after a press in the text while it has no focus:
                           -- both properties change with `selects`, so Elm sets them again
                           -- (a text that is not a number is read as 0, "12.0" as 12).
                           , Attr.property "selectionStart" (Encode.string ("start " ++ String.fromInt state.selects))
                           , Attr.property "selectionEnd"
                                (Encode.string
                                    (String.fromInt (String.length text)
                                        ++ (if modBy 2 state.selects == 0 then
                                                ""

                                            else
                                                ".0"
                                           )
                                    )
                                )
                           , Event.preventDefaultOn "mousedown" (pressWithoutFocus state.focused (toMsg Pressed))
                           , Event.on "focus" (Decode.succeed (toMsg (Focused True)))
                           , Event.onBlur (Decode.succeed (toMsg (Focused False)))
                           , Event.on "copy" (Decode.succeed (toMsg CopiedByBrowser))
                           ]
                    )
                    []
                , Html.button
                    [ Internal.cls
                        [ "klar-copy-field__button"
                        , if state.copied then
                            "klar-copy-field__button--copied"

                          else
                            ""
                        ]
                    , Attr.type_ "button"
                    , Internal.attrMaybe (\_ -> Attr.attribute "aria-describedby" (Field.labelId field)) (FieldConfig.label field)
                    , Events.onClick (toMsg (Copy text))
                    ]
                    [ Icon.sized Icon.Small
                        (if state.copied then
                            Icon.check

                         else
                            Icon.copy
                        )
                    , Html.span [] [ Html.text buttonText ]
                    ]
                , Internal.viewIf state.focused (Focus.watch ((==) state.id) (toMsg (Focused False)))
                ]

            -- always there, so that its first text is read out too
            , Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                [ Html.text notice ]
            ]
        )


{-| A primary-button press in the text while it does not have the focus: the browser
is kept from placing a caret, and the field selects all of the text and focuses it
(`Pressed`). With the focus the mouse is left alone, to select a part or a word.
-}
pressWithoutFocus : Bool -> msg -> Decode.Decoder ( msg, Bool )
pressWithoutFocus focused msg =
    Decode.field "button" Decode.int
        |> Decode.andThen
            (\button ->
                if button == 0 && not focused then
                    Decode.succeed ( msg, True )

                else
                    Decode.fail "the mouse selects as usual"
            )
