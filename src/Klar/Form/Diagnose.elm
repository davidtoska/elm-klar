module Klar.Form.Diagnose exposing (..)

{-| What is wrong with a form now, and which fields are shown. Internal: the
functions take plain data (the declaration's record, the state's `Data`), so this
module does not need the form's `Form`, `State` or `Msg` types, which stay in
`Klar.Form.Core`. `Klar.Form.Bind` builds the view's data from the same
diagnosis.
-}

import Dict
import Klar.Field.Config as FieldConfig
import Klar.Form.Slots exposing (..)
import Klar.Form.Submission as Submission
import Klar.Form.Text as FormText exposing (requiredText, rowLabel, rowPrefix)
import Klar.Form.Types exposing (..)
import Klar.Form.Update exposing (askedKey)
import Klar.Locale as Locale exposing (Locale)
import Klar.RuleBuilder as RuleBuilder
import Set exposing (Set)


{-| The part of a declared form that diagnosis reads: the record inside
`Klar.Form.Core.Form`, which has more fields than these.
-}
type alias Declared r values =
    { r
        | prefix : String
        , defsAt : String -> List Def
        , readAt : String -> Locale -> Data -> Result (List Found) values
        , conditionsAt : String -> List Condition
        , liveAt : String -> Locale -> Data -> List Found
    }


type Origin
    = FromRule
    | FromServer
    | FromAwaiting
    | FromOutside


type alias Diagnosis =
    { field : String
    , target : String
    , label : String
    , message : String
    , step : Int
    , origin : Origin
    }


{-| The field's label in the language of the view (`Spec.label`).
-}
localized : Locale -> Def -> Def
localized locale def =
    { def | label = def.shown locale }


{-| The DOM id the focus goes to when it goes to this field: see `entryFor`.
-}
entryOf : Def -> String
entryOf def =
    entryFor def.key def.empty


{-| The DOM id the focus goes to for a field of this kind with this key: the
control itself; for a period the from date (`DateRangePicker` gives its two
inputs `<id>-from` and `<id>-to`, and no element has the id itself); for a rule
builder (a group that is no control) the button that adds a condition to its
root.
-}
entryFor : String -> Raw -> String
entryFor key raw =
    case raw of
        RRule _ ->
            RuleBuilder.focusId [] (RuleBuilder.init key) 0

        RPeriod _ ->
            key ++ "-from"

        RDateTime _ ->
            key ++ "-date"

        _ ->
            key


