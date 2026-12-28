module Klar.PermissionMatrix.Keys exposing (..)

{-| The event decoders of `Klar.PermissionMatrix` that do not mention its opaque types
(`Access`, `Cell`, `Msg`): the place an event started on, a key press with whether it
repeats, what a key does to a cell and where an arrow key leads. It is not exposed:
`Klar.PermissionMatrix` imports it.

Every stop of the grid carries its place (data-r, data-c). A handler on the grid reads
the place of the element an event started on, so no cell needs a handler of its own.

-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.PermissionMatrix.Grid as Grid


type alias Target =
    { row : Int
    , column : Int

    -- the event started on the element that has the place, not on something inside it (a checkbox)
    , own : Bool

    -- the element is the "inherit again" mark of a cell
    , reset : Bool
    }


targetDecoder : Decoder Target
targetDecoder =
    Decode.field "target" (findTarget 0)


findTarget : Int -> Decoder Target
findTarget depth =
    Decode.oneOf
        [ Decode.map3 (\r c reset -> { row = r, column = c, own = depth == 0, reset = reset })
            (Decode.at [ "dataset", "r" ] intText)
            (Decode.at [ "dataset", "c" ] intText)
            (Decode.oneOf
                [ Decode.at [ "dataset", "reset" ] Decode.string |> Decode.map (\text -> text == "1")
                , Decode.succeed False
                ]
            )
        , if depth < 4 then
            Decode.field "parentElement" (Decode.lazy (\_ -> findTarget (depth + 1)))

          else
            Decode.fail "not inside the grid"
        ]


intText : Decoder Int
intText =
    Decode.string
        |> Decode.andThen
            (\text ->
                case String.toInt text of
                    Just n ->
                        Decode.succeed n

                    Nothing ->
                        Decode.fail "not a number"
            )


{-| A key press, with whether it is the browser repeating a key that is held down.
`Internal.KeyEvent` does not carry that, and holding Space on a cell must not flip it
again and again.
-}
type alias KeyPress =
    { key : String
    , ctrl : Bool
    , meta : Bool
    , shift : Bool
    , alt : Bool
    , repeat : Bool
    }


keyPress : Decoder KeyPress
keyPress =
    Decode.map2 (\event repeat -> { event | repeat = repeat })
        (Internal.keyEvent
            |> Decode.map (\event -> { key = event.key, ctrl = event.ctrl, meta = event.meta, shift = event.shift, alt = event.alt, repeat = False })
        )
        (Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ])


plainKey : KeyPress -> Bool
plainKey press =
    not press.ctrl && not press.meta && not press.alt && not press.shift


{-| What a key does to the cell it is on.
-}
type Intent
    = Toggle
    | InheritAgain


cellIntent : KeyPress -> Maybe Intent
cellIntent press =
    if not (plainKey press) then
        Nothing

    else if press.key == " " || press.key == "Enter" then
        Just Toggle

    else if press.key == "Delete" || press.key == "Backspace" then
        Just InheritAgain

    else
        Nothing


navigationKey : KeyPress -> Maybe Grid.Key
navigationKey press =
    if press.alt || press.meta || press.shift then
        Nothing

    else
        case ( press.key, press.ctrl ) of
            ( "ArrowUp", False ) ->
                Just Grid.Up

            ( "ArrowDown", False ) ->
                Just Grid.Down

            ( "ArrowLeft", False ) ->
                Just Grid.Left

            ( "ArrowRight", False ) ->
                Just Grid.Right

            ( "Home", False ) ->
                Just Grid.Home

            ( "End", False ) ->
                Just Grid.End

            ( "Home", True ) ->
                Just Grid.CtrlHome

            ( "End", True ) ->
                Just Grid.CtrlEnd

            ( "PageUp", False ) ->
                Just Grid.PageUp

            ( "PageDown", False ) ->
                Just Grid.PageDown

            _ ->
                Nothing
