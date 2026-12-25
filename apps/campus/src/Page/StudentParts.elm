module Page.StudentParts exposing (address, dash, history, identityItems, notesAllowed)

{-| Pure helpers of the student page: the identity rows, the postal address and the dash for empty text.
-}

import Api.People exposing (Student)
import Context exposing (Context)
import Copy.People as People
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Ui


identityItems : Settings.Settings -> Student -> List (DescriptionList.Item msg)
identityItems settings student =
    let
        locale =
            Settings.locale settings
    in
    [ DescriptionList.text (People.number locale) student.number
    , DescriptionList.text (People.name locale) (student.firstName ++ " " ++ student.lastName)
    , DescriptionList.text (People.yearLabel locale) (String.fromInt student.yearLevel)
    , DescriptionList.text (People.groupLabel locale) (dash student.group)
    ]


dash : String -> String
dash text =
    if String.isEmpty text then
        "–"

    else
        text


address : Api.People.Detail -> String
address detail =
    [ detail.address, String.join " " (List.filter (not << String.isEmpty) [ detail.postalCode, detail.city ]) ]
        |> List.filter (not << String.isEmpty)
        |> String.join ", "
        |> dash


{-| The History tab: the audit trail of the student, newest first, with the fields each change touched.
-}
history : Context -> Remote Student -> Html msg
history context student =
    let
        locale =
            Settings.locale context.settings
    in
    AuditLog.view
        [ AuditLog.id "student-history", AuditLog.settings context.settings ]
        { label = People.history locale
        , ids = Ids.int
        , entries = Remote.map (\s -> List.map (Ui.trailEntry context.settings) s.trail) student
        }


{-| The Notes tab is for the office and the homeroom teacher of the student (a full view).
-}
notesAllowed : Context -> Student -> Bool
notesAllowed context student =
    student.detail
        /= Nothing
        && (context.role == "administrator" || context.role == "registrar" || (student.groupId /= Nothing && student.groupId == context.homeroomGroupId))
