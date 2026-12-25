module Page.RegisterConflict exposing (Entry, choose, entries, view)

{-| Two people saved the register of one lesson (co-teachers, or the office): one `ConflictResolver` field per
student whose mark one of them changed, with the mark that was loaded (base), the typed one (yours) and the
stored one (theirs). A mark is shown as text: the status, the minutes and the note.
-}

import Api.Attendance exposing (RegisterRow, Status(..))
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ConflictResolver as ConflictResolver
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias Entry =
    { id : Int
    , name : String
    , base : String
    , yours : String
    , theirs : String
    , theirRow : RegisterRow
    }


markText : Locale -> RegisterRow -> String
markText locale row =
    let
        tx nb en =
            Locale.pick locale { nb = nb, en = en }

        status =
            case row.status of
                Present ->
                    tx "Til stede" "Present"

                Absent ->
                    tx "Borte" "Absent"

                Late ->
                    tx "For sent" "Late"
                        ++ (row.minutes |> Maybe.map (\m -> ", " ++ String.fromInt m ++ " min") |> Maybe.withDefault "")

                Excused ->
                    tx "Dokumentert fravær" "Excused"

                Activity ->
                    tx "Skoleaktivitet" "School activity"
    in
    if String.isEmpty row.note then
        status

    else
        status ++ ", \"" ++ row.note ++ "\""


{-| The students whose mark the two versions do not agree on. Empty when both saved the same.
-}
entries : Locale -> { base : List RegisterRow, yours : List RegisterRow, theirs : List RegisterRow } -> List Entry
entries locale versions =
    let
        byStudent rows =
            Dict.fromList (List.map (\r -> ( r.studentId, r )) rows)

        base =
            byStudent versions.base

        theirs =
            byStudent versions.theirs
    in
    versions.yours
        |> List.filterMap
            (\mine ->
                Dict.get mine.studentId theirs
                    |> Maybe.map
                        (\row ->
                            { id = mine.studentId
                            , name = mine.name
                            , base = Dict.get mine.studentId base |> Maybe.withDefault mine |> markText locale
                            , yours = markText locale mine
                            , theirs = markText locale row
                            , theirRow = row
                            }
                        )
            )
        |> List.filter (\e -> e.yours /= e.theirs)


{-| The rows to save: the typed ones, with the server's mark where it was chosen or where only the other
person changed it. A student the server has and this list does not is the server's row.
-}
choose : List Entry -> List ( Int, Maybe String ) -> List RegisterRow -> List RegisterRow
choose list applied rows =
    let
        taken =
            list
                |> List.filter (\e -> List.member ( e.id, Just e.theirs ) applied)
                |> List.map (\e -> ( e.id, e.theirRow ))
                |> Dict.fromList
    in
    List.map (\r -> Dict.get r.studentId taken |> Maybe.withDefault r) rows


view :
    Settings
    ->
        { toMsg : ConflictResolver.Msg -> msg
        , onApply : List ( Int, Maybe String ) -> msg
        , onDiscard : msg
        , saving : Bool
        , takenBy : String
        }
    -> List Entry
    -> ConflictResolver.State
    -> Html msg
view settings config list state =
    let
        tx nb en =
            Locale.pick (Settings.locale settings) { nb = nb, en = en }

        who =
            if String.isEmpty config.takenBy then
                tx "Noen andre" "Someone else"

            else
                config.takenBy
    in
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view [ Alert.id "register-conflict-alert", Alert.tone Theme.Warning, Alert.settings settings ]
            (who ++ tx " lagret denne listen mens du førte den. Velg hva som skal gjelde for hver elev. Det bare én av dere endret, er valgt fra før." " saved this register while you were taking it. Choose what applies to each student. What only one of you changed is already chosen.")
        , ConflictResolver.view config.toMsg
            [ ConflictResolver.onApply config.onApply
            , ConflictResolver.saving config.saving
            , ConflictResolver.settings settings
            ]
            { label = tx "Løs forskjellene i listen" "Resolve the differences in the register"
            , ids = Ids.int
            , fields =
                Remote.Loaded
                    (List.map (\e -> ConflictResolver.field e.id e.name { base = Just e.base, yours = Just e.yours, theirs = Just e.theirs }) list)
            }
            state
        , Layout.row [ Layout.gap 2 ]
            [ Button.view [ Button.id "register-discard", Button.secondary, Button.onClick config.onDiscard, Button.settings settings ]
                (tx "Forkast mine endringer" "Discard my changes")
            ]
        ]
