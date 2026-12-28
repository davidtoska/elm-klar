module Klar.PermissionMatrix.Types exposing (..)

{-| The internal types of `Klar.PermissionMatrix` that do not mention its opaque types
(`Access`, `Cell`, `Msg`, `State`): the sideways scroll, what the person did last, where a
key moved to, the roles and permissions as a render holds them, and the refused cells. It is
not exposed: `Klar.PermissionMatrix` imports it.
-}


{-| The sideways scroll of a wide matrix as the last scroll event saw it, in pixels: the
offset, the width of the box, of the column of the labels and of a role's column. A width
of 0 is not measured yet (see `acrossGeometry`).
-}
type alias Across =
    { left : Float
    , width : Int
    , label : Int
    , column : Int
    }


notMeasured : Across
notMeasured =
    { left = 0, width = 0, label = 0, column = 0 }


{-| What the person did last, for the announcement: the subject, and what the change leads
to (`Nothing` without `saved`).
-}
type alias Acted =
    { subject : Subject
    , unsaved : Maybe Unsaved
    }


{-| What a change leads to, worked out when the person acts: how many changes are unsaved
once it is made, and a fingerprint of the own access of every cell once it is made. The
number is said only while the matrix is that matrix (the application made exactly this
change, nothing more and nothing less), and it is kept when only the saved values change,
so that a save afterwards does not change the text and say the change again.
-}
type alias Unsaved =
    { count : Int
    , matrix : Int
    }


{-| What the person did last, as keys: a cell, a whole role or a whole permission.
-}
type Subject
    = CellOf String String
    | RoleOf String
    | PermissionOf String


{-| Where the row a key moved to is in a `virtual` matrix, so `update` can scroll it
into view: its place among the rows of the body (from 0), how many rows there are, and the
heights of `virtual`.
-}
type alias Follow =
    { index : Int
    , count : Int
    , rowHeight : Int
    , height : Int
    }


{-| Where the column a key moved to is in a wide matrix whose role columns are windowed, so
`update` can move the window to it: the role's place (from 0) and how many roles there are.
-}
type alias FollowColumn =
    { index : Int
    , count : Int
    }


type alias RoleInfo role =
    { value : role
    , key : String
    , label : String
    , locked : Maybe String
    , index : Int

    -- the column as it is written in DOM ids (`Grid.columnToken`), once per render
    , token : String

    -- `flagLocked` when the role is locked, else 0: the part of the flags of its cells that
    -- comes from the role
    , lockedBits : Int

    -- the id of the reason of a locked role, once per render ("" when the role is not locked)
    , reasonId : String
    }


type alias PermissionInfo permission =
    { value : permission
    , key : String
    , label : String
    , group : Maybe String
    , index : Int
    }


type alias RowCode =
    { code : String
    , counts : { granted : Int, total : Int }
    }


{-| A refused cell (`refused`): the id of its reason under the grid, "Role, Permission", the
reason, and the places of its role and permission (for the announcement of a whole role or
permission).
-}
type alias Refusal =
    { id : String
    , names : String
    , reason : String
    , role : Int
    , permission : Int
    }
