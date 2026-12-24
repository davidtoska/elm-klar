module Route.Sla exposing (Place(..), parse, path, title)

{-| The SLA administration's own addresses: `/sla`, `/sla/plan/:id` and
`/sla/calendar/:id`.
-}

import Klar.Locale as Locale exposing (Locale)


type Place
    = Overview
    | Plan Int
    | Calendar Int


{-| The place of the segments after `sla`.
-}
parse : List String -> Maybe Place
parse segments =
    case segments of
        [] ->
            Just Overview

        [ "plan", id ] ->
            String.toInt id |> Maybe.map Plan

        [ "calendar", id ] ->
            String.toInt id |> Maybe.map Calendar

        _ ->
            Nothing


path : Place -> String
path place =
    case place of
        Overview ->
            "/sla"

        Plan id ->
            "/sla/plan/" ++ String.fromInt id

        Calendar id ->
            "/sla/calendar/" ++ String.fromInt id


title : Locale -> Place -> String
title l place =
    case place of
        Overview ->
            Locale.pick l { nb = "SLA-avtaler", en = "SLA plans" }

        Plan _ ->
            Locale.pick l { nb = "Rediger SLA-avtale", en = "Edit SLA plan" }

        Calendar _ ->
            Locale.pick l { nb = "Åpningstider og fridager", en = "Hours and holidays" }
