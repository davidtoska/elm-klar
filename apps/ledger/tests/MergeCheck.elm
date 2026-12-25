module MergeCheck exposing (takesAll)

import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Ledger.Merge as Merge


{-| The other person changed every value of the record, and this one none: what the form holds after the
conflict is settled, read back as values. A field that is missing from the parts keeps its old value.
Ask from an untouched form and from the page's blank one, so that no field is the same in both.
-}
takesAll :
    { form : Form.Form () fields values
    , fill : values -> Form.State () -> Form.State ()
    , parts : List (Merge.Part (Form.State ()))
    , before : Form.State ()
    }
    -> values
    -> Result (List (Form.Problem ())) values
takesAll config theirs =
    Check.roundTrip config.form
        (\values _ ->
            Merge.apply Locale.en
                config.parts
                (ConflictResolver.init "conflict")
                { base = Just config.before, yours = config.before, theirs = config.fill values config.before }
        )
        theirs
