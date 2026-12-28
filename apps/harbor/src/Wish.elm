module Wish exposing (Wish, begin, first, next, number, settle)

{-| When a press of a button is the same wish as the press before it. After a lost reply the server may have
done what was asked, so the next press must send the same command: the same number in its id, and the same
revision of the record, although the page may have read a newer one meanwhile. The wish ends when it is
granted, when the server says that somebody else was first, or when the form is opened anew.

    ( wish, sent ) =
        Wish.begin order.id order.revision model.wish

-}

import Klar.Remote as Remote


type Wish
    = Wish { number : Int, held : Maybe ( String, Int ) }


first : Wish
first =
    Wish { number = 0, held = Nothing }


{-| A press on a record, with the revision on screen. A new record has neither: `""` and `0`.
-}
begin : String -> Int -> Wish -> ( Wish, { number : String, revision : Int } )
begin record revision (Wish wish) =
    let
        sent =
            case wish.held of
                Just ( held, at ) ->
                    if held == record then
                        at

                    else
                        revision

                Nothing ->
                    revision
    in
    ( Wish { wish | held = Just ( record, sent ) }, { number = String.fromInt wish.number, revision = sent } )


{-| The number alone, for a command that says how the record shall be (its lines, its limits): sent again on a
newer revision it changes nothing more, so the revision on screen can be sent as it is.
-}
number : Wish -> String
number (Wish wish) =
    String.fromInt wish.number


{-| The answer to the press. A refusal for an old revision lets go of it, so the next press is about the
record as it is now; every other failure keeps the wish.
-}
settle : Result Remote.Problem a -> Wish -> Wish
settle result (Wish wish) =
    case result of
        Ok _ ->
            next (Wish wish)

        Err problem ->
            if Remote.kind problem == Remote.conflict then
                Wish { wish | held = Nothing }

            else
                Wish wish


{-| Another wish: the form is opened again, or everything on the page is given up. No number is used twice.
-}
next : Wish -> Wish
next (Wish wish) =
    Wish { number = wish.number + 1, held = Nothing }
