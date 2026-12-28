module Copy.Failure exposing (accessChanged, draftSaved, required, unanswered)

{-| What the client itself says when a request got no answer from the server, and the few other
notices no server message covers. Every other refusal comes from the server in the reader's
language.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


{-| A failure without words of the server's. A change may have been saved although no answer came.
-}
unanswered : Locale -> Remote.Problem -> String
unanswered locale problem =
    let
        kind =
            Remote.kind problem
    in
    if kind == Remote.timeout then
        pick locale "The reply timed out. A submitted command may already have committed. Check its outcome." "Svaret kom ikke i tide. Det du sendte, kan likevel være lagret. Kontroller resultatet."

    else if kind == Remote.network then
        pick locale "The connection was interrupted. A submitted command may already have committed. Check its outcome." "Forbindelsen ble brutt. Det du sendte, kan likevel være lagret. Kontroller resultatet."

    else if kind == Remote.unknown then
        pick locale "The server reply could not be read. Reconcile a submitted command before repeating it." "Svaret fra serveren kunne ikke leses. Kontroller resultatet før du sender det samme igjen."

    else
        pick locale "The server could not complete this request." "Serveren klarte ikke å fullføre forespørselen."


draftSaved : Locale -> String
draftSaved locale =
    pick locale "Draft saved. The business action has not been submitted." "Utkastet er lagret. Handlingen er ikke sendt inn."


required : Locale -> String -> String
required locale label =
    pick locale (label ++ " is required.") (label ++ " må fylles ut.")


accessChanged : Locale -> String
accessChanged locale =
    pick locale "Your workspace permissions changed. Sign in again to use your current access." "Rettighetene dine er endret. Logg inn på nytt for å bruke tilgangen du har nå."
