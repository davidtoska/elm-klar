module Klar.Overlay.Focus exposing
    ( unhandled, escape
    , insidePopup, isInside
    , guard, Guard(..), lostDecoder, settle, letGo
    , Held, hold, left, Found(..), recover
    , strayed
    , watch
    , look, lookout, lookedDecoder, giveBack, giveBackNow, pageLookout
    )

{-| What the overlays (`Modal`, `Drawer`, `ConfirmDialog`, `Popover`, `Toast`) share
about keys and keyboard focus. Not exposed: the components use it, the application
never sees it.


# Keys

Keys are layered (the decision of the whole library): a control that handles a key
prevents its default, and an overlay around it ignores a key event whose
`defaultPrevented` is true. The `Enter` or `Escape` that ends an IME composition is
never acted on.

@docs unhandled, escape


# Where an element is

@docs insidePopup, isInside


# Lost focus

@docs guard, Guard, lostDecoder, settle, letGo


# Focus in a row that is moved

A keyed list that is sorted again takes a row out of the page and puts it back in its new
place, and the browser drops the focus that was in it. The `focusout` of that comes in the
middle of Elm's drawing, and no message may be sent for it: when the whole list goes away
because another page is drawn, the parent already maps messages for the new page, which
would get it. So the list remembers what has the focus and where it was drawn (`hold`,
`left`), and a view that draws it in another place looks afterwards (`recover`).

@docs Held, hold, left, Found, recover


# Focus that fell out of an open list

@docs strayed


# Focus that left without a word

@docs watch


# Focus after a surface closed

Elm has no way to ask where focus is: only an event says it (`document.activeElement`,
read by a decoder). So a surface that gives focus back looks first: its command
scrolls an invisible element it drew (the lookout) by a pixel, and the decoder of the
`scroll` event that follows sees where focus is by then. Focus that the application, or
another overlay, moved in the same update is there already, whatever the order of the
commands, and the surface leaves it alone. It takes two frames.

@docs look, lookout, lookedDecoder, giveBack, giveBackNow, pageLookout

-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.Internal.Escape as Escape
import Klar.Internal.Event as Event
import Task exposing (Task)


{-| Succeeds for a key event that nothing handled yet. It fails when an inner
control prevented the default (it handled the key itself: a field that cleared its
text, a popup that closed), and while an IME composition runs (`isComposing`, or
`keyCode` 229): that `Enter` or `Escape` belongs to the composition.
-}
unhandled : Decoder ()
unhandled =
    Decode.map2
        (\prevented isComposing -> not prevented && not isComposing)
        (optionalBool "defaultPrevented")
        Internal.composing
        |> Decode.andThen
            (\free ->
                if free then
                    Decode.succeed ()

                else
                    Decode.fail "handled already, or part of a composition"
            )


optionalBool : String -> Decoder Bool
optionalBool name =
    Decode.oneOf [ Decode.field name Decode.bool, Decode.succeed False ]


{-| `Escape` pressed inside the element with this id, that nothing handled yet (see
`unhandled`) and that was not pressed in a popup open inside it (a select, a menu:
that popup closes itself). Sends the message and prevents the default, so that the
layers around (a dialog under a popover, a global shortcut) leave it alone.
-}
escape : String -> msg -> Decoder ( msg, Bool )
escape ownerId msg =
    unhandled
        |> Decode.andThen (\_ -> Decode.field "key" Decode.string)
        |> Decode.andThen
            (\key ->
                if key /= "Escape" then
                    Decode.fail "not Escape"

                else
                    Decode.field "target" (insidePopup ownerId)
                        |> Decode.andThen
                            (\nested ->
                                if nested then
                                    Decode.fail "handled by a popup"

                                else
                                    Decode.succeed ( msg, True )
                            )
            )


{-| Walk up from a node to the element with this id: `True` if a popup layer
(`.klar-layer` or `.klar-popup`) lies on the way.
-}
insidePopup : String -> Decoder Bool
insidePopup ownerId =
    climb ownerId 0


climb : String -> Int -> Decoder Bool
climb ownerId depth =
    if depth > 60 then
        Decode.succeed False

    else
        Decode.oneOf
            [ Decode.field "id" Decode.string
                |> Decode.andThen
                    (\id ->
                        if id == ownerId then
                            Decode.succeed False

                        else
                            Decode.fail "keep climbing"
                    )
            , Decode.field "className" Decode.string
                |> Decode.andThen
                    (\names ->
                        let
                            tokens =
                                String.words names
                        in
                        if List.member "klar-layer" tokens || List.member "klar-popup" tokens then
                            Decode.succeed True

                        else
                            Decode.fail "keep climbing"
                    )
            , Decode.field "parentElement" (Decode.lazy (\_ -> climb ownerId (depth + 1)))
            , Decode.succeed False
            ]


{-| Is the node, or one of its ancestors, the element with this id?
-}
isInside : String -> Decoder Bool
isInside ownerId =
    inside ownerId 0


inside : String -> Int -> Decoder Bool
inside ownerId depth =
    if depth > 60 then
        Decode.succeed False

    else
        Decode.oneOf
            [ Decode.field "id" Decode.string
                |> Decode.andThen
                    (\id ->
                        if id == ownerId then
                            Decode.succeed True

                        else
                            Decode.fail "keep climbing"
                    )
            , Decode.field "parentElement" (Decode.lazy (\_ -> inside ownerId (depth + 1)))
            , Decode.succeed False
            ]


{-| What has the focus in a list: the key of its row, the id of the element itself (`""` when
it has none) and the place where the row was drawn then.
-}
type alias Held =
    { key : String, element : String, place : Int }


{-| The `focusin` of a row.
-}
hold : (String -> msg) -> Decoder msg
hold toMsg =
    Decode.map toMsg (Decode.oneOf [ Decode.at [ "target", "id" ] Decode.string, Decode.succeed "" ])


{-| The `focusout` that says that the focus was moved away, by the user or by the page. Not
when only the window lost it, and never for an element that is taken out of the page:
Chrome's event names no other element then, and `sourceCapabilities` is null (no input of
the user moved the focus). Other browsers send no event for that.
-}
left : msg -> Decoder msg
left msg =
    Decode.oneOf
        [ Decode.field "relatedTarget" (Decode.nullable (Decode.succeed ()))
            |> Decode.andThen (\other -> check (other /= Nothing))
        , Decode.oneOf [ Decode.field "sourceCapabilities" (Decode.null False), Decode.succeed True ]
            |> Decode.andThen check
            |> Decode.andThen (\_ -> onBody)
            |> Decode.andThen check
        ]
        |> Decode.map (\_ -> msg)


