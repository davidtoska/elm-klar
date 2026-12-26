module Page.Roles.Draft exposing (Draft, Dropped(..), accessText, cellOf, rebase, savedText)

{-| The changes of the permission matrix that are not saved yet: per role and permission the access as the
server writes it. A draft holds only what differs from the matrix it stands on, so every matrix that is read
goes through `rebase`: otherwise the page would call itself unsaved with nothing left to save.
-}

import Api.Roles exposing (Matrix, Role)
import Copy
import Dict exposing (Dict)
import Klar.Locale exposing (Locale)
import Klar.PermissionMatrix as PermissionMatrix


type alias Draft =
    Dict ( Int, String ) String


{-| What `rebase` took out of the draft: nothing the person must know, the last changes, which someone else has saved
too, or changes of a role that is deleted.
-}
type Dropped
    = NothingDropped
    | AllSaved
    | RoleGone


accessText : Bool -> String
accessText granted =
    if granted then
        "granted"

    else
        "denied"


savedText : Role -> String -> String
savedText role permission =
    if List.member permission role.granted then
        "granted"

    else if List.member permission role.denied then
        "denied"

    else
        "inherit"


{-| The draft on a matrix that was read again.
-}
rebase : Matrix -> Draft -> ( Draft, Dropped )
rebase matrix draft =
    let
        roles =
            Dict.fromList (List.map (\role -> ( role.id, role )) matrix.roles)

        ( known, gone ) =
            Dict.partition (\( roleId, _ ) _ -> Dict.member roleId roles) draft

        left =
            Dict.filter (\( roleId, permission ) access -> Maybe.map (\role -> savedText role permission) (Dict.get roleId roles) /= Just access) known
    in
    ( left
    , if not (Dict.isEmpty gone) then
        RoleGone

      else if Dict.isEmpty left && not (Dict.isEmpty draft) then
        AllSaved

      else
        NothingDropped
    )


ownOf : Draft -> Role -> String -> Maybe PermissionMatrix.Access
ownOf draft role permission =
    case Maybe.withDefault (savedText role permission) (Dict.get ( role.id, permission ) draft) of
        "granted" ->
            Just PermissionMatrix.granted

        "denied" ->
            Just PermissionMatrix.denied

        _ ->
            Nothing


cellOf : Locale -> Draft -> Role -> String -> PermissionMatrix.Cell
cellOf locale draft role permission =
    if role.system then
        PermissionMatrix.direct (PermissionMatrix.fromBool (List.member permission role.granted))

    else
        PermissionMatrix.cell
            { own = ownOf draft role permission
            , inherited =
                Just
                    { access = PermissionMatrix.fromBool (List.member permission role.inherited)
                    , from = Just (Copy.tenantRoleName locale role.baseName)
                    }
            }
