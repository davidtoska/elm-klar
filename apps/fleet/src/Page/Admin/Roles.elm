module Page.Admin.Roles exposing (view)

{-| The roles and what each may do (plan screen 29), read from the server that enforces them. The
matrix has no `onChange`: roles are fixed in this version.
-}

import Api.Admin exposing (Roles)
import Context exposing (Context)
import Copy
import Copy.Admin as Words
import Copy.Rules as RuleWords
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as Matrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text
import Klar.Theme as Theme


view : Context -> { toMsg : Matrix.Msg -> msg, onRetry : msg } -> Matrix.State -> Remote Roles -> Html msg
view ctx config state roles =
    let
        word =
            Words.word ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (word "rolesTitle") ]
        , Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (word "rolesNote")
        , Text.muted (word "rolesDriver")
        , Matrix.viewRemote config.toMsg
            [ Matrix.ariaLabel (word "rolesTitle"), Matrix.onRetry config.onRetry, Matrix.settings ctx.settings ]
            state
            (Remote.map (matrix ctx) roles)
        ]


matrix : Context -> Roles -> Matrix.Matrix String String
matrix ctx roles =
    let
        holds role permission =
            List.any (\r -> r.role == role && List.member permission r.permissions) roles.roles

        order permission =
            ( RuleWords.permissionGroup ctx.locale permission, permission )
    in
    Matrix.matrix
        { roles = List.map (\r -> Matrix.role r.role (Copy.role ctx.locale r.role)) roles.roles
        , roleKey = identity
        , permissions =
            List.sortBy order roles.permissions
                |> List.map (\p -> Matrix.permission p (RuleWords.permission ctx.locale p) |> Matrix.inGroup (RuleWords.permissionGroup ctx.locale p))
        , permissionKey = identity
        , cell = \role permission -> Matrix.direct (Matrix.fromBool (holds role permission))
        }
