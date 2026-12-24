module Ui.Document exposing (categories, categoryLabel, details, expiryBadge)

{-| What the document screens share: the category names, the expiry and visibility marks and
the second line of a document in a list.
-}

import Api.Document exposing (Document)
import Context exposing (Context)
import Copy.Leave as L
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Ui


categories : List String
categories =
    [ "contract", "certificate", "identity", "medical", "policy", "other" ]


categoryLabel : Locale -> String -> String
categoryLabel locale code =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case code of
        "contract" ->
            pick "Arbeidsavtale" "Contract"

        "certificate" ->
            pick "Kursbevis" "Certificate"

        "identity" ->
            pick "Legitimasjon" "Identity"

        "medical" ->
            pick "Sykmelding eller legeerklæring" "Medical"

        "policy" ->
            pick "Retningslinje" "Policy"

        _ ->
            pick "Annet" "Other"


expiryBadge : Context -> Document -> List (Html msg)
expiryBadge ctx document =
    case document.expiry of
        "expired" ->
            [ Badge.status Theme.Danger (Ui.pick ctx "Utløpt" "Expired") ]

        "soon" ->
            [ Badge.status Theme.Warning (Ui.pick ctx "Utløper snart" "Expires soon") ]

        _ ->
            []


{-| The line under a document's title, the most urgent first: a phone cuts the end.
-}
details : Context -> Document -> String
details ctx document =
    let
        lang =
            Ui.lang ctx

        date =
            L.date lang document.expiresOn

        only condition text =
            if condition then
                [ text ]

            else
                []
    in
    only (document.expiry == "expired") (Ui.pick ctx "Utløpt " "Expired " ++ date)
        ++ only (document.expiry == "soon") (Ui.pick ctx "Utløper snart, " "Expires soon, " ++ date)
        ++ only (document.expiry == "later") (Ui.pick ctx "Utløper " "Expires " ++ date)
        ++ only (not document.forEmployee) (Ui.pick ctx "Bare HR" "HR only")
        ++ [ categoryLabel lang document.category
           , Format.bytes lang document.size
           , Ui.pick ctx "lastet opp " "uploaded " ++ Settings.dateTime ctx.settings document.uploadedAt
           ]
        |> String.join " · "
