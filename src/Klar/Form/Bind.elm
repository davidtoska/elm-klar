module Klar.Form.Bind exposing (..)

{-| The data a form's view is drawn from: the fields to draw, the problems that
show under them, the summary's lines and the stepper. Internal: `Klar.Form.Core.bind`
wraps the result in its `View`. The functions take plain data (the declaration's
record, the state's `Data`), so this module does not need the form's `Form`,
`State` or `Msg` types; the message type of the controls is a type variable.
-}

import Dict exposing (Dict)
import Klar.Form.Diagnose as Diagnose exposing (Declared, Origin(..), isEmptyStep, isShown, liveAsked, standing)
import Klar.Form.Layout as FormLayout
import Klar.Form.Slots exposing (..)
import Klar.Form.Submission as Submission
import Klar.Form.Text as FormText
import Klar.Form.Types exposing (..)
import Klar.Locale exposing (Locale)
import Set exposing (Set)


type alias Listed =
    { field : String
    , label : String
    , message : String
    , step : Int
    }


{-| What the view of a form is drawn from. `Klar.Form.Core.View` wraps it.
-}
type alias Bound inner msg =
    { toMsg : inner -> msg
    , locale : Locale
    , prefix : String
    , defs : Dict String Def
    , slots : Dict String Slot
    , byField : Dict String String
    , rowNotes : Dict String RowNote
    , listed : List Listed
    , misdeclared : List String
    , stepInfo : List { label : String, failed : Bool }
    , current : Int
    , anchor : Maybe String
    , hidden : Set String
    , submitting : Bool
    , askedNote : String
    , labels : Labels
    }


{-| `stepLabels` are the labels of the form's steps, in order.
-}
bind : Locale -> (inner -> msg) -> List String -> Declared r values -> Data -> Bound inner msg
bind locale toMsg stepLabels form data =
    let
        defs =
            Diagnose.expandedDefs form data

        now =
            Diagnose.settled form data defs

        hidden =
            now.hidden

        wanted =
            now.wanted

        drawn =
            defs
                |> List.filter (\def -> not (Set.member def.key hidden))
                |> List.map
                    (\def ->
                        { def
                            | label = def.shown locale
                            , required = def.required || Set.member def.key wanted
                            , hint =
                                case liveAsked def.key data of
                                    Just (Awaiting _) ->
                                        Just (FormText.awaitingText locale)

                                    _ ->
                                        Maybe.map (\text -> text locale) def.help
                        }
                    )

        found =
            Diagnose.diagnose locale form data defs

        visible =
            List.filter (isShown data) found

        winners =
            visible
                |> List.filter (\d -> d.origin /= FromOutside)
                |> List.foldr (\d all -> Dict.insert d.field d all) Dict.empty

        byField =
            winners
                |> Dict.filter (\_ d -> d.origin /= FromAwaiting)
                |> Dict.map (\_ d -> d.message)

        ofFields =
            defs
                |> List.filterMap
                    (\def ->
                        Dict.get def.key winners
                            |> Maybe.map (\d -> { field = d.target, label = def.shown locale, message = d.message, step = def.step })
                    )

        ofOutside =
            visible
                |> List.filter (\d -> d.origin == FromOutside || (d.origin == FromServer && d.field == ""))
                |> List.map (\d -> { field = d.target, label = d.label, message = d.message, step = d.step })

        shown =
            ofFields ++ ofOutside

        stepLabel index =
            stepLabels |> List.drop index |> List.head |> Maybe.withDefault ""

        -- The summary waits for a try of the step (submit, advance, reveal, rejected); until
        -- then a field left with a problem shows it under the field only. A summary inserted
        -- above the fields by a blur would move them between the press and the release of
        -- the click that caused the blur, and the click would be lost (GOV.UK, Carbon).
        summed =
            List.filter (\p -> Set.member p.step data.listing) shown

        listed =
            if List.isEmpty stepLabels then
                summed ++ formLevel

            else if data.current == List.length stepLabels - 1 && isEmptyStep data.current defs then
                standing found defs
                    |> List.map
                        (\d ->
                            { field = d.target
                            , label =
                                -- a problem of the whole form belongs to no step
                                if d.field == "" then
                                    d.label

                                else
                                    d.label ++ " (" ++ stepLabel d.step ++ ")"
                            , message = d.message
                            , step = d.step
                            }
                        )
                    |> (\all -> all ++ formLevel)

            else
                List.filter (\p -> p.step == data.current) summed ++ formLevel

        -- what `rejected` could not place on a field: listed on every step, never a step's problem
        formLevel =
            List.map (\p -> { field = "", label = p.label, message = p.message, step = data.current }) data.unplaced

        -- a mistake in the declaration, said whenever the summary is drawn, so a developer
        -- who tries the form sees it before a server problem on that key gets lost; drawn
        -- beside the summary, not in it: it is no problem of the user's and is not counted
        misdeclared =
            unknown
                ++ (if List.isEmpty listed then
                        []

                    else
                        Diagnose.sharedServerKeys locale form
                            |> List.map (FormText.sharedServerKeyText locale)
                   )

        -- the state was made with another declaration: said at once, since a group of rows
        -- would otherwise only be empty
        unknown =
            case List.filter (\def -> not (Dict.member def.key data.slots || Set.member def.key hidden)) defs of
                [] ->
                    []

                missing ->
                    [ FormText.unknownFieldsText locale (List.map .key missing) ]
    in
    { toMsg = toMsg
    , locale = locale
    , prefix = form.prefix
    , defs = Dict.fromList (List.map (\def -> ( def.key, def )) drawn)
    , slots = data.slots
    , byField = byField
    , rowNotes = data.rowNotes
    , listed = listed
    , misdeclared = misdeclared
    , stepInfo =
        stepLabels
            |> List.indexedMap (\index label -> { label = label, failed = List.any (\p -> p.step == index) shown })
    , current = data.current
    , anchor =
        if not (List.isEmpty stepLabels) && isEmptyStep data.current defs then
            Just (stepLabel data.current)

        else
            Nothing
    , hidden = hidden
    , submitting = Submission.status data.submission == FormLayout.Submitting
    , askedNote =
        drawn
            |> List.filterMap
                (\def ->
                    case liveAsked def.key data of
                        Just (Awaiting _) ->
                            Just (FormText.awaitingNote locale def.label)

                        Just (Refused _ message) ->
                            Just (def.label ++ ": " ++ message)

                        Nothing ->
                            Nothing
                )
            |> String.join " "
    , labels = data.labels
    }
