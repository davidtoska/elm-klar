module SharedViews exposing (deploys, incidents, logs)

{-| The saved views everybody has, two for each list. They are locked and never stored: the server keeps only the key of the
one that a person makes the default. So a key never changes, and the name follows the language.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Page.ListViews as ListViews


type alias Text =
    { en : String, nb : String }


incidents : ListViews.Source
incidents =
    { list = "incidents"
    , builtIn =
        \l ->
            [ shared l
                "shared-open"
                { en = "Open incidents", nb = "Åpne hendelser" }
                { en = "Not resolved yet.", nb = "Ikke løst ennå." }
                [ Rule.isAnyOf "status" [ "triggered", "acknowledged", "mitigated" ] ]
            , shared l
                "shared-severe"
                { en = "Severe (SEV1-2)", nb = "Alvorlige (SEV1-2)" }
                { en = "The incidents that wake people.", nb = "Hendelsene som vekker folk." }
                [ Rule.isAnyOf "severity" [ "sev1", "sev2" ] ]
            ]
    }


logs : ListViews.Source
logs =
    { list = "logs"
    , builtIn =
        \l ->
            [ shared l
                "shared-errors"
                { en = "Errors and fatal", nb = "Feil og fatale" }
                { en = "Levels error and fatal.", nb = "Nivåene error og fatal." }
                [ Rule.isAnyOf "level" [ "error", "fatal" ] ]
            , shared l
                "shared-payments"
                { en = "Payments warnings", nb = "Advarsler fra payments" }
                { en = "Warnings and worse from payments.", nb = "Advarsler og verre fra payments." }
                [ Rule.is "service" "payments", Rule.isAnyOf "level" [ "warn", "error", "fatal" ] ]
            ]
    }


deploys : ListViews.Source
deploys =
    { list = "deploys"
    , builtIn =
        \l ->
            [ shared l
                "shared-rolled-back"
                { en = "Rolled back", nb = "Rullet tilbake" }
                { en = "Deploys that were reverted.", nb = "Utrullinger som ble trukket tilbake." }
                [ Rule.is "status" "rolled_back" ]
            , shared l
                "shared-payments"
                { en = "Payments deploys", nb = "Utrullinger av payments" }
                { en = "Everything shipped to payments.", nb = "Alt som er rullet ut til payments." }
                [ Rule.is "service" "payments" ]
            ]
    }


shared : Locale -> String -> Text -> Text -> List Rule -> SavedView
shared l key name note rules =
    SavedViews.savedView (Locale.pick l name) (Rule.allOf rules)
        |> SavedViews.withKey key
        |> SavedViews.withNote (Locale.pick l note)
        |> SavedViews.asShared
        |> SavedViews.asLocked
