module Page.PlanEdit.Details exposing (Draft, ofPlan, subject)

{-| The details of a plan as the editor writes them (name, description and the limits as text), and how they are compared
with what someone else saved in the meantime.
-}

import Api.PlanWrite as PlanWrite
import Api.Plans exposing (Plan)
import Conflict
import Copy.PlanEdit as Texts
import Dict exposing (Dict)
import Klar.Locale exposing (Locale)


type alias Draft =
    { name : String
    , description : String
    , limits : Dict String String
    }


ofPlan : Locale -> Plan -> Draft
ofPlan locale plan =
    { name = plan.name, description = plan.description, limits = PlanWrite.limitTexts locale plan }


{-| The metrics that have a limit are the plan's own.
-}
subject : Locale -> List String -> Conflict.Subject Plan Draft
subject locale metrics =
    let
        limit metric =
            Conflict.part ("limit-" ++ metric)
                (Texts.limitLabel locale metric)
                (.limits >> Dict.get metric >> Maybe.withDefault "")
                (\from into -> { into | limits = Dict.update metric (\_ -> Dict.get metric from.limits) into.limits })
    in
    { draftOf = ofPlan locale
    , parts =
        Conflict.part "name" (Texts.name locale) .name (\from into -> { into | name = from.name })
            :: Conflict.part "description" (Texts.description locale) .description (\from into -> { into | description = from.description })
            :: List.map limit metrics
    }
