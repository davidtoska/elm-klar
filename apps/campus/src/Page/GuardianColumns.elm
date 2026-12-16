module Page.GuardianColumns exposing (columns)

{-| The columns of a student's guardians table (name, relation, contact, primary). Moved out of
`Page.Student` to keep that module under the size limit.
-}

import Api.People exposing (GuardianRef)
import Copy
import Copy.People as People
import Klar.Locale as Locale exposing (Locale)
import Klar.Table as Table


columns : Locale -> List (Table.Column GuardianRef msg)
columns locale =
    [ Table.text (Table.columnId "name") (People.name locale) .name [ Table.minWidth 200 ]
    , Table.text (Table.columnId "relation") (Locale.pick locale { nb = "Relasjon", en = "Relation" }) (\g -> relationName locale g.relation) [ Table.width 120 ]
    , Table.text (Table.columnId "email") (People.email locale) .email [ Table.minWidth 220 ]
    , Table.text (Table.columnId "phone") (People.phone locale) .phone [ Table.width 140 ]
    , Table.text (Table.columnId "primary") (People.primaryGuardian locale) (\g -> primaryText locale g) [ Table.width 140 ]
    ]


primaryText : Locale -> GuardianRef -> String
primaryText locale g =
    if g.isPrimary then
        People.primaryGuardian locale

    else
        ""


relationName : Locale -> String -> String
relationName locale relation =
    case relation of
        "mother" ->
            Locale.pick locale { nb = "Mor", en = "Mother" }

        "father" ->
            Locale.pick locale { nb = "Far", en = "Father" }

        "guardian" ->
            Copy.guardian locale

        _ ->
            Locale.pick locale { nb = "Annen", en = "Other" }
