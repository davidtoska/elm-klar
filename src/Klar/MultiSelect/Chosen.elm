module Klar.MultiSelect.Chosen exposing
    ( AllChosen
    , Selected
    , anyLeft
    , dedupe
    , dedupeBy
    , isChosen
    , unchosen
    )

{-| The chosen values of a multi select and the pure work on them: dropping duplicates,
asking whether a value is chosen, and what "Select all" still has to add. Unexposed;
`Klar.MultiSelect` keeps the `State`.
-}

import Klar.Select exposing (Option)
import Klar.Select.Option as Option


{-| What the last "Select all" left: every selectable match of this search text
was chosen, and these were their values. The button stays unavailable while the
search text and the matches are the same and no value was removed, which one pass
over the matches finds out, without comparing every match with every chosen value.
-}
type alias AllChosen id =
    { query : String
    , matches : List id
    }


{-| A chosen value, with its option when the component has seen it (so the
chip keeps its label even when a server search no longer returns it).
-}
type alias Selected id =
    { value : id
    , option : Maybe (Option id)
    }


dedupe : List id -> List id
dedupe list =
    dedupeBy identity list


{-| Drops the later items with the same key. Values are compared with `==`, so
this takes time in proportion to the square of the length: a list longer than
`dedupeLimit` is taken to hold unique values already, as the options of one list
must.
-}
dedupeBy : (a -> id) -> List a -> List a
dedupeBy key list =
    if List.length list > dedupeLimit then
        list

    else
        List.foldl
            (\item ( seen, kept ) ->
                if List.member (key item) seen then
                    ( seen, kept )

                else
                    ( key item :: seen, item :: kept )
            )
            ( [], [] )
            list
            |> Tuple.second
            |> List.reverse


dedupeLimit : Int
dedupeLimit =
    2000


{-| Whether a value is among the chosen ones.
-}
isChosen : id -> List (Selected id) -> Bool
isChosen v selected =
    List.any (\sel -> sel.value == v) selected


{-| Whether the options come, in their order, among the chosen values (with
other values between them): then every one of them is chosen. One pass over both
lists.
-}
inOrderAmong : List (Option id) -> List (Selected id) -> Bool
inOrderAmong opts selected =
    case opts of
        [] ->
            True

        opt :: rest ->
            case chosenAfter (Option.value opt) selected of
                Just later ->
                    inOrderAmong rest later

                Nothing ->
                    False


{-| The chosen values after the first one that is `v`, or `Nothing` when none is.
-}
chosenAfter : id -> List (Selected id) -> Maybe (List (Selected id))
chosenAfter v selected =
    case selected of
        [] ->
            Nothing

        sel :: rest ->
            if sel.value == v then
                Just rest

            else
                chosenAfter v rest


{-| The selectable matches that are not chosen yet, in their order. Each match is
first compared with the chosen value after the last one found and only then with
all of them, so when the chosen values follow the order of the options (as
"Select all" adds them) the work grows with the length of the lists, not with its
square.
-}
unchosen : List (Option id) -> List (Selected id) -> List (Option id)
unchosen matched selected =
    List.foldl
        (\opt ( next, left ) ->
            if Option.isDisabled opt then
                ( next, left )

            else
                case next of
                    sel :: rest ->
                        if sel.value == Option.value opt then
                            ( rest, left )

                        else if isChosen (Option.value opt) selected then
                            ( next, left )

                        else
                            ( next, opt :: left )

                    [] ->
                        if isChosen (Option.value opt) selected then
                            ( next, left )

                        else
                            ( next, opt :: left )
        )
        ( selected, [] )
        matched
        |> Tuple.second
        |> List.reverse


{-| The most `==` comparisons a render may spend on the state of "Select all".
-}
comparisonBudget : Int
comparisonBudget =
    200000


{-| Whether "Select all" has anything to add: a matching option that can be
chosen and is not chosen yet. Values are compared with `==`, so the exact answer
compares every match with every chosen value, and this runs on every render
(every hover and scroll). So it compares only when it must and when that is
cheap: while fewer values are chosen than there are matches to choose, some match
is not chosen; after a "Select all" of this search text nothing is left
(`allChosen`); matches that come in their order among the chosen values (as
"Select all" adds them) are all chosen, which one pass finds out; and when the
full comparison would be large the button stays available (the click works the
rest out once, in `update`, and then remembers it).
-}
anyLeft : { state | selected : List (Selected id), query : String, allChosen : Maybe (AllChosen id) } -> List (Option id) -> Bool
anyLeft state matched =
    let
        selectable =
            List.filter (\opt -> not (Option.isDisabled opt)) matched

        selectableCount =
            List.length selectable

        chosenCount =
            List.length state.selected
    in
    if selectableCount == 0 then
        False

    else if chosenCount < selectableCount then
        True

    else if state.allChosen == Just { query = state.query, matches = List.map Option.value selectable } then
        False

    else if inOrderAmong selectable state.selected then
        False

    else if selectableCount * chosenCount > comparisonBudget then
        True

    else
        List.any (\opt -> not (isChosen (Option.value opt) state.selected)) selectable
