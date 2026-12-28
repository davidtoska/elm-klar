module Klar.ShowMore exposing
    ( view
    , Attribute, lines, maxHeight, moreLabel, lessLabel, settings
    , State, init, Msg, update, measure
    , isExpanded, setExpanded
    )

{-| Long content cut to a few lines, with a "Show more" button that shows the rest in
place: a long product description, the body of a comment, the notes on an order.

Use when: one block of long text or content should take little room until the user asks for the rest.
Do not use when: the content is several sections with headings of their own (use `Klar.Accordion`), or a single line that may be cut with an ellipsis (use `Klar.Text.truncated`).
Quick path: `init`, `update`, `view`, `measure`

    import Browser.Events
    import Klar.ShowMore as ShowMore
    import Klar.Text as Text

    -- model: notes : ShowMore.State
    -- init:  notes = ShowMore.init "order-notes"
    -- update
    NotesMsg m ->
        let
            ( notes, cmd ) =
                ShowMore.update m model.notes
        in
        ( { model | notes = notes }, Cmd.map NotesMsg cmd )

    -- the window changed size: the text may wrap to more or fewer lines
    Resized ->
        ( model, Cmd.map NotesMsg (ShowMore.measure model.notes) )

    -- subscriptions
    Browser.Events.onResize (\_ _ -> Resized)

    -- view
    ShowMore.view NotesMsg
        [ ShowMore.lines 3, ShowMore.settings model.settings ]
        model.notes
        [ Text.paragraph order.notes ]

The content is cut to `lines` lines (4 by default) or to a `maxHeight` in pixels, and
fades out at the cut edge. The button under it, "Show more" and "Show less" (in the
language of `settings`, or your own `moreLabel` and `lessLabel`), only appears when the
content is taller than that.

**Measuring.** Whether the content is taller is read from the page. The block measures
itself when it is put in the page (also when it was in a hidden tab and becomes
visible), so a block that is drawn needs nothing more. Run `measure` yourself when the
content of a block that stays in the page changes (a text that was loaded or edited)
and when the width it has may change (a window resize, as above, or a side panel that
opens). Until a measurement comes back the button is shown, and content that was
measured to fit is not cut at all, so a missed measurement never hides content without
a button. A click on the button measures again by itself. When the block shows another
record (another order), give it a new `init`, so the new content starts closed instead
of inheriting the open state of the last one.

**Accessibility.** The whole content is always in the page; it is only cut from view. So
screen readers read all of it, and the find-in-page of the browser finds text in the cut
part. When find-in-page or the Tab key reaches something in the cut part, the content
opens by itself, so what is found or focused is never hidden. The button has
`aria-expanded` and `aria-controls` (the content, whose id is the id of the state), and
keeps the focus when it is pressed. After "Show less" the button is scrolled back into
view, also inside a scrolling panel, a drawer or a dialog. If a measurement shows that
the content fits after all while the button has the focus, the button goes away and the
focus moves to the content. Nothing moves or animates.


# View

@docs view


# Attributes

@docs Attribute, lines, maxHeight, moreLabel, lessLabel, settings


# State

@docs State, init, Msg, update, measure


# Reading and setting

@docs isExpanded, setExpanded

-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Klar.ShowMore.Measure as Measure exposing (Fit(..))
import Task



-- STATE


{-| The state of one cut block: its DOM id, whether it is open, whether the content was
measured to be taller than the cut, and whether its button has the focus. Keep one in
your model for each block.
-}
type State
    = State
        { id : String
        , expanded : Bool
        , fit : Fit
        , buttonFocused : Bool
        }


{-| A closed block, not measured yet; it measures itself when it is drawn. The `String`
is the DOM id of the content, unique on the page; the button is `id ++ "-toggle"`.
-}
init : String -> State
init id =
    State { id = id, expanded = False, fit = Unknown, buttonFocused = False }


{-| The messages of the block: the button was pressed or focused, the block was put in
the page, the content was measured, or something in the cut part was found or focused.
Wrap it in a constructor of your own (`NotesMsg ShowMore.Msg`), pass that to `view`, and
hand the messages to `update`.
-}
type Msg
    = Toggle
    | Revealed
    | Open
    | Inserted
    | Measured Bool
    | ButtonFocus Bool
    | NoOp


{-| Opens and closes the block and keeps what a measurement found. The `Cmd` measures
the block when it is put in the page and again after a toggle, scrolls the button back
into view after "Show less", moves the focus to the content when the focused button goes
away, and opens the block (one frame later) when find-in-page or the focus reached its
cut part; map it with your message constructor.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Toggle ->
            let
                next =
                    State { state | expanded = not state.expanded }
            in
            ( next
            , if state.expanded then
                Cmd.batch [ measure next, keepInView (toggleId state.id) ]

              else
                measure next
            )

        Revealed ->
            -- Something in the cut part was found or focused and the browser scrolled
            -- the content to it. Scroll it back first, while it is still cut (an open
            -- block is no scroll container and would keep the offset for the next time
            -- it is cut), then open it. Setting 0 sends a scroll event the view ignores.
            if state.expanded || state.fit == Fits then
                ( State state, Cmd.none )

            else
                ( State state, Dom.setViewportOf state.id 0 0 |> Task.attempt (\_ -> Open) )

        Open ->
            ( State { state | expanded = True }, Cmd.none )

        Inserted ->
            ( State state, measure (State state) )

        Measured overflowing ->
            let
                outcome =
                    Measure.measured { fit = state.fit, buttonFocused = state.buttonFocused } overflowing
            in
            ( State { state | fit = outcome.fit, buttonFocused = state.buttonFocused && outcome.fit /= Fits }
            , if outcome.focusContent then
                Dom.focus state.id |> Task.attempt (\_ -> NoOp)

              else
                Cmd.none
            )

        ButtonFocus focused ->
            ( State { state | buttonFocused = focused }, Cmd.none )

        NoOp ->
            ( State state, Cmd.none )


{-| Reads from the page whether the content is taller than the cut, which decides
whether the button is shown. It waits one frame, so it works in the same `update` that
changes the content. The block measures itself when it is put in the page; run this when
the content of a block that stays in the page changes and when its width may change
(see the module documentation). A block that is not in the page is left as it is.
-}
measure : State -> Cmd Msg
measure (State state) =
    Task.map2
        (\content probe ->
            Measure.overflows { scrollHeight = content.scene.height, probeHeight = probe.element.height }
        )
        (Dom.getViewportOf state.id)
        (Dom.getElement (probeId state.id))
        |> Task.attempt
            (\result ->
                case result of
                    Ok overflowing ->
                        Measured overflowing

                    Err _ ->
                        NoOp
            )


{-| After "Show less" the content above the button shrinks and the button may end up
out of view, in the window or in any scrolling panel around it. Focusing it again
(after a blur, as focusing the element that has the focus does nothing) makes the
browser scroll every scrolling ancestor to it, only as far as needed.
-}
keepInView : String -> Cmd Msg
keepInView id =
    Dom.blur id
        |> Task.andThen (\_ -> Dom.focus id)
        |> Task.attempt (\_ -> NoOp)


{-| Whether the block is open.
-}
isExpanded : State -> Bool
isExpanded (State state) =
    state.expanded


{-| Opens (`True`) or closes (`False`) the block from the application, for instance to
open it when a search matched a word in it.
-}
setExpanded : Bool -> State -> State
setExpanded value (State state) =
    State { state | expanded = value }



-- ATTRIBUTES


{-| A setting of the block. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute
    = Attribute (Config -> Config)


type alias Config =
    { limit : Limit
    , more : Maybe String
    , less : Maybe String
    , locale : Locale
    }


type Limit
    = Lines Int
    | Pixels Int


defaults : Config
defaults =
    { limit = Lines 4, more = Nothing, less = Nothing, locale = Locale.default }


{-| Cut the content after this many lines. The default is 4, the smallest value 1. A
line is the line height of the block itself (the text style around it), not of the
text inside: a heading, a larger font or a picture in the content takes more room than
one line, so use `maxHeight` for such content.
-}
lines : Int -> Attribute
lines value =
    Attribute (\config -> { config | limit = Lines (Basics.max 1 value) })


{-| Cut the content at this height in pixels instead of after a number of lines, for
content that is not plain text (a list, pictures, a table). The smallest value is 1.
-}
maxHeight : Int -> Attribute
maxHeight value =
    Attribute (\config -> { config | limit = Pixels (Basics.max 1 value) })


{-| The text of the button while the block is closed, instead of "Show more". Say what
opens when it helps: "Show all notes".
-}
moreLabel : String -> Attribute
moreLabel value =
    Attribute (\config -> { config | more = Just value })


{-| The text of the button while the block is open, instead of "Show less".
-}
lessLabel : String -> Attribute
lessLabel value =
    Attribute (\config -> { config | less = Just value })


{-| The settings of the application (`Klar.Settings`): the language of the button,
"Show more" and "Show less" ("Vis mer", "Vis mindre"). English by default, see
[Klar.Locale](Klar-Locale).
-}
settings : Settings -> Attribute
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


{-| The block: the content, cut while the block is closed, and the button under it
when the content is taller than the cut. The first argument wraps the block's `Msg` in
your own message type.

    ShowMore.view NotesMsg [ ShowMore.settings model.settings ] model.notes [ Text.paragraph notes ]

-}
view : (Msg -> msg) -> List Attribute -> State -> List (Html msg) -> Html msg
view toMsg attributes (State state) content =
    let
        config =
            List.foldl (\(Attribute change) acc -> change acc) defaults attributes

        clipped =
            not state.expanded && state.fit /= Fits

        -- The stylesheet turns a number of lines into a height (1lh, or the line height
        -- token in a browser without lh); a pixel height is the cut itself.
        limit =
            case config.limit of
                Lines n ->
                    ( "--klar-show-more-lines", String.fromInt n )

                Pixels n ->
                    ( "--klar-show-more-max", Internal.px n )

        text =
            if state.expanded then
                Maybe.withDefault (Locale.pick config.locale { en = "Show less", nb = "Vis mindre" }) config.less

            else
                Maybe.withDefault (Locale.pick config.locale { en = "Show more", nb = "Vis mer" }) config.more
    in
    Html.div
        [ Internal.cls [ "klar-show-more" ]
        , Internal.attrIf clipped (Internal.cls [ "klar-show-more--clipped" ])
        ]
        [ Html.div
            [ Attr.id state.id
            , Internal.cls [ "klar-show-more__content" ]
            , Internal.styleVars [ limit ]

            -- Takes the focus when the focused button goes away (the content fits).
            , Attr.tabindex -1

            -- Only find-in-page and the focus scroll a cut block (it has no scroll bar):
            -- either means something in the cut part must be seen, so the block opens.
            , Event.on "scroll" (revealed (toMsg Revealed))
            ]
            (Html.div
                [ Attr.id (probeId state.id)
                , Internal.cls [ "klar-show-more__probe" ]
                , Attr.attribute "aria-hidden" "true"

                -- The probe runs a one-shot animation that does nothing visible each time
                -- it is put in the page (or a hidden ancestor is shown): its start is the
                -- sign to measure.
                , Event.on "animationstart" (inserted (toMsg Inserted))
                ]
                []
                :: content
            )
        , if state.fit == Fits then
            Html.text ""

          else
            Html.div [ Internal.cls [ "klar-show-more__footer" ] ]
                [ Button.view
                    [ Button.link
                    , Button.id (toggleId state.id)
                    , Button.expanded state.expanded
                    , Button.iconRight
                        (if state.expanded then
                            Icon.chevronUp

                         else
                            Icon.chevronDown
                        )
                    , Button.onClick (toMsg Toggle)
                    , Button.htmlAttrs
                        [ Attr.attribute "aria-controls" state.id
                        , Event.on "focus" (Decode.succeed (toMsg (ButtonFocus True)))
                        , Event.onBlur (Decode.succeed (toMsg (ButtonFocus False)))
                        ]
                    ]
                    text
                , Internal.viewIf state.buttonFocused (Focus.watch ((==) (toggleId state.id)) (toMsg (ButtonFocus False)))
                ]
        ]


{-| A scroll of the cut content away from its top left corner. The scroll back to the
corner (see `update`) is not one, so it does not open the block again.
-}
revealed : msg -> Decode.Decoder msg
revealed msg =
    Decode.map2 (\top left -> top > 0 || left > 0)
        (Decode.at [ "target", "scrollTop" ] Decode.float)
        (Decode.at [ "target", "scrollLeft" ] Decode.float)
        |> Decode.andThen
            (\moved ->
                if moved then
                    Decode.succeed msg

                else
                    Decode.fail "back at the corner"
            )


{-| The start of the probe's own animation (the name is shared with the stylesheet).
-}
inserted : msg -> Decode.Decoder msg
inserted msg =
    Decode.field "animationName" Decode.string
        |> Decode.andThen
            (\name ->
                if name == "klar-show-more-inserted" then
                    Decode.succeed msg

                else
                    Decode.fail "another animation"
            )


toggleId : String -> String
toggleId id =
    id ++ "-toggle"


probeId : String -> String
probeId id =
    id ++ "-probe"
