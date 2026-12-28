module Copy.Live exposing
    ( bell
    , bellCount
    , body
    , liveOff
    , liveOn
    , moreWord
    , notChanged
    , title
    )

{-| The words of the Live mark and the notification bell. A notification arrives as a kind
(a code) with params; the sentence is written here, in the language of the screen.
-}

import Copy.Leave as Leave
import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


p : String -> String -> Locale -> String
p nb en locale =
    Locale.pick locale { nb = nb, en = en }


bell : Locale -> String
bell =
    p "Varsler" "Notifications"


{-| The description of the bell: the count in words.
-}
bellCount : Locale -> Int -> String
bellCount locale n =
    if n == 1 then
        p "1 ulest varsel" "1 unread notification" locale

    else
        p (String.fromInt n ++ " uleste varsler") (String.fromInt n ++ " unread notifications") locale


liveOn : Locale -> String
liveOn =
    p "Live" "Live"


liveOff : Locale -> String
liveOff =
    p "Live er satt på pause" "Live updates are paused"


moreWord : Locale -> String
moreWord =
    p "Vis flere" "Show more"


{-| The title of a mark that failed. When its answer was `lost`, it may have gone through.
-}
notChanged : Locale -> Bool -> String
notChanged locale lost =
    if lost then
        p "Det er ikke sikkert at varslene ble endret" "It is not certain that the notifications were changed" locale

    else
        p "Varslene ble ikke endret" "The notifications were not changed" locale


param : String -> Dict String String -> String
param name params =
    Dict.get name params |> Maybe.withDefault ""


title : Locale -> String -> Dict String String -> String
title locale kind params =
    case kind of
        "leave.waiting" ->
            p "Søknad venter på deg" "A request is waiting for you" locale

        "leave.approved" ->
            p "Fraværet er godkjent" "Your leave is approved" locale

        "leave.rejected" ->
            p "Fraværet er avslått" "Your leave is rejected" locale

        "leave.comment" ->
            p "Ny kommentar på en søknad" "New comment on a request" locale

        "leave.escalated" ->
            p "Søknad sendt videre til deg" "A request was passed on to you" locale

        "leave.registered" ->
            p "Fravær er registrert for deg" "An absence was registered for you" locale

        "leave.returned" ->
            p "Fraværet ditt er avsluttet" "Your absence was closed" locale

        "sick.plan" ->
            p ("Lag oppfølgingsplan for " ++ param "name" params) ("Make a follow-up plan for " ++ param "name" params) locale

        "sick.meeting" ->
            p ("Hold dialogmøte med " ++ param "name" params) ("Hold a dialogue meeting with " ++ param "name" params) locale

        "proposal.waiting" ->
            p "Et forslag venter på deg" "A proposal is waiting for you" locale

        "proposal.approved" ->
            p "Forslaget ditt er godkjent" "Your proposal is approved" locale

        "proposal.rejected" ->
            p "Forslaget ditt er avslått" "Your proposal is rejected" locale

        "merit.waiting" ->
            p "Et lønnsoppgjør venter på deg" "A pay round is waiting for you" locale

        "merit.approved" ->
            p "Lønnsoppgjøret er godkjent" "The pay round is approved" locale

        "merit.rejected" ->
            p "Lønnsoppgjøret er avslått" "The pay round is rejected" locale

        "bank.waiting" ->
            p "En bankkonto venter på godkjenning" "A bank account is waiting for approval" locale

        "bank.approved" ->
            p "Den nye bankkontoen din er i bruk" "Your new bank account is in use" locale

        "bank.rejected" ->
            p "Den nye bankkontoen din er avslått" "Your new bank account was rejected" locale

        "probation.ends" ->
            p ("Prøvetiden til " ++ param "name" params ++ " går ut") ("The probation of " ++ param "name" params ++ " ends") locale

        "document.added" ->
            p "Et nytt dokument til deg" "A new document for you" locale

        "document.expires" ->
            p (param "title" params ++ " utløper snart") (param "title" params ++ " expires soon") locale

        "work.anniversary" ->
            p (param "years" params ++ " år i selskapet") (param "years" params ++ " years with the company") locale

        _ ->
            kind


body : Locale -> String -> Dict String String -> String
body locale kind params =
    let
        what =
            Leave.kindName locale (param "type" params)
                ++ ", "
                ++ Leave.date locale (param "startDate" params)

        by =
            param "by" params

        decided =
            p (param "name" params ++ ", av " ++ by) (param "name" params ++ ", by " ++ by) locale
                ++ (if param "reason" params == "" then
                        ""

                    else
                        ": " ++ param "reason" params
                   )
    in
    case kind of
        "leave.waiting" ->
            p (by ++ ": " ++ what) (by ++ ": " ++ what) locale

        "leave.approved" ->
            p (what ++ ", av " ++ by) (what ++ ", by " ++ by) locale

        "leave.rejected" ->
            p (what ++ ", av " ++ by) (what ++ ", by " ++ by) locale

        "leave.comment" ->
            p (by ++ " skrev om " ++ what) (by ++ " wrote about " ++ what) locale

        "leave.escalated" ->
            what

        "leave.registered" ->
            p (what ++ ", av " ++ by) (what ++ ", by " ++ by) locale

        "leave.returned" ->
            p ("Siste dag " ++ Leave.date locale (param "date" params) ++ ", av " ++ by) ("Last day " ++ Leave.date locale (param "date" params) ++ ", by " ++ by) locale

        "sick.plan" ->
            p ("Frist " ++ Leave.date locale (param "date" params)) ("Due " ++ Leave.date locale (param "date" params)) locale

        "sick.meeting" ->
            p ("Frist " ++ Leave.date locale (param "date" params)) ("Due " ++ Leave.date locale (param "date" params)) locale

        "proposal.waiting" ->
            p (param "name" params ++ ", foreslått av " ++ by) (param "name" params ++ ", proposed by " ++ by) locale

        "bank.waiting" ->
            param "name" params

        "merit.waiting" ->
            decided

        "merit.approved" ->
            decided

        "merit.rejected" ->
            decided

        "proposal.approved" ->
            decided

        "proposal.rejected" ->
            decided

        "bank.approved" ->
            decided

        "bank.rejected" ->
            decided

        "probation.ends" ->
            Leave.date locale (param "date" params)

        "document.added" ->
            param "title" params

        "document.expires" ->
            param "name" params ++ ", " ++ Leave.date locale (param "date" params)

        "work.anniversary" ->
            p "Gratulerer med dagen!" "Congratulations!" locale

        _ ->
            ""