{-| A mistake in the declaration: a server key that two or more fields of one
level have (the form's own fields, or the fields of one row), with their labels
in the view's language. `fieldOfServer` places only a key one field of the level
has, so a server problem on such a key stays a problem of the whole form; the
summary says why (see `Klar.Form.Bind`). The default server keys are unique
(`uniqueLocal`), so only a `Spec.serverKey` makes one.
-}
sharedServerKeys : Locale -> Declared r values -> List { serverKey : String, labels : List String }
sharedServerKeys locale form =
    sharedAmong locale (form.defsAt form.prefix)


sharedAmong : Locale -> List Def -> List { serverKey : String, labels : List String }
sharedAmong locale defs =
    let
        keys =
            List.foldl
                (\def seen ->
                    if List.member def.serverKey seen then
                        seen

                    else
                        seen ++ [ def.serverKey ]
                )
                []
                defs

        here =
            List.filterMap
                (\key ->
                    case List.filter (\def -> def.serverKey == key) defs of
                        (_ :: _ :: _) as same ->
                            Just { serverKey = key, labels = List.map (\def -> def.shown locale) same }

                        _ ->
                            Nothing
                )
                keys

        -- the fields of a row do not depend on the row's id: one declaration serves every row
        inRowsOf def =
            case def.rows of
                Just (RowsPlan plan) ->
                    sharedAmong locale (plan.defsAt (rowPrefix def.key 0))

                Nothing ->
                    []
    in
    here ++ List.concatMap inRowsOf defs


findDef : String -> List Def -> Maybe Def
findDef key defs =
    defs |> List.filter (\def -> def.key == key) |> List.head


{-| The fields of the form with the rows of every group in place, each row's
fields labelled with the row's position and put on the step of the group.
-}
expandedDefs : Declared r values -> Data -> List Def
expandedDefs form data =
    expand data (form.defsAt form.prefix)


expand : Data -> List Def -> List Def
expand data defs =
    List.concatMap (expandOne data) defs


expandOne : Data -> Def -> List Def
expandOne data def =
    case def.rows of
        Nothing ->
            [ def ]

        Just (RowsPlan plan) ->
            def
                :: (rowIds def.key data
                        |> List.indexedMap
                            (\position id ->
                                plan.defsAt (rowPrefix def.key id)
                                    |> List.map
                                        (\sub ->
                                            { sub
                                                | step = def.step
                                                , label = rowLabel (plan.item Locale.default) position sub.label
                                                , shown = \locale -> rowLabel (plan.item locale) position (sub.shown locale)
                                                , seen = \locale -> FieldConfig.inContext (rowLabel (plan.item locale) position "") (sub.shown locale)
                                            }
                                        )
                                    |> expand data
                            )
                        |> List.concat
                   )


diagnose : Locale -> Declared r values -> Data -> List Def -> List Diagnosis
diagnose locale form data declaredDefs =
    let
        defs =
            List.map (localized locale) declaredDefs

        byKey =
            Dict.fromList (List.map (\def -> ( def.key, def )) defs)

        now =
            settled form data defs

        hidden =
            now.hidden

        visible def =
            not (Set.member def.key hidden)

        reading =
            now.reading

        fromFound f =
            case Dict.get f.field byKey of
                Just def ->
                    { field = f.field, target = reachable def f.target, label = def.label, message = f.message, step = def.step, origin = FromRule }

                Nothing ->
                    { field = f.field, target = f.target, label = f.label, message = f.message, step = 0, origin = FromRule }

        -- a field that is not shown has no problems, also none from its own rules on its empty value
        client =
            case form.readAt form.prefix locale reading of
                Ok _ ->
                    []

                Err found ->
                    found
                        |> List.filter (\f -> not (Set.member f.field hidden))
                        |> List.map fromFound

        wanted =
            now.wanted

        conditional =
            defs
                |> List.filter (\def -> visible def && Set.member def.key wanted && isBlankIn data def)
                |> List.map (\def -> { field = def.key, target = entryOf def, label = def.label, message = requiredText locale, step = def.step, origin = FromRule })

        bounded =
            defs
                |> List.filter visible
                |> List.filterMap
                    (\def ->
                        lookup def.key data
                            |> Maybe.andThen (limitProblem locale def.limits)
                            |> Maybe.map (\message -> { field = def.key, target = entryOf def, label = def.label, message = message, step = def.step, origin = FromRule })
                    )

        live =
            liveIn form locale reading
                |> List.filter (\f -> not (Set.member f.field hidden))
                |> List.map fromFound

        server =
            defs
                |> List.filter visible
                |> List.filterMap
                    (\def ->
                        Dict.get def.key data.server
                            |> Maybe.map (\message -> { field = def.key, target = entryOf def, label = def.label, message = message, step = def.step, origin = FromServer })
                    )

        -- a refusal is the server's answer for this very value; a question still open holds Save back
        asked =
            defs
                |> List.filter visible
                |> List.filterMap
                    (\def ->
                        case liveAsked def.key data of
                            Just (Refused _ message) ->
                                Just { field = def.key, target = entryOf def, label = def.label, message = message, step = def.step, origin = FromServer }

                            Just (Awaiting _) ->
                                Just { field = def.key, target = entryOf def, label = def.label, message = FormText.stillAwaitingText locale, step = def.step, origin = FromAwaiting }

                            Nothing ->
                                Nothing
                    )

        fromOutside =
            data.outside
                |> List.map
                    (\o ->
                        { field = o.field
                        , target = o.field
                        , label =
                            -- a field of the form is named by its own label, in the view's language
                            Dict.get o.field byKey |> Maybe.map .label |> Maybe.withDefault o.label
                        , message = o.message
                        , step = Maybe.withDefault 0 o.step
                        , origin = FromOutside
                        }
                    )
    in
    client
        ++ conditional
        ++ bounded
        ++ live
        ++ server
        ++ asked
        ++ (submissionProblems data defs
                |> List.map
                    (\d ->
                        if Set.member d.field hidden then
                            { d | field = "", target = "" }

                        else
                            d
                    )
           )
        ++ fromOutside


submissionProblems : Data -> List Def -> List Diagnosis
submissionProblems data defs =
    Submission.problems data.submission
        |> List.map
            (\p ->
                case findDef p.field defs of
                    Just def ->
                        { field = def.key, target = entryOf def, label = def.label, message = p.message, step = def.step, origin = FromServer }

                    Nothing ->
                        { field = "", target = "", label = "", message = p.message, step = data.current, origin = FromServer }
            )


{-| The data without what the server refused the last save with that no field shown
owns (a key the form does not know, a field that is hidden, the whole form). Nothing the
user edits in the form can answer such a problem: the next save does, so it is shown until
then and never holds a step or that save back.
-}
withoutStrays : Declared r values -> List Def -> Data -> Data
withoutStrays form defs data =
    let
        hidden =
            (settled form data defs).hidden

        owned key =
            findDef key defs /= Nothing && not (Set.member key hidden)
    in
    { data
        | submission =
            Submission.problems data.submission
                |> List.map .field
                |> List.filter (not << owned)
                |> List.foldl Submission.edited data.submission
    }


{-| Every condition of the form and of the rows of its groups.
-}
conditionsIn : Declared r values -> Data -> List Condition
conditionsIn form data =
    form.conditionsAt form.prefix ++ inRows (\(RowsPlan plan) prefix -> plan.conditionsAt prefix) data (form.defsAt form.prefix)


{-| The problems of every `checkFields` of the form and of the rows of its groups.
-}
liveIn : Declared r values -> Locale -> Data -> List Found
liveIn form locale data =
    form.liveAt form.prefix locale data ++ inRows (\(RowsPlan plan) prefix -> plan.liveAt prefix locale data) data (form.defsAt form.prefix)


inRows : (RowsPlan -> String -> List a) -> Data -> List Def -> List a
inRows pick data defs =
    List.concatMap
        (\def ->
            case def.rows of
                Just ((RowsPlan plan) as group) ->
                    rowIds def.key data
                        |> List.concatMap
                            (\id ->
                                let
                                    prefix =
                                        rowPrefix def.key id
                                in
                                pick group prefix ++ inRows pick data (plan.defsAt prefix)
                            )

                Nothing ->
                    []
        )
        defs


{-| What every reader of the form sees now: the keys of the fields that are not
shown, the data with those fields read as empty (`reading`, for the values, the
rules and `checkFields`), and the keys of the fields a `requiredWhen` requires.
A field that is not shown is empty also for the conditions of other fields: the
conditions are judged on the data with the hidden fields emptied, again until
the answer stays the same (at most once more per condition, so that conditions
that contradict each other in a loop still come to an end).
-}
settled : Declared r values -> Data -> List Def -> { hidden : Set String, reading : Data, wanted : Set String }
settled form data defs =
    let
        rulesNow =
            conditionsIn form data

        top =
            form.defsAt form.prefix

        settle budget hidden =
            let
                next =
                    hiddenAmong rulesNow (withoutHidden hidden defs data) data top
            in
            if next == hidden || budget <= 0 then
                next

            else
                settle (budget - 1) next

        hiddenNow =
            if List.any (\c -> c.kind == ShownWhen) rulesNow then
                settle (List.length rulesNow) (hiddenAmong rulesNow data data top)

            else
                Set.empty

        reading =
            withoutHidden hiddenNow defs data
    in
    { hidden = hiddenNow
    , reading = reading
    , wanted = requiredAmong rulesNow reading
    }


{-| The keys of the fields that are not shown when the conditions are judged on
`judged`: those whose `shownWhen` does not hold, and every field in the rows (of
`data`) of a group that is not shown.
-}
hiddenAmong : List Condition -> Data -> Data -> List Def -> Set String
hiddenAmong rulesNow judged data defs =
    let
        off =
            rulesNow
                |> List.filter (\c -> c.kind == ShownWhen && not (c.holds judged))
                |> List.map .key
                |> Set.fromList
    in
    if Set.isEmpty off then
        Set.empty

    else
        hideUnder off False data defs


hideUnder : Set String -> Bool -> Data -> List Def -> Set String
hideUnder off inside data defs =
    List.foldl
        (\def acc ->
            let
                hiddenNow =
                    inside || Set.member def.key off

                withSelf =
                    if hiddenNow then
                        Set.insert def.key acc

                    else
                        acc
            in
            case def.rows of
                Just (RowsPlan plan) ->
                    rowIds def.key data
                        |> List.foldl (\id all -> Set.union (hideUnder off hiddenNow data (plan.defsAt (rowPrefix def.key id))) all) withSelf

                Nothing ->
                    withSelf
        )
        Set.empty
        defs


requiredAmong : List Condition -> Data -> Set String
requiredAmong rulesNow data =
    rulesNow
        |> List.filter (\c -> c.kind == RequiredWhen && c.holds data)
        |> List.map .key
        |> Set.fromList


{-| The data as the values are read from it: a field that is not shown is read
as empty, and a group that is not shown has no rows.
-}
withoutHidden : Set String -> List Def -> Data -> Data
withoutHidden hidden defs data =
    if Set.isEmpty hidden then
        data

    else
        { data
            | slots =
                List.foldl
                    (\def slots ->
                        if Set.member def.key hidden then
                            case Dict.get def.key slots of
                                Just (SRows group) ->
                                    Dict.insert def.key (SRows { group | order = [] }) slots

                                Just _ ->
                                    Dict.insert def.key (newSlot def) slots

                                Nothing ->
                                    slots

                        else
                            slots
                    )
                    data.slots
                    defs
        }


{-| The data with the hidden fields read as empty, for `toValues`.
-}
readable : Declared r values -> Data -> List Def -> Data
readable form data defs =
    (settled form data defs).reading


{-| Where the focus goes for a problem: the target the rule named, or the way
into the field when it named the field itself (a rule builder is a group, not a
control).
-}
reachable : Def -> String -> String
reachable def target =
    if target == def.key then
        entryOf def

    else
        target


{-| Every problem once, in the order of the declaration: a field has its own
rule's problem first and the server's after it, and the problems given from
outside come last.
-}
standing : List Diagnosis -> List Def -> List Diagnosis
standing found defs =
    let
        known =
            Set.fromList (List.map .key defs)

        ofFields =
            defs
                |> List.filterMap
                    (\def ->
                        found
                            |> List.filter (\d -> d.field == def.key && d.origin /= FromOutside)
                            |> List.head
                    )

        strays =
            List.filter (\d -> (d.origin == FromRule || d.origin == FromServer) && not (Set.member d.field known)) found

        fromOutside =
            List.filter (\d -> d.origin == FromOutside) found
    in
    ofFields ++ strays ++ fromOutside


{-| A rule's problem shows once the field was left or edited, a server problem
always (until its field is edited), and a problem from outside or a check that is
still running once its step was tried (the field itself says "Checking ..." in its
hint, never as an error). This is what the field shows; the summary lists only
the shown problems of the steps in `listing` (see `bind`).
-}
isShown : Data -> Diagnosis -> Bool
isShown data d =
    case d.origin of
        FromRule ->
            Set.member d.field data.touched

        FromServer ->
            True

        FromAwaiting ->
            Set.member d.step data.attempted

        FromOutside ->
            Set.member d.step data.attempted


{-| The open question or the refusal of a field while the field holds the value
it was about; one for a value the user has since changed (or `set` over) counts
as none until that value comes back.
-}
liveAsked : String -> Data -> Maybe Asked
liveAsked key data =
    let
        about found =
            case found of
                Awaiting raw ->
                    raw

                Refused raw _ ->
                    raw
    in
    Dict.get key data.asked
        |> Maybe.andThen
            (\found ->
                if Just (about found) == Maybe.map askedKey (lookup key data) then
                    Just found

                else
                    Nothing
            )


{-| A step with no fields of its own: the review step.
-}
isEmptyStep : Int -> List Def -> Bool
isEmptyStep index defs =
    not (List.any (\def -> def.step == index) defs)
