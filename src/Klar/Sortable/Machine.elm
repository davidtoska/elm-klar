module Klar.Sortable.Machine exposing
    ( Landing
    , Msg(..)
    , Note(..)
    , Sample
    , State
    , handleDomId
    , helpDomId
    , init
    , itemDomId
    , moveDomId
    , update
    , withdraw
    )

{-| What happens in `Klar.Sortable` when the user acts: a state, the messages that
change it and the commands that go with them. It is `Klar.Sortable` without the
drawing, in a module of its own so that the whole path of a drag (a press, the boxes
of the items arriving, the pointer moving, the drop) can be tested with the real
messages. The public module wraps the state and the message in types of its own that
nobody can take apart.
-}

import Browser.Dom as Dom
import Klar.Internal as Internal
import Klar.Sortable.Order as Order
import Klar.Sortable.Session as Session exposing (Device(..), Input(..), Layout, Point, Session)
import Task


{-| `origin` is where the item of the last drop came from (its index).
-}
type alias State =
    { domId : String
    , serial : Int
    , session : Maybe Session
    , drops : Int
    , last : Maybe Landing
    , origin : Int
    , note : Maybe Note
    , echo : Bool
    }


{-| The move of the last drop: the key of the item, the index it was given and the
keys of the drawn list as they are after the drop. With the keys the application's
list can be rearranged next to the neighbours of the new place, also when it is not
the list that was drawn (a filter hides some items, others came or went).
-}
type alias Landing =
    { key : String
    , to : Int
    , placed : List String
    }


{-| What the live region says: the last thing that happened.
-}
type Note
    = PickedUp String Int Int
    | MovedTo Int Int
    | AtLimit Int Int
    | Dropped String Int Int
    | Cancelled String Int Int


init : String -> State
init domId =
    { domId = domId
    , serial = 0
    , session = Nothing
    , drops = 0
    , last = Nothing
    , origin = 0
    , note = Nothing
    , echo = False
    }


{-| Takes back what the live region said about the last drop: the item is where it was.
-}
withdraw : State -> State
withdraw s =
    case ( s.session, s.last, s.note ) of
        ( Nothing, Just landing, Just note ) ->
            let
                total =
                    List.length landing.placed
            in
            if note == Dropped landing.key (landing.to + 1) total || note == MovedTo (landing.to + 1) total then
                { s | note = Just (Cancelled landing.key (s.origin + 1) total) }

            else
                s

        _ ->
            s


type Msg
    = Lift Layout
    | Press Layout Device Point Point
    | Measured Int String (Result Dom.Error Order.Rect)
    | PointerMoved Sample
    | Drop (List String)
    | Step Int
    | Jump Bool
    | Cancel
    | Blurred String
    | Focused (List String)
    | MoveBy Layout Int
    | Noop


type alias Sample =
    { page : Point
    , client : Point
    , buttons : Int
    }


