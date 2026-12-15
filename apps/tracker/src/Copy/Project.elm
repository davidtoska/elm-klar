module Copy.Project exposing
    ( active
    , archived
    , done
    , editProject
    , issues
    , keyHint
    , lead
    , members
    , newProject
    , noLabels
    , noLead
    , noMembers
    , noProjects
    , projectSection
    , projectSectionHint
    , projectsHint
    , workflow
    )

{-| The texts of the projects screens, both languages. The words of the frame (the menu entry
"Projects") stay in `Copy`.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


projectsHint : Locale -> String
projectsHint l =
    pick l "Every project of the workspace with its open work." "Alle prosjekter i arbeidsområdet med åpent arbeid."


newProject : Locale -> String
newProject l =
    pick l "New project" "Nytt prosjekt"


editProject : Locale -> String
editProject l =
    pick l "Edit project" "Rediger prosjekt"


projectSection : Locale -> String
projectSection l =
    pick l "Project" "Prosjekt"


projectSectionHint : Locale -> String
projectSectionHint l =
    pick l "The key starts every issue number, for example WEB-12. It cannot be changed later." "Nøkkelen starter hvert saksnummer, for eksempel WEB-12. Den kan ikke endres senere."


keyHint : Locale -> String
keyHint l =
    pick l "2 to 6 capital letters or digits" "2 til 6 store bokstaver eller sifre"


lead : Locale -> String
lead l =
    pick l "Lead" "Leder"


noLead : Locale -> String
noLead l =
    pick l "No lead" "Ingen leder"


issues : Locale -> String
issues l =
    pick l "Issues" "Saker"


done : Locale -> String
done l =
    pick l "Done" "Ferdig"


archived : Locale -> String
archived l =
    pick l "Archived" "Arkivert"


active : Locale -> String
active l =
    pick l "Active" "Aktiv"


noProjects : Locale -> String
noProjects l =
    pick l "No projects yet." "Ingen prosjekter ennå."


workflow : Locale -> String
workflow l =
    pick l "Workflow" "Arbeidsflyt"


members : Locale -> String
members l =
    pick l "Members" "Medlemmer"


noMembers : Locale -> String
noMembers l =
    pick l "No members." "Ingen medlemmer."


noLabels : Locale -> String
noLabels l =
    pick l "No labels." "Ingen etiketter."
