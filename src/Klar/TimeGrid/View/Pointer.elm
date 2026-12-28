module Klar.TimeGrid.View.Pointer exposing (..)

{-| The pointer and touch hooks and decoders of `Klar.TimeGrid.View`. Not exposed.
-}

import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.TimeGrid.Core as Core exposing (Event(..), Model, Msg(..), Placement(..), State(..))
import Klar.TimeGrid.Drag as Drag
import Klar.TimeGrid.View.Data exposing (..)
import Time


dragging : Model -> Bool
dragging model =
    case model.drag of
        Core.Dragging _ ->
            True

        _ ->
            False


{-| The event a pointer drag holds, drawn dimmed where it was.
-}
draggedKey : Model -> Maybe String
draggedKey model =
    case model.drag of
        Core.Dragging d ->
            case d.press.gesture of
                Drag.Moving key ->
                    Just key

                Drag.Resizing key ->
                    Just key

                Drag.Creating ->
                    Nothing

        _ ->
            Nothing


{-| The body's pointer handlers: one delegated `pointerdown` always, and while a
press or a drag goes on the moves, the release, the scroll of the body (so the drag
stays under the pointer), Escape and `pointercancel`. A finger's or a pen's press
also keeps the long press from opening a context menu, and once it drags, keeps the
finger from scrolling (the `touchmove` handler is there from the press on, so the
browser knows of it before the finger moves).
-}
pointerHooks : Frame id msg -> List (Html.Attribute msg)
pointerHooks frame =
    let
        toMsg =
            frame.toMsg

        send m =
            toMsg (DragMsg m)
    in
    Event.on "pointerdown" (pressDecoder frame |> Decode.map toMsg)
        :: (case frame.model.drag of
                Core.Idle ->
                    []

                Core.Pressed press ->
                    tracking send ++ touchHooks frame press False

                Core.Dragging d ->
                    tracking send ++ touchHooks frame d.press True
           )


tracking : (Core.DragMsg -> msg) -> List (Html.Attribute msg)
tracking send =
    [ Event.on "pointermove" (Decode.map (send << Core.DragMove) sampleDecoder)
    , Event.on "pointerup" (Decode.map (send << Core.DragRelease) sampleDecoder)
    , Event.on "pointercancel" (Decode.succeed (send Core.DragCancel))
    , Event.on "scroll" (Decode.map (send << Core.DragScroll) scrollDecoder)
    , Internal.onKeys [ ( "Escape", send Core.DragCancel ) ]
    ]


touchHooks : Frame id msg -> Drag.Press -> Bool -> List (Html.Attribute msg)
touchHooks frame press lifted =
    if Drag.waitsForLongPress press then
        [ Event.preventDefaultOn "contextmenu" (Decode.succeed ( frame.toMsg NoOp, True ))
        , Event.preventDefaultOn "touchmove"
            (if lifted then
                Decode.succeed ( frame.toMsg NoOp, True )

             else
                Decode.fail "a finger that has not been held still scrolls"
            )
        ]

    else
        []


{-| Where the pointer is and how far the body is scrolled (`currentTarget` is the
body, which holds the handlers).
-}
sampleDecoder : Decoder Drag.Sample
sampleDecoder =
    Decode.map3 Drag.Sample
        (Decode.map2 Drag.Point (Decode.field "clientX" Decode.float) (Decode.field "clientY" Decode.float))
        (Decode.oneOf [ Decode.field "currentTarget" scrollDecoderOf, Decode.succeed { x = 0, y = 0 } ])
        (Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ])


scrollDecoder : Decoder Drag.Point
scrollDecoder =
    Decode.field "currentTarget" scrollDecoderOf


scrollDecoderOf : Decoder Drag.Point
scrollDecoderOf =
    Decode.map2 Drag.Point (Decode.field "scrollLeft" Decode.float) (Decode.field "scrollTop" Decode.float)


{-| What a press landed on, read by walking up from its target.
-}
type Hit
    = HitCell { column : Int, minute : Int, width : Float, height : Float }
    | HitEvent { key : String, handle : Bool, x : Float, y : Float, column : Int, width : Float, height : Float }


