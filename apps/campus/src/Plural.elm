module Plural exposing (count)

{-| Numbers with their nouns. Its own module because both the texts (`Copy.*`) and `Ui` need it.
-}

import Klar.Locale as Locale exposing (Locale)


{-| "1 cell", "12 cells": a number with its noun, singular and plural in both languages.
-}
count : Locale -> Int -> { nb : ( String, String ), en : ( String, String ) } -> String
count locale n words =
    let
        ( one, many ) =
            Locale.pick locale words
    in
    String.fromInt n
        ++ " "
        ++ (if n == 1 then
                one

            else
                many
           )
