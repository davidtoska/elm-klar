module Ledger.Merge exposing (Part, Versions, apply, choice, fields, number, part, text, toggle, within)

{-| Settling a record that two people changed (a 409): what the `ConflictResolver` compares, and what
its answer does to the draft. A form lists its fields once, as `Part`s, so a field that is shown is also
applied; the tests of each form hold that no field is missing from its list, since a field left
out is the other person's change overwritten without a word.
-}

import Copy.Customers as Words
import Copy.Lists as Lists
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)


{-| The draft of the three versions: the record both started from, this person's and the latest.
-}
type alias Versions draft =
    { base : Maybe draft, yours : draft, theirs : draft }


type Part draft
    = Part
        { field : Locale -> Versions draft -> ConflictResolver.Field String
        , take : Locale -> ConflictResolver.State -> Versions draft -> draft -> draft
        }


{-| One value of the draft: its id, its label, how it is shown, and how it is read and written.
-}
part : String -> (Locale -> String) -> (Locale -> value -> String) -> (draft -> Maybe value) -> (Maybe value -> draft -> draft) -> Part draft
part id label show get set =
    let
        values v =
            { base = Maybe.andThen get v.base, yours = get v.yours, theirs = get v.theirs }
    in
    Part
        { field = \locale v -> ConflictResolver.fieldWith (show locale) id (label locale) (values v)
        , take =
            \locale decisions v draft ->
                case ConflictResolver.resolvedValue Ids.string (show locale) id (values v) decisions of
                    Just winner ->
                        if winner == get v.yours then
                            -- what is typed stays as it is, also the part of it that is not a value yet
                            draft

                        else
                            set winner draft

                    Nothing ->
                        draft
        }


{-| A text field of a form.
-}
text : String -> (Locale -> String) -> Form.Field String -> Part (Form.State ())
text id label field =
    part id label (\_ -> identity) (Form.get field >> Just) (Maybe.withDefault "" >> Form.set field)


{-| A field of a form that may be empty: a choice, a date, an amount.
-}
choice : String -> (Locale -> String) -> (Locale -> value -> String) -> Form.Field (Maybe value) -> Part (Form.State ())
choice id label show field =
    part id label show (Form.get field) (Form.set field)


number : String -> (Locale -> String) -> Form.Field (Maybe Float) -> Part (Form.State ())
number id label field =
    choice id label (\_ -> String.fromFloat) field


toggle : String -> (Locale -> String) -> Form.Field Bool -> Part (Form.State ())
toggle id label field =
    part id
        label
        (\locale on ->
            if on then
                Lists.yes locale

            else
                Words.no locale
        )
        (Form.get field >> Just)
        (Maybe.withDefault False >> Form.set field)


{-| A part of something the draft holds, such as the form beside a value outside it.
-}
within : (outer -> inner) -> (inner -> outer -> outer) -> Part inner -> Part outer
within get set (Part inner) =
    let
        versions v =
            { base = Maybe.map get v.base, yours = get v.yours, theirs = get v.theirs }
    in
    Part
        { field = \locale v -> inner.field locale (versions v)
        , take = \locale decisions v outer -> set (inner.take locale decisions (versions v) (get outer)) outer
        }


{-| What the resolver shows. Its ids are texts: `Klar.Ids.string`.
-}
fields : Locale -> List (Part draft) -> Versions draft -> List (ConflictResolver.Field String)
fields locale parts versions =
    List.map (\(Part p) -> p.field locale versions) parts


{-| This person's draft with the winner of every part.
-}
apply : Locale -> List (Part draft) -> ConflictResolver.State -> Versions draft -> draft
apply locale parts decisions versions =
    List.foldl (\(Part p) -> p.take locale decisions versions) versions.yours parts
