module Klar.DataGrid.Stroke exposing (textOf, write)

{-| What a key that waited (`Struck`, `Resumed`) does to a text, as the text box of a cell
would take it with the caret at the end.
-}

import Klar.DataGrid.Types exposing (Stroke(..))
import Klar.Internal as Internal


{-| The text the stroke types, if it types one. A key with Alt alone types a character on
a Mac (Option+key).
-}
textOf : Stroke -> Maybe String
textOf stroke =
    case stroke of
        Text text ->
            Just text

        Key event ->
            if isText event then
                Just event.key

            else
                Nothing


isText : Internal.KeyEvent -> Bool
isText event =
    String.length event.key == 1 && not ((event.ctrl || event.meta) && not event.alt)


{-| The text after the stroke, or `Nothing` for a key that does not write.
-}
write : Stroke -> String -> Maybe String
write stroke text =
    case textOf stroke of
        Just typed ->
            Just (text ++ typed)

        Nothing ->
            case stroke of
                Key event ->
                    if event.key == "Backspace" && not (event.ctrl || event.meta || event.alt) then
                        -- a character, not half of an emoji
                        Just (String.toList text |> List.reverse |> List.drop 1 |> List.reverse |> String.fromList)

                    else
                        Nothing

                Text _ ->
                    Nothing
