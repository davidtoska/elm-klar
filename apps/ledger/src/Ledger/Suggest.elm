module Ledger.Suggest exposing (afterRemoval, move, nth, parts, partsWithAdvance, retarget)

{-| The pure parts of the reconciliation workbench: which line is selected after a key or an
action, and which parts a suggestion sends. Nothing here knows a request or a view.
-}

import Api.Reconcile exposing (Part(..), Suggestion)
import Klar.Money as Money


{-| The line to select once `removed` has left the list: the one that followed it, or the one
before it when it was last, or nothing when the list is empty.
-}
afterRemoval : Int -> List Int -> Maybe Int
afterRemoval removed ids =
    case List.partition (\id -> id == removed) ids of
        ( [], _ ) ->
            List.head ids

        _ ->
            let
                before =
                    ids |> List.take (indexOf removed ids)

                after =
                    ids |> List.drop (indexOf removed ids + 1)
            in
            case after of
                next :: _ ->
                    Just next

                [] ->
                    List.reverse before |> List.head


indexOf : Int -> List Int -> Int
indexOf target ids =
    ids
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, id ) -> id == target)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0


{-| `j` and `k`: one line down or up, staying inside the list; with no line selected, the first.
-}
move : Int -> List Int -> Maybe Int -> Maybe Int
move step ids selected =
    case selected of
        Nothing ->
            List.head ids

        Just current ->
            let
                at =
                    indexOf current ids + step |> clamp 0 (List.length ids - 1)
            in
            ids |> List.drop at |> List.head


{-| The suggestion a key picks: `m` is the first, `1`-`5` the nth (counted from 1); only one
that can be accepted as it stands.
-}
nth : Int -> List Suggestion -> Maybe Suggestion
nth n suggestions =
    suggestions
        |> List.drop (n - 1)
        |> List.head
        |> Maybe.andThen
            (\s ->
                if s.acceptable then
                    Just s

                else
                    Nothing
            )


{-| What accepting a suggestion sends: a payment per invoice, or the link to the entry that is
already in the ledger (which posts nothing). `lineMinor` is the line's amount.
-}
parts : Int -> Suggestion -> List Part
parts lineMinor suggestion =
    case suggestion.kind of
        "existing" ->
            [ Link suggestion.entryId lineMinor ]

        "transfer" ->
            [ Transfer suggestion.otherLineId lineMinor ]

        "bill" ->
            [ PayBill suggestion.billId lineMinor ]

        "vat" ->
            [ ToAccount { code = suggestion.otherAccount, vat = "", memo = suggestion.entryMemo, rule = 0 } lineMinor ]

        "rule" ->
            [ ToAccount { code = suggestion.accountCode, vat = suggestion.vatCode, memo = suggestion.entryMemo, rule = suggestion.ruleId } lineMinor ]

        _ ->
            if suggestion.impliedRatePpm > 0 then
                -- A foreign invoice paid in NOK: the part is what arrived, the server settles the invoice.
                List.map (\inv -> Pay inv.id lineMinor) suggestion.invoices

            else
                List.map (\inv -> Pay inv.id (Money.toMinor inv.apply)) suggestion.invoices


{-| Keep the selection when its line is still in the list, else take the first.
-}
retarget : List Int -> Maybe Int -> Maybe Int
retarget ids selected =
    case selected of
        Just id ->
            if List.member id ids then
                selected

            else
                List.head ids

        Nothing ->
            List.head ids


{-| An overpayment: the invoices are settled and the rest of the line is a customer advance.
-}
partsWithAdvance : Int -> Suggestion -> List Part
partsWithAdvance lineMinor suggestion =
    parts lineMinor suggestion ++ [ Advance 0 (Money.toMinor suggestion.difference) ]
