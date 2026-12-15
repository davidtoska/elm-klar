module Page.EmployeeActions exposing (view)

{-| The "Actions" menu of the employee record: change job or pay, history and compare, end
employment, each by permission. The menu's id comes from `Menu.init` in the page, so the
trigger button has a stable DOM id (`Menu.triggerId`) that the browser test and the
terminate dialog (focus returns to it) both use.
-}

import Api.Employee exposing (Detail)
import Context exposing (Context)
import Copy.Employee as C
import Html exposing (Html)
import Klar.Icon as Icon
import Klar.Menu as Menu
import Route
import Ui


view :
    Context
    -> { toMsg : Menu.Msg -> msg, go : Route.Route -> msg, terminate : msg }
    -> Menu.State
    -> Detail
    -> Html msg
view ctx { toMsg, go, terminate } menu detail =
    let
        t =
            Ui.t ctx

        e =
            detail.employee

        change =
            if ctx.can "employment.change" then
                [ Menu.item (t C.changeJobPay) (go (Route.EmployeeChange e.id)) |> Menu.withIcon Icon.edit ]

            else
                []

        end =
            if ctx.can "employment.change" && e.status /= "terminated" then
                [ Menu.separator
                , Menu.item (t C.endEmployment) terminate |> Menu.danger
                ]

            else
                []
    in
    Menu.view toMsg
        [ Menu.label (t C.actions)
        , Menu.items (change ++ [ Menu.item (t C.historyCompare) (go (Route.EmployeeHistory e.id)) ] ++ end)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        ]
        menu
