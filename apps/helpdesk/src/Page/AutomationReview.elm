module Page.AutomationReview exposing (view)

{-| The review step of the automation wizard: the rule as a sentence and the dry run on the
first ten tickets it matches (what each would change; nothing is written).
-}

import Api.Automations as Automations
import Copy
import Html exposing (Html)
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Trail


view :
    Settings
    -> { name : String, when : String, sentence : String, actions : String, dry : Remote Automations.DryRun, retry : msg }
    -> Html msg
view settings r =
    let
        l =
            Settings.locale settings

        outcome it =
            if List.isEmpty it.changes then
                if String.isEmpty it.detail then
                    Copy.p l "Ingen endring" "No change"

                else
                    it.detail

            else
                Trail.changes settings it.changes
    in
    Layout.stack [ Layout.gap 3, Layout.id "automation-review" ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.p l "Navn" "Name") r.name
            , DescriptionList.text (Copy.p l "Når" "When") r.when
            , DescriptionList.text (Copy.p l "Betingelser" "Conditions") r.sentence
            , DescriptionList.text (Copy.p l "Handlinger" "Actions") r.actions
            ]
        , Text.headingAt 3 (Copy.p l "Prøvekjøring: de første ti sakene" "Dry run: the first ten tickets")
        , Layout.stack [ Layout.gap 2, Layout.id "automation-dry-run" ]
            (RemoteView.view
                [ RemoteView.onRetry r.retry, RemoteView.id "dry-run-region", RemoteView.loadingLabel (Copy.p l "Prøvekjører" "Running the rule"), RemoteView.settings settings ]
                r.dry
                (\dry ->
                    Text.paragraph (Copy.counted l dry.total { nb = ( "sak passer nå", "saker passer nå" ), en = ( "ticket matches now", "tickets match now" ) } ++ Copy.p l ". Ingenting er endret. " ". Nothing has been changed. " ++ Automations.closedNote l)
                        :: (if List.isEmpty dry.items then
                                []

                            else
                                [ DescriptionList.view [ DescriptionList.settings settings ]
                                    (List.map (\it -> DescriptionList.text ("#" ++ String.fromInt it.ticketId ++ " " ++ it.subject) (outcome it)) dry.items)
                                ]
                           )
                )
            )
        ]
