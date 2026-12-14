module Api.Dashboard exposing (Counts, Tile(..), all, countsDecoder, path)

{-| The dashboard tiles (`GET /api/dashboard/{tile}`): each tile has its own endpoint, so one
that fails does not take the others with it. S3 has four, all counts from the core tables.
-}

import Json.Decode as Decode exposing (Decoder)


type Tile
    = ActiveTenants
    | TrialsEnding
    | ActiveMembers
    | PendingInvitations


{-| The main number of a tile and the number it is read against (all tenants, all trials,
all members, those pending for more than three days).
-}
type alias Counts =
    { main : Int
    , other : Int
    }


all : List Tile
all =
    [ ActiveTenants, TrialsEnding, ActiveMembers, PendingInvitations ]


path : Tile -> String
path tile =
    "/api/dashboard/"
        ++ (case tile of
                ActiveTenants ->
                    "tenants"

                TrialsEnding ->
                    "trials"

                ActiveMembers ->
                    "members"

                PendingInvitations ->
                    "invitations"
           )


countsDecoder : Tile -> Decoder Counts
countsDecoder tile =
    let
        two first second =
            Decode.map2 Counts (Decode.field first Decode.int) (Decode.field second Decode.int)
    in
    case tile of
        ActiveTenants ->
            two "active" "total"

        TrialsEnding ->
            two "endingWithin7Days" "trials"

        ActiveMembers ->
            two "active" "total"

        PendingInvitations ->
            two "pending" "pendingOverThreeDays"