check : Bool -> Decoder ()
check holds =
    if holds then
        Decode.succeed ()

    else
        Decode.fail "not this one"


{-| Where the focus is, for `recover`: on nothing, in the element asked about, or somewhere
else.
-}
type Found
    = Dropped
    | Within
    | Elsewhere


{-| Looks once where the focus is, a moment after it is drawn, and says it against the
element with this id. Focus that the application or a closing menu moved in the same update
is there by then. Stop drawing it on any answer: the guards of the dialogs and the popovers
wait a while for it (not for ever: it says nothing while the list is hidden, with
`display: none`). It needs no place of its own; `settle` is the same for the toasts.
-}
recover : String -> (Found -> msg) -> Html msg
recover ownerId toMsg =
    Html.span [ Internal.cls [ "klar-recover" ] ]
        [ Html.span
            [ Internal.cls [ "klar-modal__guard" ]
            , Attr.attribute "aria-hidden" "true"
            , Event.on "animationstart" (focusLost |> Decode.andThen (\_ -> find ownerId) |> Decode.map toMsg)
            ]
            []
        ]


find : String -> Decoder Found
find ownerId =
    Decode.map2
        (\dropped within ->
            if dropped then
                Dropped

            else if within then
                Within

            else
                Elsewhere
        )
        onBody
        (Decode.oneOf
            [ Decode.at [ "target", "ownerDocument", "activeElement" ] (isInside ownerId)
            , Decode.succeed False
            ]
        )