{-| A press of the primary button on a slot cell (create), on an event (move) or on
its handle (resize). Anything else fails, so its click does what it always does: an
all-day bar, a piece of an event that began on an earlier day, a mark at the edge of
the shown hours, a skipped slot, an event that may not be moved, any slot when the
grid is read only.
-}
pressDecoder : Frame id msg -> Decoder Msg
pressDecoder frame =
    Decode.map5
        (\pointer primary sample offset hit ->
            if primary then
                pressOf frame pointer sample offset hit

            else
                Nothing
        )
        (Decode.field "pointerType" Decode.string)
        (Decode.map2 (\button primary -> button == 0 && primary)
            (Decode.field "button" Decode.int)
            (Decode.oneOf [ Decode.field "isPrimary" Decode.bool, Decode.succeed True ])
        )
        sampleDecoder
        (Decode.map2 Drag.Point (Decode.field "offsetX" Decode.float) (Decode.field "offsetY" Decode.float))
        (Decode.field "target" (hitDecoder 0 { x = 0, y = 0 } False))
        |> Decode.map2 (\rtl -> Maybe.map (\p -> { p | rtl = rtl }))
            (Decode.oneOf [ Decode.field "currentTarget" (rtlDecoder 0), Decode.succeed False ])
        |> Decode.andThen
            (\press ->
                case press of
                    Just p ->
                        Decode.succeed (DragMsg (Core.DragPress p))

                    Nothing ->
                        Decode.fail "not a press the grid takes"
            )


{-| Walks up from the pressed element to a slot cell (only the cell itself: its
`offsetX`/`offsetY` are the press's) or an event button, adding up the offsets of the
elements passed (each one's `offsetParent` is the next: the button is positioned), so
the press's place inside the column is known without measuring the page.
-}
hitDecoder : Int -> Drag.Point -> Bool -> Decoder Hit
hitDecoder depth acc handle =
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.field "className" Decode.string, Decode.succeed "" ] |> Decode.map String.words)
        (Decode.map2 Drag.Point (numberField "offsetLeft") (numberField "offsetTop"))
        |> Decode.andThen
            (\( classes, own ) ->
                let
                    has name =
                        List.member name classes
                in
                if has "klar-time-grid__cell" then
                    if depth == 0 then
                        Decode.map4 (\column minute width height -> HitCell { column = column, minute = minute, width = width, height = height })
                            (intData "column")
                            (intData "minute")
                            (Decode.field "offsetWidth" Decode.float)
                            (Decode.field "offsetHeight" Decode.float)

                    else
                        Decode.fail "inside a cell"

                else if has "klar-time-grid__event" then
                    if List.any has [ "klar-time-grid__event--piece", "klar-time-grid__event--mark", "klar-time-grid__event--bar" ] then
                        Decode.fail "not an event the pointer moves"

                    else
                        Decode.map4
                            (\key column width height ->
                                HitEvent
                                    { key = key
                                    , handle = handle
                                    , x = acc.x + own.x
                                    , y = acc.y + own.y
                                    , column = column
                                    , width = width
                                    , height = height
                                    }
                            )
                            (Decode.at [ "dataset", "key" ] Decode.string)
                            (Decode.field "parentElement" (intData "column"))
                            (Decode.at [ "parentElement", "offsetWidth" ] Decode.float)
                            (Decode.at [ "parentElement", "offsetHeight" ] Decode.float)

                else if depth < 4 then
                    Decode.field "parentElement"
                        (Decode.lazy (\_ -> hitDecoder (depth + 1) { x = acc.x + own.x, y = acc.y + own.y } (handle || has "klar-time-grid__handle")))

                else
                    Decode.fail "not in the grid"
            )


{-| Where a held event is laid out: where it was, or where the keyboard carried it into
the shown period (`Core.Away`). It is drawn where it would go, shifted from there.
-}
anchorOf : Core.Grab -> Core.Place
anchorOf g =
    case g.away of
        Just away ->
            away.at

        Nothing ->
            g.from


