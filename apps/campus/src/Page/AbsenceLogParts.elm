module Page.AbsenceLogParts exposing (bulkButtons, confirmation)

{-| The two pieces of the absence log's bulk action that need no page model: the reason field with
its button, and the confirmation of "Mark excused". Split out of `Page.AbsenceLog`.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.TimetableLesson exposing (text)


{-| Over this many rows the dialog asks for a typed word.
-}
typeLimit : Int
typeLimit =
    500


bulkButtons : Settings.Settings -> { reason : String, missing : Bool, onReason : String -> msg, onAsk : msg } -> List (Html msg)
bulkButtons settings config =
    let
        locale =
            Settings.locale settings
    in
    [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignEnd ]
        [ TextInput.view
            [ TextInput.id "log-reason"
            , TextInput.label (text locale "Grunn" "Reason")
            , TextInput.value config.reason
            , TextInput.onInput config.onReason
            , TextInput.errorMaybe
                (if config.missing then
                    Just (text locale "Skriv en grunn før du markerer som dokumentert." "Write a reason before marking as excused.")

                 else
                    Nothing
                )
            , TextInput.maxLength 200
            , TextInput.size Theme.Small
            , TextInput.settings settings
            ]
        , Button.view [ Button.small, Button.id "log-excuse", Button.onClick config.onAsk, Button.settings settings ] (text locale "Marker som dokumentert" "Mark excused")
        ]
    ]


{-| The confirmation of the bulk excuse, for the shell's overlays. `note` is what an "everything
that matches" action lists as its consequence.
-}
confirmation :
    Settings.Settings
    ->
        { count : Int
        , note : String
        , reason : String
        , state : ConfirmDialog.State
        , toMsg : ConfirmDialog.Msg -> msg
        , onConfirm : msg
        , onCancel : msg
        }
    -> List (Overlay msg)
confirmation settings config =
    let
        locale =
            Settings.locale settings

        title =
            text locale "Marker " "Mark " ++ String.fromInt config.count ++ text locale " som dokumentert fravær?" " as excused?"
    in
    [ ConfirmDialog.view config.toMsg
        ([ ConfirmDialog.tone Theme.Warning
         , ConfirmDialog.message
            (text locale "Fravær og forsentkomminger blir dokumentert fravær med grunnen «" "Absent and late marks become excused, with the reason “"
                ++ String.trim config.reason
                ++ text locale "». Tellerne for timer og elevdager regnes om." "”. The counters of lessons and student days are recounted."
            )
         , ConfirmDialog.confirmLabel (text locale "Marker som dokumentert" "Mark excused")
         , ConfirmDialog.onConfirm config.onConfirm
         , ConfirmDialog.onCancel config.onCancel
         , ConfirmDialog.settings settings
         ]
            ++ (if config.count > typeLimit then
                    [ ConfirmDialog.typeToConfirm (text locale "DOKUMENTERT" "EXCUSE") ]

                else
                    []
               )
            ++ (if String.isEmpty config.note then
                    []

                else
                    [ ConfirmDialog.consequences [ config.note ] ]
               )
        )
        config.state
        title
    ]
