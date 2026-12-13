module Klar.Rule.Op exposing
    ( Op(..)
    , isDayCount
    , key
    , label
    )

{-| The operators of `Klar.Rule` as a plain tag, with their keys and words.

`Klar.Rule` keeps the public `Operator` and turns it into an `Op` (`toOp`), so
that the parts that need no tree, no fields and no rows (the words, the JSON
keys, the matching in `Klar.Rule.Match`) live apart from it. The constructors
here mirror `Operator` one to one.

Internal to the rules group.

-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Rule.Vocabulary exposing (FieldKind(..))


{-| One tag for each `Operator`.
-}
type Op
    = Is
    | IsNot
    | Contains
    | NotContains
    | StartsWith
    | EndsWith
    | LessThan
    | LessOrEqual
    | GreaterThan
    | GreaterOrEqual
    | Between
    | NotBetween
    | Before
    | After
    | OnOrBefore
    | OnOrAfter
    | InLastDays
    | InNextDays
    | MoreThanDaysAgo
    | MoreThanDaysAhead
    | InPeriod
    | IsAnyOf
    | IsNoneOf
    | IsEmpty
    | IsNotEmpty
    | IsTrue
    | IsFalse


{-| The operators whose operand is a number of days.
-}
isDayCount : Op -> Bool
isDayCount op =
    op == InLastDays || op == InNextDays || op == MoreThanDaysAgo || op == MoreThanDaysAhead


{-| The words (or the symbol) for an operator on a kind of field.
-}
label : Locale -> FieldKind -> Op -> String
label locale kind op =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case op of
        Is ->
            if kind == NumberKind then
                "="

            else
                pick "er" "is"

        IsNot ->
            if kind == NumberKind then
                "≠"

            else
                pick "er ikke" "is not"

        Contains ->
            pick "inneholder" "contains"

        NotContains ->
            pick "inneholder ikke" "does not contain"

        StartsWith ->
            pick "starter med" "starts with"

        EndsWith ->
            pick "slutter med" "ends with"

        LessThan ->
            "<"

        LessOrEqual ->
            "≤"

        GreaterThan ->
            ">"

        GreaterOrEqual ->
            "≥"

        Between ->
            pick "mellom" "between"

        NotBetween ->
            pick "ikke mellom" "not between"

        Before ->
            pick "før" "before"

        After ->
            pick "etter" "after"

        OnOrBefore ->
            pick "senest" "on or before"

        OnOrAfter ->
            pick "tidligst" "on or after"

        InLastDays ->
            pick "siste (dager)" "in the last (days)"

        InNextDays ->
            pick "neste (dager)" "in the next (days)"

        MoreThanDaysAgo ->
            pick "for mer enn (dager) siden" "more than (days) ago"

        MoreThanDaysAhead ->
            pick "om mer enn (dager)" "in more than (days)"

        InPeriod ->
            pick "er innenfor" "is within"

        IsAnyOf ->
            pick "er en av" "is any of"

        IsNoneOf ->
            pick "er ingen av" "is none of"

        IsEmpty ->
            pick "er tom" "is empty"

        IsNotEmpty ->
            pick "er ikke tom" "is not empty"

        IsTrue ->
            pick "er ja" "is yes"

        IsFalse ->
            pick "er nei" "is no"


{-| The key `encode` writes for an operator.
-}
key : Op -> String
key op =
    case op of
        Is ->
            "is"

        IsNot ->
            "isNot"

        Contains ->
            "contains"

        NotContains ->
            "notContains"

        StartsWith ->
            "startsWith"

        EndsWith ->
            "endsWith"

        LessThan ->
            "lt"

        LessOrEqual ->
            "lte"

        GreaterThan ->
            "gt"

        GreaterOrEqual ->
            "gte"

        Between ->
            "between"

        NotBetween ->
            "notBetween"

        Before ->
            "before"

        After ->
            "after"

        OnOrBefore ->
            "onOrBefore"

        OnOrAfter ->
            "onOrAfter"

        InLastDays ->
            "inLastDays"

        InNextDays ->
            "inNextDays"

        MoreThanDaysAgo ->
            "moreThanDaysAgo"

        MoreThanDaysAhead ->
            "moreThanDaysAhead"

        InPeriod ->
            "inPeriod"

        IsAnyOf ->
            "anyOf"

        IsNoneOf ->
            "noneOf"

        IsEmpty ->
            "empty"

        IsNotEmpty ->
            "notEmpty"

        IsTrue ->
            "true"

        IsFalse ->
            "false"