{-| Key bindings (as `Internal.onKeys`) whose Left and Right follow the screen: the
bindings name them in the columns' order (Right is the next column, a later day), and
in a right-to-left page, where the first column is on the right, ArrowLeft is read as
ArrowRight and ArrowRight as ArrowLeft (the WAI-ARIA grid practice; a pointer drag
follows the page the same way, `Drag.Press.rtl`). The direction is read at each
Left or Right from the focused element up (`rtlDecoder`), so a page that changes its
`dir` is followed at once.
-}
onVisualKeys : List ( String, msg ) -> Html.Attribute msg
onVisualKeys bindings =
    Event.preventDefaultOn "keydown"
        (Internal.keyEvent
            |> Decode.andThen
                (\event ->
                    if event.key == "ArrowLeft" || event.key == "ArrowRight" then
                        Decode.oneOf [ Decode.field "currentTarget" (rtlDecoder 0), Decode.succeed False ]
                            |> Decode.map
                                (\rtl ->
                                    if rtl then
                                        { event | key = mirroredArrow event.key }

                                    else
                                        event
                                )

                    else
                        Decode.succeed event
                )
            |> Decode.andThen
                (\event ->
                    case Internal.binding event bindings of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"
                )
        )


mirroredArrow : String -> String
mirroredArrow key =
    if key == "ArrowLeft" then
        "ArrowRight"

    else
        "ArrowLeft"


{-| Whether the grid is drawn right to left: the `dir` attribute of the nearest element
from the body up that has one (`rtl` or `ltr`; `auto` and none go on up). Read once,
at a press, and at each Left or Right (`onVisualKeys`).
-}
rtlDecoder : Int -> Decoder Bool
rtlDecoder depth =
    Decode.oneOf [ Decode.field "dir" Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\dir ->
                if String.toLower dir == "rtl" then
                    Decode.succeed True

                else if String.toLower dir == "ltr" || depth >= 60 then
                    Decode.succeed False

                else
                    Decode.oneOf
                        [ Decode.field "parentElement" (Decode.lazy (\_ -> rtlDecoder (depth + 1)))
                        , Decode.succeed False
                        ]
            )


numberField : String -> Decoder Float
numberField name =
    Decode.oneOf [ Decode.field name Decode.float, Decode.succeed 0 ]


intData : String -> Decoder Int
intData name =
    Decode.at [ "dataset", name ] Decode.string
        |> Decode.andThen
            (\text ->
                case String.toInt text of
                    Just n ->
                        Decode.succeed n

                    Nothing ->
                        Decode.fail ("data-" ++ name ++ " is not a number")
            )


pressOf : Frame id msg -> String -> Drag.Sample -> Drag.Point -> Hit -> Maybe Drag.Press
pressOf frame pointer sample offset hit =
    let
        press gesture column within width height place length =
            { gesture = gesture
            , pointer = pointer
            , at = sample
            , column = column
            , rtl = False
            , period = 0
            , inColumn = within
            , columnWidth = width
            , slotHeight = height
            , place = place
            , length = length
            , columns = frame.context.columns
            , slot = frame.slot
            , hours = frame.hours
            , zone = frame.zone
            }
    in
    case hit of
        HitCell cell ->
            if frame.config.readOnly || not frame.config.creatable || frame.context.skipped cell.column cell.minute || cell.column >= List.length frame.columns then
                Nothing

            else
                Just
                    (press Drag.Creating
                        cell.column
                        { x = offset.x, y = toFloat ((cell.minute - frame.hours.from) // frame.slot) * cell.height + offset.y }
                        cell.width
                        cell.height
                        Nothing
                        0
                    )

        HitEvent event ->
            frame.context.spots
                |> List.filter (\s -> s.key == event.key && s.movable && not s.allDay && s.column == event.column)
                |> List.head
                |> Maybe.map
                    (\spot ->
                        press
                            (if event.handle then
                                Drag.Resizing spot.key

                             else
                                Drag.Moving spot.key
                            )
                            event.column
                            { x = event.x + offset.x, y = event.y + offset.y }
                            event.width
                            (event.height / toFloat (max 1 (List.length frame.rows)))
                            (Just spot.place)
                            (case spot.when of
                                TimedAt w ->
                                    Time.posixToMillis w.end - Time.posixToMillis w.start

                                AllDayOn _ ->
                                    0
                            )
                    )
