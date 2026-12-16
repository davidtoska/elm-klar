module Flag.Fields exposing (fields, fieldsWith)

{-| The ten fields a flag rule may talk about, each restricted to the operators the server's
translator handles (section 5 F1). They have no rows: the tenants are on the server, so the fields only
say what a rule is made of. `Rule.describe` reads a rule with them; the editor of S14 offers them.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Operator(..))


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


choiceOps : List Operator
choiceOps =
    [ Is, IsNot, IsAnyOf, IsNoneOf ]


numberOps : List Operator
numberOps =
    [ Is, IsNot, LessThan, LessOrEqual, GreaterThan, GreaterOrEqual, Between ]


choices : List ( String, String ) -> List Rule.Choice
choices =
    List.map (\( value, label ) -> { value = value, label = label })


fields : Locale -> List (Rule.Field ())
fields locale =
    fieldsWith locale []


{-| The fields with the tenant tags the server knows (`GET /api/tenants/tags`) as the choices of "Tag".
The industries are the twelve of the seed.
-}
fieldsWith : Locale -> List String -> List (Rule.Field ())
fieldsWith locale tags =
    [ Rule.bareField "plan"
        (pick locale "Plan" "Plan")
        (Rule.choiceKind (choices [ ( "free", "Free" ), ( "starter", "Starter" ), ( "growth", "Growth" ), ( "scale", "Scale" ), ( "enterprise", "Enterprise" ) ]))
        |> Rule.withOperators choiceOps
    , Rule.bareField "country"
        (pick locale "Land" "Country")
        (Rule.choiceKind
            (choices
                [ ( "NO", pick locale "Norge" "Norway" )
                , ( "SE", pick locale "Sverige" "Sweden" )
                , ( "DK", pick locale "Danmark" "Denmark" )
                , ( "FI", pick locale "Finland" "Finland" )
                , ( "DE", pick locale "Tyskland" "Germany" )
                , ( "GB", pick locale "Storbritannia" "United Kingdom" )
                , ( "NL", pick locale "Nederland" "Netherlands" )
                , ( "US", "USA" )
                ]
            )
        )
        |> Rule.withOperators choiceOps
    , Rule.bareField "region" (pick locale "Region" "Region") (Rule.choiceKind (choices [ ( "eu", "EU" ), ( "us", "US" ) ]))
        |> Rule.withOperators choiceOps
    , Rule.bareField "status"
        (pick locale "Status" "Status")
        (Rule.choiceKind
            (choices
                [ ( "trial", pick locale "Prøve" "Trial" )
                , ( "active", pick locale "Aktiv" "Active" )
                , ( "suspended", pick locale "Suspendert" "Suspended" )
                , ( "cancelled", pick locale "Avsluttet" "Cancelled" )
                , ( "pendingDeletion", pick locale "Slettes snart" "Pending deletion" )
                ]
            )
        )
        |> Rule.withOperators choiceOps
    , Rule.bareField "industry" (pick locale "Bransje" "Industry") (Rule.choiceKind (List.map (\i -> { value = i, label = i }) industries))
        |> Rule.withOperators choiceOps
    , Rule.bareField "tag" (pick locale "Merke" "Tag") (Rule.choiceKind (List.map (\t -> { value = t, label = t }) tags))
        |> Rule.withOperators choiceOps
    , Rule.bareField "seats" (pick locale "Plasser" "Seats") Rule.numberKind
        |> Rule.withOperators numberOps
    , Rule.bareField "mrrNok" (pick locale "MRR (NOK)" "MRR (NOK)") Rule.numberKind
        |> Rule.withOperators numberOps
    , Rule.bareField "createdOn" (pick locale "Opprettet" "Created") Rule.dateKind
        |> Rule.withOperators [ Before, After, OnOrBefore, OnOrAfter, InLastDays, MoreThanDaysAgo ]
    , Rule.bareField "slug" (pick locale "Kortnavn" "Short name") Rule.textKind
        |> Rule.withOperators [ Is, StartsWith, Contains ]
    ]


industries : List String
industries =
    [ "Education", "Energy", "Finance", "Healthcare", "Logistics", "Manufacturing", "Media", "Public sector", "Retail", "Seafood", "Software", "Travel" ]
