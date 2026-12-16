module Register exposing (allPresent, encodeRow, mergeEdits, minutesProblem)

{-| The rules of a register that need no view (S12, 5.1): the grid's typed values merged over the
rows, the minutes rule, "All present", and the row as the server takes it.
-}

import Api.Attendance as Attendance exposing (RegisterRow, Status(..))
import Dict exposing (Dict)
import Json.Encode as Encode


{-| The edited rows (by student id) written over the rows, in the rows' order; a student with no
edit keeps the row.
-}
mergeEdits : Dict Int RegisterRow -> List RegisterRow -> List RegisterRow
mergeEdits edited rows =
    List.map (\r -> Dict.get r.studentId edited |> Maybe.withDefault r) rows


{-| Minutes late belong only to a late student: true when a row breaks that.
-}
minutesProblem : List RegisterRow -> Bool
minutesProblem =
    List.any (\r -> r.minutes /= Nothing && r.status /= Late)


{-| Everyone present, except a student a notice covers, who is excused.
-}
allPresent : List RegisterRow -> List RegisterRow
allPresent =
    List.map
        (\r ->
            if r.noticeId /= Nothing then
                { r | status = Excused, minutes = Nothing }

            else
                { r | status = Present, minutes = Nothing, note = "" }
        )


encodeRow : RegisterRow -> Encode.Value
encodeRow r =
    Encode.object
        [ ( "studentId", Encode.int r.studentId )
        , ( "status", Encode.string (Attendance.statusToString r.status) )
        , ( "minutesLate"
          , if r.status == Late then
                Maybe.map Encode.int r.minutes |> Maybe.withDefault Encode.null

            else
                Encode.null
          )
        , ( "note", Encode.string r.note )
        ]
