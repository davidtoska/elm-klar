module Membership exposing (Change, change, merge)

{-| Two people changed the members of one team. A person is in the team or not, so the two sides never disagree about
anybody: what I moved is done again on the members the team has now, and what the other person did can be told.
-}

import Api.Admin exposing (Member)


type alias Change =
    { added : List Member, removed : List Member, leads : List Member, notLeads : List Member }


{-| What was done to a team between two readings of it. The leads are those who were in the team all the time.
-}
change : List Member -> List Member -> Change
change before after =
    let
        lead member =
            List.any (\m -> m.userId == member.userId && m.isLead) before

        stayed =
            List.filter (isIn before) after
    in
    { added = List.filter (isIn before >> not) after
    , removed = List.filter (isIn after >> not) before
    , leads = List.filter (\m -> m.isLead && not (lead m)) stayed
    , notLeads = List.filter (\m -> not m.isLead && lead m) stayed
    }


{-| The members the team has now, without those I took out and with those I put in, seen from what I started with.
-}
merge : { base : List Member, now : List Member } -> List Int -> List Int
merge { base, now } mine =
    let
        ids =
            List.map .userId

        kept =
            List.filter (\id -> List.member id mine || not (List.member id (ids base))) (ids now)
    in
    kept ++ List.filter (\id -> not (List.member id (ids base)) && not (List.member id kept)) mine


isIn : List Member -> Member -> Bool
isIn members member =
    List.any (\m -> m.userId == member.userId) members