{-| A live region says nothing when its text does not change, so a key or a move
button pressed again at the end of the list would be silent: the same note said
again flips `echo`, which the view writes as a non-breaking space at the end.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg s =
    let
        ( next, cmd ) =
            apply msg s

        again =
            case msg of
                Step _ ->
                    True

                Jump _ ->
                    True

                MoveBy _ _ ->
                    True

                _ ->
                    False
    in
    if again && next.note /= Nothing && next.note == s.note then
        ( { next | echo = not s.echo }, cmd )

    else
        ( next, cmd )


apply : Msg -> State -> ( State, Cmd Msg )
apply msg s =
    case msg of
        Lift layout ->
            case Session.keyboard (s.serial + 1) layout of
                Just session ->
                    ( { s
                        | serial = session.serial
                        , session = Just session
                        , note = Just (PickedUp session.source (session.from + 1) (List.length session.order))
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( s, Cmd.none )

        Press layout device page client ->
            case Session.pointer (s.serial + 1) layout device page client of
                Just session ->
                    ( { s | serial = session.serial, session = Just session }
                    , measure s.domId session
                    )

                Nothing ->
                    ( s, Cmd.none )

        Measured serial key (Ok rect) ->
            case s.session of
                Just session ->
                    if session.serial == serial then
                        follow session (Session.measured key rect session) s

                    else
                        ( s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Measured serial _ (Err _) ->
            -- an item is not on the page (the list has changed): nothing to follow
            case s.session of
                Just session ->
                    if session.serial == serial then
                        ( { s | session = Nothing }, Cmd.none )

                    else
                        ( s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        PointerMoved sample ->
            case s.session of
                Just session ->
                    case session.input of
                        Pointing pointing ->
                            if pointing.device == Mouse && sample.buttons == 0 then
                                -- the button was let go where nobody saw it
                                ( cancelled session s, Cmd.none )

                            else
                                follow session (Session.moved sample.page sample.client session) s

                        Keyboard ->
                            ( s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Drop keys ->
            case s.session of
                Just session ->
                    drop keys session s

                Nothing ->
                    ( s, Cmd.none )

        Step delta ->
            keyboardMove (Session.step delta) s

        Jump toEnd ->
            keyboardMove (Session.jump toEnd) s

        Cancel ->
            case s.session of
                Just session ->
                    ( cancelled session s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Focused keys ->
            -- a handle got the focus: a held item that is not in the list any more
            -- (it was taken away while it was held) has nothing to be held by
            case s.session of
                Just session ->
                    if List.member session.source keys then
                        ( s, Cmd.none )

                    else
                        ( { s | session = Nothing }, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Blurred key ->
            case s.session of
                Just session ->
                    if session.source == key then
                        ( cancelled session s, Cmd.none )

                    else
                        ( s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        MoveBy layout delta ->
            moveBy layout delta s

        Noop ->
            ( s, Cmd.none )


{-| A press of a move button: the item is picked up, moved one place and dropped in
one go, as with the keyboard, so it passes no fixed item and lands in `reorder`
like any drop. The focus goes back to the button, which the keyed list has moved
with its item (and the browser takes the focus from a moved element). While an item
is held (from the keyboard or the pointer) a press does nothing, so the held item
never goes back without a word.
-}
moveBy : Layout -> Int -> State -> ( State, Cmd Msg )
moveBy layout delta s =
    case ( s.session, Session.keyboard (s.serial + 1) layout ) of
        ( Just _, _ ) ->
            ( s, Cmd.none )

        ( Nothing, Just session ) ->
            let
                target =
                    (Session.step delta session).to

                total =
                    List.length session.order
            in
            if target == session.from then
                ( { s | serial = session.serial, session = Nothing, note = Just (AtLimit (session.from + 1) total) }
                , Cmd.none
                )

            else
                ( { s
                    | serial = session.serial
                    , session = Nothing
                    , drops = s.drops + 1
                    , last = Just { key = session.source, to = target, placed = Order.move session.from target session.order }
                    , origin = session.from
                    , note = Just (MovedTo (target + 1) total)
                  }
                , Internal.focus (moveDomId s.domId session.source delta) Noop
                )

        ( Nothing, Nothing ) ->
            ( s, Cmd.none )


{-| A pointer session changed (the boxes arrived, the pointer moved): keep the new
session, say what changed and, when the press has just become a drag, put the
focus on the handle so that `Escape` reaches it.
-}
follow : Session -> Session -> State -> ( State, Cmd Msg )
follow before after s =
    let
        total =
            List.length after.order

        note =
            if after.lifted && not before.lifted then
                Just (PickedUp after.source (after.from + 1) total)

            else if after.lifted && after.to /= before.to then
                Just (MovedTo (after.to + 1) total)

            else
                s.note

        cmd =
            if after.lifted && not before.lifted then
                Internal.focus (handleDomId s.domId after.source) Noop

            else
                Cmd.none
    in
    ( { s | session = Just after, note = note }, cmd )


keyboardMove : (Session -> Session) -> State -> ( State, Cmd Msg )
keyboardMove change s =
    case s.session of
        Just session ->
            case session.input of
                Keyboard ->
                    let
                        next =
                            change session

                        total =
                            List.length next.order

                        note =
                            if next.to == session.to then
                                AtLimit (next.to + 1) total

                            else
                                MovedTo (next.to + 1) total
                    in
                    ( { s | session = Just next, note = Just note }
                    , case List.head (List.drop next.to next.order) of
                        Just key ->
                            reveal (itemDomId s.domId key)

                        Nothing ->
                            Cmd.none
                    )

                Pointing _ ->
                    ( s, Cmd.none )

        Nothing ->
            ( s, Cmd.none )


drop : List String -> Session -> State -> ( State, Cmd Msg )
drop keys session s =
    let
        total =
            List.length session.order

        refocus =
            Internal.focus (handleDomId s.domId session.source) Noop
    in
    case Session.finish keys session of
        Session.Dropped target ->
            ( { s
                | session = Nothing
                , drops = s.drops + 1
                , last = Just { key = session.source, to = target, placed = Order.move session.from target session.order }
                , origin = session.from
                , note = Just (Dropped session.source (target + 1) total)
              }
            , refocus
            )

        Session.Kept ->
            ( { s | session = Nothing, origin = session.from, note = Just (Dropped session.source (session.from + 1) total) }
            , refocus
            )

        Session.Pressed ->
            -- a click on the handle: it focuses, as a button does
            ( { s | session = Nothing }, refocus )

        Session.Stale ->
            ( cancelled session s, Cmd.none )


{-| Ends the session without moving anything. It says so when an item was held.
-}
cancelled : Session -> State -> State
cancelled session s =
    { s
        | session = Nothing
        , note =
            if session.lifted then
                Just (Cancelled session.source (session.from + 1) (List.length session.order))

            else
                s.note
    }


{-| Asks for the box of every item. The answers come one by one as `Measured`
messages (a `Task` is one frame long, and they all run in the same frame).
-}
measure : String -> Session -> Cmd Msg
measure domId session =
    session.order
        |> List.map
            (\key ->
                Dom.getElement (itemDomId domId key)
                    |> Task.map .element
                    |> Task.attempt (Measured session.serial key)
            )
        |> Cmd.batch


{-| Scrolls the window so that an item is on the screen: the target of a move with
the keys can be far from the item that is held.
-}
reveal : String -> Cmd Msg
reveal id =
    Dom.getViewport
        |> Task.andThen
            (\viewport ->
                Dom.getElement id
                    |> Task.andThen
                        (\found ->
                            let
                                top =
                                    found.element.y

                                bottom =
                                    top + found.element.height

                                window =
                                    viewport.viewport
                            in
                            if top < window.y + 8 then
                                Dom.setViewport window.x (max 0 (top - 8))

                            else if bottom > window.y + window.height - 8 then
                                Dom.setViewport window.x (bottom - window.height + 8)

                            else
                                Task.succeed ()
                        )
            )
        |> Task.attempt (\_ -> Noop)



-- DOM IDS


itemDomId : String -> String -> String
itemDomId domId key =
    domId ++ "-item-" ++ Internal.percentEncode key


handleDomId : String -> String -> String
handleDomId domId key =
    domId ++ "-handle-" ++ Internal.percentEncode key


helpDomId : String -> String
helpDomId domId =
    domId ++ "-help"


{-| The id of the "Move up" (a negative step) or "Move down" button of an item.
-}
moveDomId : String -> String -> Int -> String
moveDomId domId key delta =
    domId
        ++ (if delta < 0 then
                "-up-"

            else
                "-down-"
           )
        ++ Internal.percentEncode key
