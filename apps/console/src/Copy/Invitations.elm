module Copy.Invitations exposing
    ( acceptAction
    , acceptIntro
    , acceptTitle
    , acceptedAs
    , addRow
    , askFor
    , back
    , colEmail
    , colExpires
    , colInvitedBy
    , colRole
    , colSent
    , colStatus
    , copyLink
    , copyLinkHint
    , copyLinkTitle
    , createdIntro
    , createdTitle
    , emailLabel
    , emptyAction
    , emptyText
    , emptyTitle
    , filterLabel
    , filterStatus
    , invalidTitle
    , inviteIntro
    , inviteSend
    , invitedOk
    , linkLabel
    , linkLost
    , linksLost
    , listIntro
    , nameLabel
    , passwordHint
    , passwordLabel
    , repeatLabel
    , repeatMismatch
    , resend
    , resendDone
    , resendLimit
    , restored
    , revoke
    , revoked
    , roleLabel
    , rowGroup
    , rowItem
    , searchPlaceholder
    , seatsLeft
    , seatsOver
    , signOutFirst
    , signOutFirstText
    , stateText
    , statusName
    , tableLabel
    , unknownText
    )

{-| The texts of the invitation pages: the list, the invite form and the accept page, in both
languages (COMMON 1.13).
-}

import Copy.Count exposing (counted)
import Klar.Locale as Locale exposing (Locale)


listIntro : Locale -> String
listIntro locale =
    Locale.pick locale { nb = "Hvem som er invitert, og hva som skjedde med invitasjonen.", en = "Who has been invited, and what became of the invitation." }


tableLabel : Locale -> String
tableLabel locale =
    Locale.pick locale { nb = "Invitasjoner", en = "Invitations" }


