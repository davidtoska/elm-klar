module Klar.Form.Text exposing
    ( awaitingNote
    , awaitingText
    , formatNumber
    , indexOf
    , latestProblem
    , nextAfter
    , requiredText
    , rowLabel
    , rowPrefix
    , sharedServerKeyText
    , slug
    , stillAwaitingText
    , uniqueLocal
    , unknownFieldText
    , unknownFieldsText
    , writtenAmount
    )

{-| The small text and list helpers of the form model: DOM id slugs, row labels
and prefixes, the standard messages and number writing. They depend on nothing
of the form's own types, so `Klar.Form.Core` imports them and nothing here
imports `Core`. Not exposed.
-}

import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Set exposing (Set)


uniqueLocal : String -> Set String -> String
uniqueLocal label used =
    let
        base =
            slug label

        free n =
            let
                candidate =
                    base ++ "-" ++ String.fromInt n
            in
            if Set.member candidate used then
                free (n + 1)

            else
                candidate
    in
    if Set.member base used then
        free 2

    else
        base


{-| The label as the last part of a DOM id: lowercase words joined with `-`
(`Legal name` gives `legal-name`), other characters encoded by `Internal.sanitizeId`.
Two labels may give the same slug; `uniqueLocal` tells their ids apart.
-}
slug : String -> String
slug label =
    let
        parts =
            label
                |> String.toLower
                |> String.words
                |> String.join "-"
                |> Internal.sanitizeId
                |> String.split "-"
                |> List.filter (\part -> part /= "")
    in
    if List.isEmpty parts then
        "field"

    else
        String.join "-" parts


rowPrefix : String -> Int -> String
rowPrefix key id =
    key ++ "-" ++ String.fromInt id


rowLabel : String -> Int -> String -> String
rowLabel item position label =
    item ++ " " ++ String.fromInt (position + 1) ++ ", " ++ label


{-| A number as people write it in the locale, with the decimals it has.
-}
formatNumber : Locale -> Float -> String
formatNumber locale value =
    let
        places =
            case String.split "." (String.fromFloat value) of
                [ _, fraction ] ->
                    Basics.min 6 (String.length fraction)

                _ ->
                    0
    in
    Format.decimal locale places value


latestProblem : Locale -> Maybe Date -> Date -> Maybe String
latestProblem locale latest day =
    case latest of
        Just bound ->
            if Date.compare day bound == GT then
                Just
                    (Locale.pick locale
                        { nb = "Datoen kan ikke være etter " ++ Format.date locale bound
                        , en = "The date cannot be after " ++ Format.date locale bound
                        }
                    )

            else
                Nothing

        Nothing ->
            Nothing


{-| An amount as the form writes it into a quantity's text: English separators,
no grouping and no exponent (`1e21` is written out), shown in the view's
language by `shownQuantity`.
-}
writtenAmount : Float -> String
writtenAmount amount =
    Format.decimalUpTo Locale.en 20 amount
        |> String.replace (Locale.thousandSeparator Locale.en) ""
        |> String.replace "−" "-"


nextAfter : List Int -> Int
nextAfter ids =
    List.maximum ids |> Maybe.map ((+) 1) |> Maybe.withDefault 1


indexOf : a -> List a -> Maybe Int
indexOf wanted list =
    list
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, item ) -> item == wanted)
        |> List.head
        |> Maybe.map Tuple.first


requiredText : Locale -> String
requiredText locale =
    Locale.pick locale { nb = "Må fylles ut", en = "Required" }


{-| The summary's line for a server key two or more fields of one level share
(`Diagnose.sharedServerKeys`): a mistake in the declaration, said where a
developer trying the form sees it.
-}
sharedServerKeyText : Locale -> { serverKey : String, labels : List String } -> String
sharedServerKeyText locale shared =
    let
        names =
            String.join ", " shared.labels
    in
    Locale.pick locale
        { nb = "Feltene " ++ names ++ " har samme servernøkkel «" ++ shared.serverKey ++ "», så en feil serveren gir på den, kan ikke vises ved et felt. Gi hvert felt sin egen Spec.serverKey."
        , en = "The fields " ++ names ++ " have the same server key \"" ++ shared.serverKey ++ "\", so a problem the server gives on it cannot be shown at a field. Give each field its own Spec.serverKey."
        }


{-| In the place of a field whose handle the form or its state does not know: a
mistake in the program, said to the developer who tries the form.
-}
unknownFieldText : Locale -> String -> String -> String
unknownFieldText locale label key =
    Locale.pick locale
        { nb = "Feltet «" ++ label ++ "» (" ++ key ++ ") finnes ikke i dette skjemaet eller tilstanden dets. " ++ oneDeclaration locale
        , en = "The field \"" ++ label ++ "\" (" ++ key ++ ") is not in this form or its state. " ++ oneDeclaration locale
        }


{-| The line under the summary for the fields of the form that its state does not
have. It also covers a group of rows drawn without `Form.addRow`, which otherwise
is only empty.
-}
unknownFieldsText : Locale -> List String -> String
unknownFieldsText locale keys =
    Locale.pick locale
        { nb = "Skjemaets tilstand mangler " ++ String.join ", " keys ++ ". " ++ oneDeclaration locale
        , en = "The state of this form does not have " ++ String.join ", " keys ++ ". " ++ oneDeclaration locale
        }


oneDeclaration : Locale -> String
oneDeclaration locale =
    Locale.pick locale
        { nb = "Feltene, skjemaet i Form.bind og tilstanden må komme fra samme deklarasjon: én konstant, med oversatte tekster i Spec.label."
        , en = "The handles, the form given to Form.bind and the state must come from the same declaration: one constant, with translated texts in Spec.label."
        }


{-| The hint of a field while the server is asked about its value (`Form.awaiting`).
-}
awaitingText : Locale -> String
awaitingText locale =
    Locale.pick locale { nb = "Kontrollerer ...", en = "Checking ..." }


{-| The form's status line while the server is asked about a field's value.
-}
awaitingNote : Locale -> String -> String
awaitingNote locale label =
    Locale.pick locale { nb = "Kontrollerer " ++ label ++ " ...", en = "Checking " ++ label ++ " ..." }


{-| The problem of a field whose answer has not come when the user saves.
-}
stillAwaitingText : Locale -> String
stillAwaitingText locale =
    Locale.pick locale
        { nb = "Kontrolleres fortsatt. Prøv igjen om et øyeblikk."
        , en = "Still being checked. Try again in a moment."
        }
