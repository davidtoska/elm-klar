module Ui exposing
    ( approvalStatusBadge
    , boolBadge
    , clearProblemAlert
    , isPlatformRoute
    , pick
    , problemAlert
    , statusBadge
    , tenantStateBadge
    )

import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))
import Route exposing (Route(..))


pick : Settings -> String -> String -> String
pick settings en nb =
    Locale.pick (Settings.locale settings) { en = en, nb = nb }


isPlatformRoute : Route -> Bool
isPlatformRoute route =
    case route of
        PlatformOverview ->
            True

        PlatformTenants ->
            True

        PlatformApprovals ->
            True

        PlatformDatabases ->
            True

        PlatformPlans ->
            True

        PlatformStaff ->
            True

        PlatformAudit ->
            True

        _ ->
            False


statusBadge : Settings -> String -> Html msg
statusBadge settings raw =
    let
        s =
            String.toLower (String.trim raw)
    in
    case s of
        "draft" ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] (pick settings "Draft" "Utkast")

        "sent" ->
            Badge.view [ Badge.settings settings, Badge.tone Info ] (pick settings "Sent" "Sendt")

        "paid" ->
            Badge.view [ Badge.settings settings, Badge.tone Success ] (pick settings "Paid" "Betalt")

        "void" ->
            Badge.view [ Badge.settings settings, Badge.tone Danger ] (pick settings "Void" "Kreditert")

        _ ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] raw


tenantStateBadge : Settings -> String -> Html msg
tenantStateBadge settings raw =
    case String.toLower (String.trim raw) of
        "active" ->
            Badge.view [ Badge.settings settings, Badge.tone Success ] (pick settings "Active" "Aktiv")

        "trial" ->
            Badge.view [ Badge.settings settings, Badge.tone Info ] (pick settings "Trial" "Prøve")

        "suspended" ->
            Badge.view [ Badge.settings settings, Badge.tone Warning ] (pick settings "Suspended" "Suspendert")

        "closed" ->
            Badge.view [ Badge.settings settings, Badge.tone Danger ] (pick settings "Closed" "Stengt")

        "deleted" ->
            Badge.view [ Badge.settings settings, Badge.tone Danger ] (pick settings "Deleted" "Slettet")

        _ ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] raw


approvalStatusBadge : Settings -> String -> Html msg
approvalStatusBadge settings raw =
    case String.toLower (String.trim raw) of
        "pending" ->
            Badge.view [ Badge.settings settings, Badge.tone Warning ] (pick settings "Pending" "Venter")

        "approved" ->
            Badge.view [ Badge.settings settings, Badge.tone Success ] (pick settings "Approved" "Godkjent")

        "executed" ->
            Badge.view [ Badge.settings settings, Badge.tone Success ] (pick settings "Executed" "Utført")

        "rejected" ->
            Badge.view [ Badge.settings settings, Badge.tone Danger ] (pick settings "Rejected" "Avvist")

        "denied" ->
            Badge.view [ Badge.settings settings, Badge.tone Danger ] (pick settings "Denied" "Avslått")

        "revoked" ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] (pick settings "Revoked" "Trukket")

        "expired" ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] (pick settings "Expired" "Utløpt")

        _ ->
            Badge.view [ Badge.settings settings, Badge.tone Neutral ] raw


boolBadge : Settings -> Bool -> String -> String -> Html msg
boolBadge settings flag yesLabel noLabel =
    if flag then
        Badge.view [ Badge.settings settings, Badge.tone Success ] yesLabel

    else
        Badge.view [ Badge.settings settings, Badge.tone Neutral ] noLabel


problemAlert : Settings -> Maybe Remote.Problem -> msg -> Html msg
problemAlert settings maybeProblem dismissMsg =
    case maybeProblem of
        Nothing ->
            Html.text ""

        Just prob ->
            let
                loc =
                    Settings.locale settings

                heading =
                    Remote.title loc prob

                bodyText =
                    case ( Remote.code prob, Remote.detail loc prob ) of
                        ( Just code, Just det ) ->
                            code ++ ": " ++ det

                        ( Just code, Nothing ) ->
                            code ++ ": " ++ heading

                        ( Nothing, Just det ) ->
                            det

                        ( Nothing, Nothing ) ->
                            heading
            in
            Alert.view
                [ Alert.settings settings
                , Alert.tone Danger
                , Alert.title heading
                , Alert.onDismiss dismissMsg
                ]
                bodyText


clearProblemAlert : Settings -> Maybe String -> Html msg
clearProblemAlert settings maybeText =
    case maybeText of
        Nothing ->
            Html.text ""

        Just txt ->
            Alert.view [ Alert.settings settings, Alert.tone Success ] txt