{-| Drawn in the layer of an open combobox list for as long as it is open. The stylesheet runs
the animation once the focus is not in the field and its list (the element with this id): `lost`
when it is on nothing (the button that had it was taken out of the list, or disabled), `left`
when something else has it (the list was drawn again after the page or the dialog around it had
gone away). The `focusout` of an element that is taken out says neither: the page may be
another one by then.
-}
strayed : String -> { lost : msg, left : msg } -> Html msg
strayed ownerId msgs =
    Html.span
        [ Internal.cls [ "klar-modal__guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (focusLost
                |> Decode.andThen (\_ -> find ownerId)
                |> Decode.andThen
                    (\found ->
                        case found of
                            Dropped ->
                                Decode.succeed msgs.lost

                            Within ->
                                Decode.fail "only the window lost the focus"

                            Elsewhere ->
                                Decode.succeed msgs.left
                    )
            )
        ]
        []


{-| Drawn by a component for as long as its state counts on the focus being in it (a text that
is read when the user leaves the field, an item held with the keyboard, a list that closes
then). The message says, once, that the focus is not there: the component was taken off the
page and is drawn again now, or its element was replaced or lost the focus to nothing. The
`blur` of an element that is taken out is never sent (`Klar.Internal.Event`), so the state
would wait for ever. Answer it as that `blur`, and stop drawing it then.

It must be a direct child of an element that holds everything the focus may be in: the
stylesheet runs the animation when that element does not. The function knows the ids that
count as "in it"; when one of them is the focused element, only the window lost the focus.

-}
watch : (String -> Bool) -> msg -> Html msg
watch ours msg =
    Html.span
        [ Internal.cls [ "klar-focus-watch" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (focusLost
                |> Decode.andThen
                    (\_ ->
                        Decode.oneOf
                            [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string
                            , Decode.succeed ""
                            ]
                    )
                |> Decode.andThen
                    (\id ->
                        if id /= "" && ours id then
                            Decode.fail "only the window lost the focus"

                        else
                            Decode.succeed msg
                    )
            )
        ]
        []


{-| What a guard watches for.

  - `Modal`: no overlay holds focus. A modal dialog takes focus back whatever has it,
    since nothing outside it may.
  - `Idle`: no overlay holds focus and nothing else does either (focus fell to the
    body). A popover only picks up focus that was dropped, never focus that the user
    or the application moved to the page.

The toast stack has a guard of its own kind, `settle`.

-}
type Guard
    = Modal
    | Idle


{-| An invisible element that tells its surface when focus is lost. The stylesheet
runs the animation `klar-focus-lost` on it while no part of any overlay contains
focus (the element that had it was removed or disabled, and the page fell back to
the body). That start is the only signal pure Elm can get: browsers send no event
when a focused element disappears. The animation waits a few frames before it
starts, so a dialog that just opened, and moves focus into itself in the next frame,
is not taken for one that lost it.

The stylesheet (`Klar.Internal.Css.Overlay`) names the surfaces that hold focus
(`.klar-modal__dialog`, `.klar-popover__popup`, `.klar-toasts`, the palette), and
the guard must be a direct child of a dialog or a popover. While a dialog or the
palette is open, only a popover inside a dialog keeps watch: one left open on the
page behind must not pull focus out of the dialog.

-}
guard : Guard -> msg -> Html msg
guard kind lost =
    Html.span
        [ Internal.cls [ "klar-modal__guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart" (lostDecoder kind lost)
        ]
        []


{-| The `animationstart` of a guard that means focus was lost.
-}
lostDecoder : Guard -> msg -> Decoder msg
lostDecoder kind lost =
    focusLost
        |> Decode.andThen
            (\_ ->
                case kind of
                    Modal ->
                        Decode.succeed lost

                    Idle ->
                        onBody
                            |> Decode.andThen
                                (\dropped ->
                                    if dropped then
                                        Decode.succeed lost

                                    else
                                        Decode.fail "something on the page has focus"
                                )
            )


{-| A guard that decides once, a moment after it is drawn (the delay of its
animation, which runs whatever has focus): `lost` if focus is on the body then,
`found` if anything else has it (the application moved it, a dialog that just
opened took it, the user went on). The toast stack draws it while it brings back
the focus of a toast that went away, and stops drawing it on either message, so it
never keeps watch for good: while it is drawn, the guards of the dialogs and the
popovers wait.
-}
settle : { lost : msg, found : msg } -> Html msg
settle messages =
    Html.span
        [ Internal.cls [ "klar-modal__guard" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart"
            (focusLost
                |> Decode.andThen (\_ -> onBody)
                |> Decode.map
                    (\dropped ->
                        if dropped then
                            messages.lost

                        else
                            messages.found
                    )
            )
        ]
        []


{-| Drawn in a toast for as long as the state says that the pointer or the focus is in it:
the message says that neither is (the stylesheet runs the animation then). A toast whose
view was taken off the page while it was held gets no `mouseleave`.
-}
letGo : msg -> Html msg
letGo msg =
    Html.span
        [ Internal.cls [ "klar-toast__held" ]
        , Attr.attribute "aria-hidden" "true"
        , Event.on "animationstart" (Decode.map (\_ -> msg) focusLost)
        ]
        []


{-| The animation of a guard, and no other one.
-}
focusLost : Decoder ()
focusLost =
    Decode.field "animationName" Decode.string
        |> Decode.andThen
            (\name ->
                if name == "klar-focus-lost" then
                    Decode.succeed ()

                else
                    Decode.fail "another animation"
            )


{-| Is focus on the body (nothing has it) at the time of the event?
-}
onBody : Decoder Bool
onBody =
    Decode.oneOf
        [ Decode.at [ "target", "ownerDocument", "activeElement" ]
            (Decode.nullable (Decode.field "tagName" Decode.string))
        , Decode.succeed Nothing
        ]
        |> Decode.map
            (\active ->
                case active of
                    Nothing ->
                        True

                    Just "BODY" ->
                        True

                    Just _ ->
                        False
            )



-- LOOKING FIRST


{-| Look where focus is. The `lookout` of the surface with this id answers with its
message if focus is on nothing. When the surface drew no lookout (it left the page as it
closed, or there is no stylesheet) `otherwise` runs instead, usually `giveBack`.
-}
look : String -> Task Dom.Error () -> msg -> Cmd msg
look ownerId otherwise done =
    Dom.getViewportOf (lookoutId ownerId)
        |> Task.andThen
            (\found ->
                if found.scene.height > found.viewport.height then
                    Dom.setViewportOf (lookoutId ownerId)
                        0
                        (if found.viewport.y > 0 then
                            0

                         else
                            1
                        )

                else
                    otherwise
            )
        |> Task.onError (\_ -> otherwise)
        |> Task.attempt (\_ -> done)


lookoutId : String -> String
lookoutId ownerId =
    ownerId ++ "-lookout"


{-| The invisible element that `look` scrolls. The message is sent when focus is on
nothing (`Idle`), or, for a dialog that is open (`Modal`), on nothing that belongs to an
overlay. It gets the ids of the list that are on the page then, in their order: where focus
can go back to, so that no frame is spent on elements that are gone. Draw it while the
surface is open and after it closed.
-}
lookout : Guard -> String -> List String -> (List String -> msg) -> Html msg
lookout kind ownerId ids lost =
    Html.span
        [ Internal.cls [ "klar-lookout" ]
        , Attr.id (lookoutId ownerId)
        , Attr.attribute "aria-hidden" "true"
        , Event.on "scroll" (lookedDecoder kind ids |> Decode.map lost)
        ]
        [ Html.span [ Internal.cls [ "klar-lookout__far" ] ] [] ]


{-| The `scroll` of a lookout that finds focus on nothing (see `lookout`). The root of an
`AppShell` or of an `Overlay.host` counts as nothing: it has focus only after a click on
an empty place. The answer is the ids that are on the page: the browser names every
element with an id in the window object.
-}
lookedDecoder : Guard -> List String -> Decoder (List String)
lookedDecoder kind ids =
    Decode.map2 (||)
        onBody
        (Decode.oneOf
            [ Decode.at [ "target", "ownerDocument", "activeElement" ]
                (case kind of
                    Idle ->
                        Decode.map (hasClass [ "klar-app-shell", "klar-overlay-host" ]) className

                    Modal ->
                        Decode.map not
                            (anyOf
                                [ Escape.withinClass "klar-modal__dialog"
                                , Escape.withinClass "klar-popup"
                                , Escape.withinClass "klar-palette__panel"
                                , Escape.withinClass "klar-toasts"
                                ]
                            )
                )
            , Decode.succeed False
            ]
        )
        |> Decode.andThen
            (\dropped ->
                if dropped then
                    onPage ids

                else
                    Decode.fail "focus is on an element already"
            )


onPage : List String -> Decoder (List String)
onPage ids =
    List.foldr
        (\id rest ->
            if id == "" then
                rest

            else
                Decode.map2
                    (\here others ->
                        if here then
                            id :: others

                        else
                            others
                    )
                    (Decode.oneOf
                        [ Decode.at [ "target", "ownerDocument", "defaultView", id ] Decode.value
                            |> Decode.map (\_ -> True)
                        , Decode.succeed False
                        ]
                    )
                    rest
        )
        (Decode.succeed [])
        ids


anyOf : List (Decoder Bool) -> Decoder Bool
anyOf =
    List.foldl (Decode.map2 (||)) (Decode.succeed False)


hasClass : List String -> String -> Bool
hasClass names value =
    List.any (\name -> List.member name names) (String.words value)


className : Decoder String
className =
    Decode.oneOf [ Decode.field "className" Decode.string, Decode.succeed "" ]


{-| Focus goes to the first of these that exists, or to the start of the page, unless
something has focus. It asks again before each one: every try takes a frame, so while it
goes through the ids of elements that are gone the application can move focus itself (the
answer of a server came), and that focus stays. What the page itself draws
(`pageLookout`) tells whether anything has focus. The stylesheet gives that element a size
while `:focus` matches, which it does not in a window that is not the active one: focus is
then given back whatever has it, so a surface that is still drawn looks with its lookout
first.
-}
giveBack : List String -> Task Dom.Error ()
giveBack ids =
    Dom.getViewportOf pageLookoutId
        |> Task.map (\found -> found.viewport.width > 0)
        |> Task.onError (\_ -> Task.succeed False)
        |> Task.andThen
            (\taken ->
                if taken then
                    Task.succeed ()

                else
                    case List.filter ((/=) "") ids of
                        first :: rest ->
                            Dom.focus first |> Task.onError (\_ -> giveBack rest)

                        [] ->
                            Dom.focus Internal.pageStartId
            )


{-| `giveBack` for the answer of `look`: nothing has focus this moment, so the first of these
gets it in the next frame, before a dialog below that looks too has taken it for itself. Only
when that element has gone since does it look again.
-}
giveBackNow : List String -> Task Dom.Error ()
giveBackNow ids =
    case ids of
        first :: rest ->
            Dom.focus first |> Task.onError (\_ -> giveBack rest)

        [] ->
            giveBack []


{-| Drawn once on the page, by `Overlay.host` and by a `Klar.AppShell` that fills the
window (see `giveBack`).
-}
pageLookout : Html msg
pageLookout =
    Html.div
        [ Internal.cls [ "klar-page-lookout" ]
        , Attr.id pageLookoutId
        , Attr.attribute "aria-hidden" "true"
        ]
        []


pageLookoutId : String
pageLookoutId =
    "klar-page-lookout"
