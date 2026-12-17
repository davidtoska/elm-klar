module Shell.Keys exposing (keyRoute, shortcuts)

{-| The keyboard shortcuts of the console and where they lead.
-}

import Context exposing (Context)
import Copy.Reports as ReportTexts
import Copy.Shell as ShellTexts
import Klar.Locale exposing (Locale)
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Route exposing (Route)
import Shell.Types exposing (Msg(..))


{-| The keyboard shortcuts of COMMON 7 that exist so far: Ctrl+K, `?`, `g` then a letter, `n` on a
list and `e` on a record. The same list is listened to and shown in the help sheet.
-}
shortcuts : Locale -> List (Shortcut Msg)
shortcuts locale =
    let
        go key label message =
            Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char key ]) (ShellTexts.groupNavigation locale) label message
    in
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (ShellTexts.groupNavigation locale) (ShellTexts.shortcutPalette locale) OpenPalette
        |> Shortcut.inInputs
    , go 'd' (ShellTexts.shortcutDashboard locale) (KeyGo 'd')
    , go 't' (ShellTexts.shortcutTenants locale) (KeyGo 't')
    , go 'a' (ShellTexts.shortcutAudit locale) (KeyGo 'a')
    , go 's' (ShellTexts.shortcutSettings locale) (KeyGo 's')
    , go 'r' (ReportTexts.shortcutRevenue locale) (KeyGo 'r')
    , Shortcut.shortcut (Shortcut.char 'n') (ShellTexts.actionsGroup locale) (ShellTexts.shortcutNew locale) KeyNew
    , Shortcut.shortcut (Shortcut.char 'e') (ShellTexts.actionsGroup locale) (ShellTexts.shortcutEdit locale) KeyEdit
    , Shortcut.shortcut (Shortcut.char '?') (ShellTexts.groupHelp locale) (ShellTexts.helpLabel locale) OpenHelp
    ]


{-| Where `g` and a letter goes for this person, if anywhere.
-}
keyRoute : Context -> Char -> Maybe Route
keyRoute context key =
    let
        staff =
            context.user.kind == "staff"
    in
    case key of
        'd' ->
            case context.tenantId of
                Just id ->
                    Just (Route.Tenant id)

                Nothing ->
                    Just Route.Home

        't' ->
            if staff && Context.can context "tenant.read" then
                Just Route.Tenants

            else
                Nothing

        'a' ->
            case ( staff, context.tenantId ) of
                ( True, _ ) ->
                    if Context.can context "audit.read" then
                        Just Route.Audit

                    else
                        Nothing

                ( False, Just id ) ->
                    if Context.can context "org.audit" then
                        Just (Route.TenantAudit id)

                    else
                        Nothing

                _ ->
                    Nothing

        'r' ->
            if staff && Context.can context "report.read" then
                Just Route.ReportRevenue

            else
                Nothing

        's' ->
            Just Route.Appearance

        _ ->
            Nothing
