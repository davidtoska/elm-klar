module Copy.Membership exposing (changed, changedTitle)

{-| What another person did to a team while its members were being chosen.
-}

import Klar.Locale as Locale exposing (Locale)
import Membership exposing (Change)


changedTitle : Locale -> String
changedTitle l =
    Locale.pick l { en = "Someone else changed this team first", nb = "Noen andre endret dette teamet først" }


{-| `left`: the person's own moves are still to be saved.
-}
changed : Locale -> Bool -> Change -> String
changed l left c =
    let
        part en nb member =
            Locale.pick l { en = en, nb = nb } ++ ": " ++ String.join ", " member ++ "."

        name member =
            if member.isLead then
                member.name ++ Locale.pick l { en = " (lead)", nb = " (leder)" }

            else
                member.name

        parts =
            [ ( c.added, part "Added" "Lagt til", name )
            , ( c.removed, part "Removed" "Fjernet", .name )
            , ( c.leads, part "Now lead" "Nå leder", .name )
            , ( c.notLeads, part "No longer lead" "Ikke lenger leder", .name )
            ]
                |> List.filter (\( people, _, _ ) -> not (List.isEmpty people))
                |> List.map (\( people, say, toText ) -> say (List.map toText people))
    in
    String.join " "
        ((if List.isEmpty parts then
            [ Locale.pick l { en = "The members are the same as before.", nb = "Medlemmene er de samme som før." } ]

          else
            parts
         )
            ++ [ if left then
                    Locale.pick l
                        { en = "Your own moves are still in the lists below, together with theirs. Save again to keep both."
                        , nb = "Dine egne flyttinger er fortsatt i listene under, sammen med deres. Lagre på nytt for å beholde begge deler."
                        }

                 else
                    Locale.pick l
                        { en = "The team already has the members you chose, so there is nothing left to save."
                        , nb = "Teamet har allerede medlemmene du valgte, så det er ikke noe igjen å lagre."
                        }
               ]
        )
