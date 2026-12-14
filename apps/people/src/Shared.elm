module Shared exposing
    ( Context
    , Writes
    , can
    , expired
    , formatAmount
    , keyFor
    , lang
    , noWrites
    , pick
    , retryBody
    , settle
    , settleWrite
    , statusTone
    , submissionError
    , t
    )

{-| What every page module needs from the application: the session, the settings,
the texts, the failure mapping and the Idempotency-Key discipline of writes.
-}

import Api exposing (Failure, Me)
import Browser.Navigation as Nav
import Copy
import Dict
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias Context =
    { key : Nav.Key
    , settings : Settings
    , me : Me
    , nonce : String
    }


lang : Context -> Locale
lang ctx =
    Settings.locale ctx.settings


t : Context -> Copy.Key -> String
t ctx =
    Copy.text (lang ctx)


{-| A text of the newer screens, written beside its use: Norwegian first, then English.
-}
pick : Context -> String -> String -> String
pick ctx nb en =
    Locale.pick (lang ctx) { nb = nb, en = en }


can : Context -> String -> Bool
can ctx permission =
    List.member permission ctx.me.permissions


settle : Remote a -> Result Failure a -> Remote a
settle old result =
    Remote.settle old (Result.mapError Api.failureProblem result)


{-| A 401 on any request means the session ended.
-}
expired : Result Failure a -> Bool
expired result =
    case result of
        Err failure ->
            failure.status == 401

        Ok _ ->
            False



-- Idempotency keys


{-| The writes of one page: a counter for new keys, and the key of a request that
failed in transit, so that the retry of the same body is the same write.
-}
type alias Writes =
    { counter : Int, pending : Maybe ( String, String ) }


noWrites : Writes
noWrites =
    { counter = 0, pending = Nothing }


{-| The key for a write with this body. A request that failed with no answer
(network, timeout, 5xx) keeps its key, so the server can recognise the repeat.
-}
keyFor : Context -> String -> E.Value -> Writes -> ( String, Writes )
keyFor ctx scope body writes =
    let
        encoded =
            E.encode 0 body
    in
    case writes.pending of
        Just ( key, previous ) ->
            if previous == encoded then
                ( key, writes )

            else
                fresh ctx scope encoded writes

        Nothing ->
            fresh ctx scope encoded writes


fresh : Context -> String -> String -> Writes -> ( String, Writes )
fresh ctx scope encoded writes =
    let
        key =
            ctx.nonce ++ "-" ++ scope ++ "-" ++ String.fromInt writes.counter
    in
    ( key, { counter = writes.counter + 1, pending = Just ( key, encoded ) } )


{-| After a reply: an answer from the server settles the key; no answer keeps it.
-}
settleWrite : Result Failure a -> Writes -> Writes
settleWrite result writes =
    case result of
        Ok _ ->
            { writes | pending = Nothing }

        Err failure ->
            if failure.status == 0 || failure.status >= 500 then
                writes

            else
                { writes | pending = Nothing }


{-| True when the failure left the key of the request in place.
-}
retryBody : Writes -> Bool
retryBody writes =
    writes.pending /= Nothing



-- Failures and forms


{-| The server answer as the form's submission outcome: per-field messages (422),
a conflict (409) and everything else as a status problem.
-}
submissionError : Failure -> Submission.Error
submissionError failure =
    if failure.status == 422 || failure.status == 400 then
        if Dict.isEmpty failure.fields then
            Submission.Rejected [ { field = "", message = failure.message } ]

        else
            Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, message ) -> { field = field, message = message }))

    else
        Submission.Failed (Api.failureProblem failure)


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "active" ->
            Theme.Success

        "approved" ->
            Theme.Success

        "submitted" ->
            Theme.Success

        "on_leave" ->
            Theme.Warning

        "pending" ->
            Theme.Warning

        "draft" ->
            Theme.Warning

        "rejected" ->
            Theme.Danger

        _ ->
            Theme.Neutral


formatAmount : Locale -> Int -> String
formatAmount locale amount =
    let
        separator =
            Locale.thousandSeparator locale

        digits =
            String.fromInt amount |> String.toList |> List.reverse
    in
    digits
        |> List.indexedMap
            (\i c ->
                if i > 0 && modBy 3 i == 0 then
                    String.toList separator ++ [ c ]

                else
                    [ c ]
            )
        |> List.concat
        |> List.reverse
        |> String.fromList
