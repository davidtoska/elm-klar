module Klar.DateRangePicker.Types exposing (..)

{-| The internal state, the plain data of the messages, and the pure functions that
read and change the two fields of `Klar.DateRangePicker`. Not exposed.
-}

import Klar.Calendar as Calendar
import Klar.Calendar.Parse as Parse exposing (Bounds, Problem(..), Reading)
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)


type alias Inner =
    { id : String
    , from : Maybe Date
    , to : Maybe Date
    , fromDraft : Maybe String
    , toDraft : Maybe String
    , fromProblem : Maybe Problem
    , toProblem : Maybe Problem
    , rangeProblem : Maybe Problem
    , open : Bool
    , calendar : Calendar.State

    -- The quick choice the arrow keys moved the focus to in the open popup, by
    -- index: it is the one tab stop of the group.
    , presetFocus : Maybe Int

    -- Both fields as they were before the user started typing, for `Escape`
    -- in a field; `Nothing` when there is no typing to undo.
    , undo : Maybe Snapshot

    -- The texts of accepted dates that `setLimits` refused: a side that still
    -- holds its text holds nobody's typing (see `isRefused`).
    , refused : { from : Maybe String, to : Maybe String }
    }


type alias Snapshot =
    { from : Maybe Date
    , to : Maybe Date
    , fromDraft : Maybe String
    , toDraft : Maybe String
    , fromProblem : Maybe Problem
    , toProblem : Maybe Problem
    , rangeProblem : Maybe Problem
    }


snapshotOf : Inner -> Snapshot
snapshotOf s =
    { from = s.from
    , to = s.to
    , fromDraft = s.fromDraft
    , toDraft = s.toDraft
    , fromProblem = s.fromProblem
    , toProblem = s.toProblem
    , rangeProblem = s.rangeProblem
    }


nothingRefused : { from : Maybe String, to : Maybe String }
nothingRefused =
    { from = Nothing, to = Nothing }


{-| Does the side show an accepted date that the limits refused, as it was then?
-}
isRefused : Side -> Inner -> Bool
isRefused side s =
    case side of
        FromSide ->
            s.fromDraft /= Nothing && s.fromDraft == s.refused.from

        ToSide ->
            s.toDraft /= Nothing && s.toDraft == s.refused.to


{-| Forgets the fields before the typing, and what the limits refused, once there is
no text left.
-}
settle : Inner -> Inner
settle s =
    if s.fromDraft == Nothing && s.toDraft == Nothing then
        { s | undo = Nothing, refused = nothingRefused }

    else
        s


type Side
    = FromSide
    | ToSide


{-| What the view knows about the limits when it sends a message: plain data,
the same idea as the bounds of `Klar.Calendar`.
-}
type alias Limits =
    { bounds : Bounds
    , maxDays : Maybe Int
    }


{-| The texts of the two inputs, read in the view with the rules of the field.
-}
type alias Readings =
    { from : Reading
    , to : Reading
    }


draftOf : Side -> Inner -> Maybe String
draftOf side s =
    case side of
        FromSide ->
            s.fromDraft

        ToSide ->
            s.toDraft


problemOf : Side -> Inner -> Maybe Problem
problemOf side s =
    case side of
        FromSide ->
            s.fromProblem

        ToSide ->
            s.toProblem


dateOf : Side -> Inner -> Maybe Date
dateOf side s =
    case side of
        FromSide ->
            s.from

        ToSide ->
            s.to


readingOf : Side -> Readings -> Reading
readingOf side readings =
    case side of
        FromSide ->
            readings.from

        ToSide ->
            readings.to


{-| The text of a field while the user types. The two accepted dates are the ones of
before until the text is read, so what is wrong between them (`rangeProblem`) stays too:
without it the period turned around would be the value of the field.
-}
setDraft : Side -> String -> Inner -> Inner
setDraft side typed s =
    case side of
        FromSide ->
            { s | fromDraft = Just typed, fromProblem = Nothing }

        ToSide ->
            { s | toDraft = Just typed, toProblem = Nothing }


{-| A date that the limits no longer allow: its text stays in its input, with
the problem, and the side has no accepted date.
-}
setProblem : Side -> String -> Problem -> Inner -> Inner
setProblem side shown found s =
    let
        refused =
            s.refused
    in
    case side of
        FromSide ->
            { s | from = Nothing, fromDraft = Just shown, fromProblem = Just found, refused = { refused | from = Just shown } }

        ToSide ->
            { s | to = Nothing, toDraft = Just shown, toProblem = Just found, refused = { refused | to = Just shown } }


{-| Keeps what the reading of a field's text says, leaving the text as typed. A
reading of another text (the field changed after the view made it) is ignored.
-}
accept : Side -> Maybe Int -> Reading -> Inner -> Inner
accept side maxDays reading s =
    case Parse.apply (draftOf side s) reading of
        Nothing ->
            s

        Just result ->
            checkPeriod maxDays
                (case ( side, result ) of
                    ( FromSide, Ok maybeDate ) ->
                        { s | from = maybeDate, fromProblem = Nothing }

                    ( FromSide, Err found ) ->
                        { s | from = Nothing, fromProblem = Just found }

                    ( ToSide, Ok maybeDate ) ->
                        { s | to = maybeDate, toProblem = Nothing }

                    ( ToSide, Err found ) ->
                        { s | to = Nothing, toProblem = Just found }
                )


{-| Like `accept`, and replaces the text with the formatted date.
-}
commit : Side -> Maybe Int -> Reading -> Inner -> Inner
commit side maxDays reading s =
    let
        accepted =
            accept side maxDays reading s
    in
    if problemOf side accepted == Nothing && Parse.apply (draftOf side s) reading /= Nothing then
        case side of
            FromSide ->
                { accepted | fromDraft = Nothing }

            ToSide ->
                { accepted | toDraft = Nothing }

    else
        accepted


{-| Compares the two accepted dates.
-}
checkPeriod : Maybe Int -> Inner -> Inner
checkPeriod maxDays s =
    case ( s.from, s.to ) of
        ( Just start, Just finish ) ->
            if Util.after start finish then
                { s | rangeProblem = Just RangeOrder }

            else
                case maxDays of
                    Just limit ->
                        if Date.diffDays start finish + 1 > limit then
                            { s | rangeProblem = Just (RangeTooLong limit) }

                        else
                            { s | rangeProblem = Nothing }

                    Nothing ->
                        { s | rangeProblem = Nothing }

        _ ->
            { s | rangeProblem = Nothing }


sideSuffix : Side -> String
sideSuffix side =
    case side of
        FromSide ->
            "-from"

        ToSide ->
            "-to"


fromId : String -> String
fromId id =
    id ++ "-from"


toId : String -> String
toId id =
    id ++ "-to"


{-| The DOM id of a quick choice, by its index.
-}
presetId : String -> Int -> String
presetId id index =
    id ++ "-popup-preset-" ++ String.fromInt index
