module Klar.PermissionMatrix.Text exposing (..)

{-| The texts of `Klar.PermissionMatrix` in Norwegian and English. A text that depends on
whether a cell is granted takes a `Bool` (granted), so that this module does not mention the
opaque `Access`. It is not exposed: `Klar.PermissionMatrix` imports it.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


type alias Texts =
    { gridLabel : String
    , filterLabel : String
    , filterPlaceholder : String
    , corner : String
    , access : Bool -> String
    , accessTitle : Bool -> String
    , inheritedWord : String
    , inheritedPlain : String
    , inheritedFrom : String -> String
    , overrides : String -> Maybe String -> String
    , inheritAgain : String
    , lockedWord : String
    , changedWord : String
    , lockedDefault : String
    , refusedWord : String
    , refusedDefault : String
    , refusedSaid : String -> String
    , refusedNote : String -> String
    , refusedCount : Int -> String
    , refusedMore : Int -> String
    , grantAllRole : String -> String
    , grantShownRole : Int -> String -> String
    , grantRowToAll : String -> String
    , groupName : String -> Int -> String
    , groupSummary : String -> String -> Int -> Int -> String
    , changes : Int -> String
    , matchCount : Int -> Int -> String
    , cut : Int -> Int -> String
    , duplicates : Int -> Int -> String
    , noRoles : String
    , noPermissions : String
    , noMatch : String -> String
    , loading : String
    , announceCell : String -> String -> Bool -> Maybe String -> String
    , announceRole : String -> Int -> Int -> String
    , announcePermission : String -> Int -> Int -> String
    , lockedNote : String -> String -> String
    , howToChange : String
    , howToInheritAgain : String
    }


{-| The texts in a language. They are made once per language, so that the same record is
given to every render and `Html.Lazy` can tell that a cell has not changed.
-}
texts : Locale -> Texts
texts loc =
    Locale.pick loc { nb = textsNb, en = textsEn }


textsNb : Texts
textsNb =
    textsIn Locale.nb


textsEn : Texts
textsEn =
    textsIn Locale.en


textsIn : Locale -> Texts
textsIn loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        number n =
            Format.int loc n
    in
    { gridLabel = pick "Tilganger" "Permissions"
    , filterLabel = pick "Filtrer tilganger" "Filter permissions"
    , filterPlaceholder = pick "Filtrer tilganger ..." "Filter permissions ..."
    , corner = pick "Tilgang" "Permission"
    , access =
        \access ->
            case access of
                True ->
                    pick "tillatt" "granted"

                False ->
                    pick "nektet" "denied"
    , accessTitle =
        \access ->
            case access of
                True ->
                    pick "Tillatt" "Granted"

                False ->
                    pick "Nektet" "Denied"
    , inheritedWord = pick "Arvet" "Inherited"
    , inheritedPlain = pick "arvet" "inherited"
    , inheritedFrom = \source -> pick ("arvet fra " ++ source) ("inherited from " ++ source)
    , overrides =
        \inheritedWord source ->
            case source of
                Just from ->
                    pick ("overstyrer arvet verdi (" ++ inheritedWord ++ ") fra " ++ from) ("overrides inherited " ++ inheritedWord ++ " from " ++ from)

                Nothing ->
                    pick ("overstyrer arvet verdi (" ++ inheritedWord ++ ")") ("overrides inherited " ++ inheritedWord)
    , inheritAgain = pick "Bruk arvet verdi igjen" "Inherit again"
    , lockedWord = pick "låst" "locked"
    , changedWord = pick "ulagret endring" "unsaved change"
    , lockedDefault = pick "Denne rollen kan ikke endres" "This role cannot be changed"
    , refusedWord = pick "endring avvist" "change refused"
    , refusedDefault = pick "Denne endringen ble ikke tillatt" "This change was not allowed"
    , refusedSaid = \reason -> pick ("Ikke endret: " ++ reason) ("Not changed: " ++ reason)
    , refusedNote = \names -> names ++ ": "
    , refusedCount = \n -> pick (number n ++ " " ++ Format.plural loc n { one = "endring ikke gjort", other = "endringer ikke gjort" }) (number n ++ " " ++ Format.plural loc n { one = "change not made", other = "changes not made" })
    , refusedMore = \n -> pick ("og " ++ number n ++ " " ++ Format.plural loc n { one = "avvist endring til", other = "avviste endringer til" }) ("and " ++ number n ++ " more refused " ++ Format.plural loc n { one = "change", other = "changes" })
    , grantAllRole = \name -> pick ("Gi " ++ name ++ " alle tilganger") ("Grant all permissions for " ++ name)
    , grantShownRole = \n name -> pick ("Gi " ++ name ++ " de " ++ number n ++ " viste tilgangene") ("Grant the " ++ number n ++ " permissions shown for " ++ name)
    , grantRowToAll = \name -> pick ("Gi " ++ name ++ " til alle roller") ("Grant " ++ name ++ " to all roles")
    , groupName = \name n -> pick (name ++ ", " ++ number n ++ " " ++ Format.plural loc n { one = "tilgang", other = "tilganger" }) (name ++ ", " ++ number n ++ " " ++ Format.plural loc n { one = "permission", other = "permissions" })
    , groupSummary = \name roleName yes total -> pick (name ++ ", " ++ roleName ++ ": " ++ number yes ++ " av " ++ number total ++ " tillatt") (name ++ ", " ++ roleName ++ ": " ++ number yes ++ " of " ++ number total ++ " granted")
    , changes = \n -> pick (number n ++ " " ++ Format.plural loc n { one = "ulagret endring", other = "ulagrede endringer" }) (number n ++ " unsaved " ++ Format.plural loc n { one = "change", other = "changes" })
    , matchCount = \shown total -> pick (number shown ++ " av " ++ number total ++ " tilganger samsvarer") (number shown ++ " of " ++ number total ++ " permissions match")
    , cut = \shown total -> pick ("Viser de første " ++ number shown ++ " av " ++ number total ++ " tilganger. Bruk filteret for å snevre inn.") ("Showing the first " ++ number shown ++ " of " ++ number total ++ " permissions. Use the filter to narrow the list.")
    , duplicates =
        \roles permissions ->
            let
                part n nbOne nbMany enOne enMany =
                    pick (number n ++ " " ++ Format.plural loc n { one = nbOne, other = nbMany }) (number n ++ " " ++ Format.plural loc n { one = enOne, other = enMany })

                parts =
                    List.filterMap identity
                        [ if roles > 0 then
                            Just (part roles "duplisert rolle" "dupliserte roller" "duplicate role" "duplicate roles")

                          else
                            Nothing
                        , if permissions > 0 then
                            Just (part permissions "duplisert tilgang" "dupliserte tilganger" "duplicate permission" "duplicate permissions")

                          else
                            Nothing
                        ]
            in
            String.join (pick " og " " and ") parts
                ++ pick " ble ignorert."
                    (if roles + permissions == 1 then
                        " was ignored."

                     else
                        " were ignored."
                    )
                ++ pick " Hver rolle og hver tilgang må ha en nøkkel som er forskjellig fra de andre." " Every role and every permission needs a key that differs from the others."
    , noRoles = pick "Ingen roller å vise" "No roles to show"
    , noPermissions = pick "Ingen tilganger å vise" "No permissions to show"
    , noMatch = \text -> pick ("Ingen tilganger samsvarer med «" ++ text ++ "»") ("No permission matches \"" ++ text ++ "\"")
    , loading = pick "Laster tilganger" "Loading permissions"
    , announceCell =
        \permissionName roleName access source ->
            let
                inheritance =
                    case source of
                        Just phrase ->
                            pick (" (" ++ phrase ++ ")") (" (" ++ phrase ++ ")")

                        Nothing ->
                            ""
            in
            case access of
                True ->
                    pick (permissionName ++ ": tillatt for " ++ roleName ++ inheritance) (permissionName ++ " granted to " ++ roleName ++ inheritance)

                False ->
                    pick (permissionName ++ ": nektet for " ++ roleName ++ inheritance) (permissionName ++ " denied to " ++ roleName ++ inheritance)
    , announceRole = \roleName yes total -> pick (roleName ++ ": " ++ number yes ++ " av " ++ number total ++ " tilganger tillatt") (roleName ++ ": " ++ number yes ++ " of " ++ number total ++ " permissions granted")
    , announcePermission = \permissionName yes total -> pick (permissionName ++ ": tillatt for " ++ number yes ++ " av " ++ number total ++ " roller") (permissionName ++ ": granted to " ++ number yes ++ " of " ++ number total ++ " roles")
    , lockedNote = \roleName reason -> roleName ++ ": " ++ reason
    , howToChange = pick "Mellomrom eller Enter endrer en celle." "Space or Enter changes a cell."
    , howToInheritAgain = pick "Delete eller Backspace lar en overstyrt celle arve igjen." "Delete or Backspace makes an overriding cell inherit again."
    }
