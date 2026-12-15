module Page.EmployeeActivity exposing (activity, onboardingCard)

{-| The views of the employee record that only show and tick: the Activity tab (trail and
who has seen the record) and the onboarding card. They take the messages of the page that
owns them, so the page's `Msg` stays in `Page.Employee`.
-}

import Api exposing (OnboardingTask, Page)
import Api.Employee exposing (TrailEntry, Viewing)
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Ui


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
                                (List.map (\v -> DescriptionList.text v.day (v.viewer ++ " · " ++ C.groupName v.group (Ui.lang ctx))) viewings)
                            ]
                    )
            )
        ]


{-| The onboarding tasks with a tick each.
-}
onboardingCard :
    Context
    -> { onRetry : msg, onToggle : OnboardingTask -> Bool -> msg }
    -> Remote (List OnboardingTask)
    -> Html msg
onboardingCard ctx { onRetry, onToggle } tasks =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t Copy.sectionOnboarding) ]
        (RemoteView.view
            [ RemoteView.id "onboarding"
            , RemoteView.onRetry onRetry
            , RemoteView.settings ctx.settings
            ]
            tasks
            (\loaded ->
                if List.isEmpty loaded then
                    [ Text.muted (t Copy.noOnboarding) ]

                else
                    [ Layout.stack [ Layout.gap 2 ]
                        (Text.caption (t (Copy.onboardingProgress (List.length (List.filter .done loaded)) (List.length loaded)))
                            :: List.map (taskRow ctx onToggle) loaded
                        )
                    ]
            )
        )


taskRow : Context -> (OnboardingTask -> Bool -> msg) -> OnboardingTask -> Html msg
taskRow ctx onToggle task =
    Checkbox.view
        [ Checkbox.id ("task-" ++ String.fromInt task.id)
        , Checkbox.label task.title
        , Checkbox.hint (Ui.t ctx (Copy.dueOn task.dueDate))
        , Checkbox.checked task.done
        , Checkbox.onCheck (onToggle task)
        ]
