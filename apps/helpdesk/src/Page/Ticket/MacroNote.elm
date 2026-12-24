module Page.Ticket.MacroNote exposing (view)

{-| The note over the reply box after a macro filled it: which macro, and what sending the
reply will change on the ticket.
-}

import Api.Tickets as Api
import Copy
import Copy.Conversation as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


view : Settings -> msg -> String -> Api.MacroPreview -> Html msg
view settings onDismiss name preview =
    let
        l =
            Settings.locale settings
    in
    Alert.view
        [ Alert.tone Theme.Info
        , Alert.title (Copy.macroUsed l name)
        , Alert.onDismiss onDismiss
        , Alert.settings settings
        ]
        (Copy.macroChanges l
            { status = nonEmpty preview.status |> Maybe.map (Copy.statusName l)
            , priority = nonEmpty preview.priority |> Maybe.map (Copy.priorityName l)
            , tag = nonEmpty preview.tag
            }
            ++ (if preview.fallback then
                    " " ++ Copy.macroFallback l

                else
                    ""
               )
        )


nonEmpty : String -> Maybe String
nonEmpty text =
    if text == "" then
        Nothing

    else
        Just text
