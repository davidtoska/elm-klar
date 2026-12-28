module Klar.SavedViews.Helpers exposing (..)

{-| Pure helpers of `Klar.SavedViews`: name rules, lookups and the form. Not exposed.
-}

import Klar.SavedViews.Types exposing (Form, Mode(..), Problem(..))


{-| The view with this name, ignoring case and surrounding spaces (names are unique
that way).
-}
find : String -> List { a | name : String } -> Maybe { a | name : String }
find name list =
    list |> List.filter (\saved -> sameName saved.name name) |> List.head


sameName : String -> String -> Bool
sameName a b =
    String.toLower (String.trim a) == String.toLower (String.trim b)


checkName : List { a | name : String } -> Maybe String -> String -> Maybe Problem
checkName list except name =
    if String.trim name == "" then
        Just Missing

    else if List.any (\saved -> sameName saved.name name && Just saved.name /= except) list then
        Just Taken

    else
        Nothing


isLockedView : String -> List { a | name : String, isLocked : Bool } -> Bool
isLockedView name list =
    List.any (\saved -> saved.name == name && saved.isLocked) list


orElse : Maybe a -> Maybe a -> Maybe a
orElse fallback maybe =
    case maybe of
        Just _ ->
            maybe

        Nothing ->
            fallback


mapForm : (Form -> Form) -> Mode -> Mode
mapForm change mode =
    case mode of
        Saving form ->
            Saving (change form)

        Renaming original form ->
            Renaming original (change form)

        other ->
            other


indexOf : String -> List { a | name : String } -> Int
indexOf name list =
    list
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, saved ) -> saved.name == name)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0
