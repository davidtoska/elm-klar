module Page.EmployeeActivity exposing (activity, checklistsCard)

{-| The views of the employee record that only show and tick: the Activity tab (trail and
who has seen the record) and the checklists card. They take the messages of the page that
owns them, so the page's `Msg` stays in `Page.Employee`.
-}

import Api exposing (Page)
import Api.Checklist exposing (RunRow)
import Api.Employee exposing (TrailEntry, Viewing)
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui
import Ui.Checklist as Texts


{-| The Activity tab. `canSee` is the server's rule for the trail and the access log.
-}
activity :
    Context
    -> { canSee : Bool, onRetry : msg }
    -> Remote (Page TrailEntry)
    -> Remote (List Viewing)
    -> List (Html msg)
activity ctx { canSee, onRetry } trail seen =
    let
        t =
            Ui.t ctx
    in
    if not canSee then
        [ Card.view [ Card.title (t C.trail) ]
            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ] [ Ui.restricted ctx (t C.trail) "audit.view" ] ]
        ]

    else
        [ Card.view [ Card.title (t C.trail) ]
            [ AuditLog.view [ AuditLog.id "employee-trail", AuditLog.onRetry onRetry, AuditLog.settings ctx.settings ]
                { label = t C.trail
                , ids = Ids.int
                , entries =
                    Remote.map
                        (\page ->
                            List.indexedMap
                                (\i entry -> AuditLog.entry { id = i, actor = entry.actor, action = entry.summary, at = entry.at })
                                page.items
                        )
                        trail
                }
            ]
        , Card.view [ Card.title (t C.whoHasSeen) ]
            (Text.muted (t C.whoHasSeenHint)
                :: RemoteView.view [ RemoteView.id "who-has-seen", RemoteView.onRetry onRetry, RemoteView.settings ctx.settings ]
                    seen
                    (\viewings ->
                        if List.isEmpty viewings then
                            [ Text.muted (t C.noViews) ]

                        else
                            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                (List.map (\v -> DescriptionList.text (Ui.day ctx v.day) (v.viewer ++ " · " ++ C.groupName v.group (Ui.lang ctx))) viewings)
                            ]
                    )
            )
        ]


{-| The checklists of the person (onboarding, offboarding): one line each, with the stage
and the progress, opening the run.
-}
checklistsCard :
    Context
    -> { onRetry : msg }
    -> Remote (Page RunRow)
    -> Html msg
checklistsCard ctx { onRetry } runs =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.id "employee-checklists", Card.title (t "Sjekklister" "Checklists") ]
        (RemoteView.view
            [ RemoteView.id "checklists"
            , RemoteView.onRetry onRetry
            , RemoteView.settings ctx.settings
            ]
            runs
            (\loaded ->
                if List.isEmpty loaded.items then
                    [ Text.muted (t "Ingen sjekklister." "No checklists.") ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (t "Sjekklister" "Checklists") ]
                        (List.map
                            (\row ->
                                ListItem.view
                                    [ ListItem.href (Route.href (Route.Checklist row.id))
                                    , ListItem.id ("employee-checklist-" ++ String.fromInt row.id)
                                    , ListItem.secondary (Texts.stageOf ctx row ++ " · " ++ String.fromInt row.done ++ "/" ++ String.fromInt row.total)
                                    , ListItem.trailing [ Badge.status (statusTone row.status) (statusText ctx row.status) ]
                                    ]
                                    (Texts.kindLabel ctx row.kind)
                            )
                            loaded.items
                        )
                    ]
            )
        )


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "done" ->
            Theme.Success

        "cancelled" ->
            Theme.Neutral

        _ ->
            Theme.Info


statusText : Context -> String -> String
statusText ctx status =
    case status of
        "done" ->
            Ui.pick ctx "Ferdig" "Done"

        "cancelled" ->
            Ui.pick ctx "Avbrutt" "Cancelled"

        _ ->
            Ui.pick ctx "Pågår" "Running"