filterLabel : Locale -> String
filterLabel locale =
    Locale.pick locale { nb = "Filtrer invitasjoner", en = "Filter invitations" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk etter e-post", en = "Search by email" }


colEmail : Locale -> String
colEmail locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


colRole : Locale -> String
colRole locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


colInvitedBy : Locale -> String
colInvitedBy locale =
    Locale.pick locale { nb = "Invitert av", en = "Invited by" }


colSent : Locale -> String
colSent locale =
    Locale.pick locale { nb = "Sendt", en = "Sent" }


colExpires : Locale -> String
colExpires locale =
    Locale.pick locale { nb = "Utløper", en = "Expires" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "pending" ->
            Locale.pick locale { nb = "Venter", en = "Pending" }

        "accepted" ->
            Locale.pick locale { nb = "Godtatt", en = "Accepted" }

        "expired" ->
            Locale.pick locale { nb = "Utløpt", en = "Expired" }

        _ ->
            Locale.pick locale { nb = "Trukket tilbake", en = "Revoked" }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen venter.", en = "Nobody is waiting." }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale { nb = "Det finnes ingen invitasjoner som passer.", en = "There are no invitations that match." }


emptyAction : Locale -> String
emptyAction locale =
    Locale.pick locale { nb = "Inviter medlemmer", en = "Invite members" }


copyLink : Locale -> String
copyLink locale =
    Locale.pick locale { nb = "Kopier lenke", en = "Copy link" }


linkLabel : Locale -> String
linkLabel locale =
    Locale.pick locale { nb = "Invitasjonslenke", en = "Invitation link" }


copyLinkTitle : Locale -> String -> String
copyLinkTitle locale email =
    Locale.pick locale { nb = "Invitasjonslenke til " ++ email, en = "Invitation link for " ++ email }


copyLinkHint : Locale -> String
copyLinkHint locale =
    Locale.pick locale
        { nb = "Lenken finnes bare rett etter at invitasjonen er laget eller sendt på nytt, for serveren lagrer bare et avtrykk av den. Send den selv: det sendes ingen e-post."
        , en = "The link exists only right after the invitation is made or sent again, because the server keeps only a hash of it. Send it yourself: no email is sent."
        }


resend : Locale -> String
resend locale =
    Locale.pick locale { nb = "Send på nytt", en = "Resend" }


resendLimit : Locale -> String
resendLimit locale =
    Locale.pick locale { nb = "Sendt 5 ganger allerede", en = "Already sent 5 times" }


{-| The first press sent the mail, but its answer, the only one with the link, never arrived.
-}
linkLost : Locale -> String
linkLost locale =
    Locale.pick locale
        { nb = "Invitasjonen ble sendt på nytt, men svaret med lenken kom aldri frem, og den vises bare én gang. Send den på nytt hvis du trenger lenken."
        , en = "The invitation was sent again, but the answer with its link never arrived, and it is shown only once. Send it again if you need the link."
        }


{-| The same for new invitations.
-}
linksLost : Locale -> String
linksLost locale =
    Locale.pick locale
        { nb = "Invitasjonene ble sendt, men svaret med lenkene kom aldri frem, og de vises bare én gang. Send en invitasjon på nytt fra listen hvis du trenger lenken."
        , en = "The invitations were sent, but the answer with their links never arrived, and they are shown only once. Send an invitation again from the list if you need its link."
        }


resendDone : Locale -> String -> String
resendDone locale email =
    Locale.pick locale { nb = "Ny lenke laget for " ++ email ++ ".", en = "New link made for " ++ email ++ "." }


revoke : Locale -> String
revoke locale =
    Locale.pick locale { nb = "Trekk tilbake", en = "Revoke" }


revoked : Locale -> String -> String
revoked locale email =
    Locale.pick locale { nb = "Invitasjonen til " ++ email ++ " er trukket tilbake.", en = "The invitation to " ++ email ++ " was revoked." }


restored : Locale -> String
restored locale =
    Locale.pick locale { nb = "Invitasjonen er gjenopprettet.", en = "The invitation was restored." }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Til invitasjonene", en = "To the invitations" }


inviteIntro : Locale -> String
inviteIntro locale =
    Locale.pick locale
        { nb = "Skriv en e-postadresse og en rolle for hver person. Alle eller ingen blir invitert."
        , en = "Give an email address and a role for each person. All are invited or none."
        }


rowGroup : Locale -> String
rowGroup locale =
    Locale.pick locale { nb = "Invitasjoner", en = "Invitations" }


rowItem : Locale -> String
rowItem locale =
    Locale.pick locale { nb = "Invitasjon", en = "Invitation" }


emailLabel : Locale -> String
emailLabel locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


roleLabel : Locale -> String
roleLabel locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


addRow : Locale -> String
addRow locale =
    Locale.pick locale { nb = "Legg til en person", en = "Add a person" }


inviteSend : Locale -> String
inviteSend locale =
    Locale.pick locale { nb = "Send invitasjoner", en = "Send invitations" }


seatsLeft : Locale -> Int -> String -> String
seatsLeft locale n price =
    Locale.pick locale
        { nb = counted locale n "ledig plass i planen" "ledige plasser i planen" ++ ". En ekstra plass koster " ++ price ++ "."
        , en = counted locale n "seat left on the plan" "seats left on the plan" ++ ". An extra seat costs " ++ price ++ "."
        }


seatsOver : Locale -> Int -> String -> String
seatsOver locale n price =
    Locale.pick locale
        { nb = "Planen mangler " ++ counted locale (abs n) "plass" "plasser" ++ ". En ekstra plass koster " ++ price ++ "."
        , en = "The plan is " ++ counted locale (abs n) "seat short" "seats short" ++ ". An extra seat costs " ++ price ++ "."
        }


invitedOk : Locale -> Int -> String
invitedOk locale n =
    Locale.pick locale
        { nb = counted locale n "invitasjon er opprettet" "invitasjoner er opprettet" ++ "."
        , en = counted locale n "invitation was created" "invitations were created" ++ "."
        }


createdTitle : Locale -> String
createdTitle locale =
    Locale.pick locale { nb = "Invitasjonene er opprettet", en = "The invitations were created" }


createdIntro : Locale -> String
createdIntro locale =
    Locale.pick locale { nb = "Hver person har en lenke. Kopier dem før du forlater siden.", en = "Each person has a link. Copy them before you leave the page." }


acceptTitle : Locale -> String
acceptTitle locale =
    Locale.pick locale { nb = "Godta invitasjonen", en = "Accept the invitation" }


acceptIntro : Locale -> String -> String -> String -> String
acceptIntro locale tenant role inviter =
    Locale.pick locale
        { nb = inviter ++ " har invitert deg til " ++ tenant ++ " som " ++ role ++ "."
        , en = inviter ++ " invited you to " ++ tenant ++ " as " ++ role ++ "."
        }


acceptedAs : Locale -> String -> String
acceptedAs locale email =
    Locale.pick locale { nb = "Du blir med som " ++ email ++ ".", en = "You join as " ++ email ++ "." }


nameLabel : Locale -> String
nameLabel locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


passwordLabel : Locale -> String
passwordLabel locale =
    Locale.pick locale { nb = "Passord", en = "Password" }


passwordHint : Locale -> String
passwordHint locale =
    Locale.pick locale { nb = "Minst 10 tegn.", en = "At least 10 characters." }


repeatLabel : Locale -> String
repeatLabel locale =
    Locale.pick locale { nb = "Gjenta passordet", en = "Repeat the password" }


repeatMismatch : Locale -> String
repeatMismatch locale =
    Locale.pick locale { nb = "Passordene er ikke like.", en = "The passwords do not match." }


acceptAction : Locale -> String
acceptAction locale =
    Locale.pick locale { nb = "Opprett konto og logg inn", en = "Create account and sign in" }


invalidTitle : Locale -> String -> String
invalidTitle locale state =
    case state of
        "expired" ->
            Locale.pick locale { nb = "Invitasjonen har utløpt", en = "This invitation has expired" }

        "revoked" ->
            Locale.pick locale { nb = "Invitasjonen er trukket tilbake", en = "This invitation was withdrawn" }

        "accepted" ->
            Locale.pick locale { nb = "Invitasjonen er allerede brukt", en = "This invitation has already been used" }

        _ ->
            Locale.pick locale { nb = "Lenken er ikke gyldig", en = "This link is not valid" }


stateText : Locale -> String -> String
stateText locale state =
    case state of
        "accepted" ->
            Locale.pick locale { nb = "Logg inn med kontoen som ble laget da invitasjonen ble godtatt.", en = "Sign in with the account made when the invitation was accepted." }

        _ ->
            Locale.pick locale { nb = "Invitasjonen kan ikke brukes lenger.", en = "The invitation can no longer be used." }


askFor : Locale -> String -> String
askFor locale inviter =
    Locale.pick locale { nb = "Be " ++ inviter ++ " om en ny invitasjon.", en = "Ask " ++ inviter ++ " for a new invitation." }


unknownText : Locale -> String
unknownText locale =
    Locale.pick locale { nb = "Sjekk at du har kopiert hele lenken.", en = "Check that you copied the whole link." }


signOutFirst : Locale -> String
signOutFirst locale =
    Locale.pick locale { nb = "Logg ut først", en = "Sign out first" }


signOutFirstText : Locale -> String
signOutFirstText locale =
    Locale.pick locale { nb = "Du er logget inn. Logg ut for å godta en invitasjon.", en = "You are signed in. Sign out to accept an invitation." }
