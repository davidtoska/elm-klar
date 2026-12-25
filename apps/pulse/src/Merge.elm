module Merge exposing (Part, field, fields, take)

{-| A 409 on a form: each compared field once, both as the resolver shows it and as its winner goes back into the
form. The values keep their types (`Klar.ConflictResolver.fieldWith`), so nothing is read back from text.
-}

import Klar.ConflictResolver as Conflict
import Klar.Form as Form
import Klar.Ids as Ids


type Part
    = Part (Conflict.Field String) (Conflict.State -> Form.State () -> Form.State ())


{-| One field: its text for people, its id and label, how it is read from a record and how a value is set in the form.
-}
field :
    { base : values, yours : values, theirs : values }
    -> (value -> String)
    -> ( String, String )
    -> (values -> value)
    -> (value -> Form.State () -> Form.State ())
    -> Part
field sides toText ( id, label ) get set =
    let
        versions =
            { base = Just (get sides.base), yours = Just (get sides.yours), theirs = Just (get sides.theirs) }
    in
    Part (Conflict.fieldWith toText id label versions)
        (\resolver form ->
            case Conflict.resolvedValue Ids.string toText id versions resolver of
                Just (Just winner) ->
                    set winner form

                _ ->
                    form
        )


fields : List Part -> List (Conflict.Field String)
fields =
    List.map (\(Part shown _) -> shown)


{-| The form with the winner of every field.
-}
take : Conflict.State -> List Part -> Form.State () -> Form.State ()
take resolver parts form =
    List.foldl (\(Part _ apply) -> apply resolver) form parts
