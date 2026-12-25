module Page.EmployeeActions exposing (chain, view)

{-| The "Actions" menu of the employee record: change job or pay, history and compare, end
employment (or undo the last day, once it is set), each by permission. The menu's id comes from `Menu.init` in the page, so the
trigger button has a stable DOM id (`Menu.triggerId`) that the browser test and the
terminate dialog (focus returns to it) both use.
-}

import Api.Employee exposing (Detail)
import Context exposing (Context)
import Copy
import Copy.Admin as A
import Copy.Employee as C
import Html exposing (Html)
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Icon as Icon
import Klar.Menu as Menu
import Route
import Ui


{-| The header's breadcrumbs: Directory, then the managers from the top down, then the person.
-}
chain : Context -> Detail -> Html msg
chain ctx detail =
    Breadcrumbs.viewStatic
        [ Breadcrumbs.ariaLabel (Ui.t ctx C.chainLabel)
        , Breadcrumbs.maxItems 6
        , Breadcrumbs.settings ctx.settings
        , Breadcrumbs.items
            (Breadcrumbs.link { label = Ui.t ctx Copy.navDirectory, href = Route.toPath Route.Directory }
                :: List.map (\link -> Breadcrumbs.link { label = link.name, href = Route.toPath (Route.Employee link.id) }) (List.reverse detail.chain)
                ++ [ Breadcrumbs.text (detail.employee.firstName ++ " " ++ detail.employee.lastName) ]
            )
        ]


view :
    Context
    -> { toMsg : Menu.Msg -> msg, go : Route.Route -> msg, terminate : msg, undoTermination : msg }
    -> Menu.State
    -> Detail
    -> Html msg
view ctx { toMsg, go, terminate, undoTermination } menu detail =
    let
        t =
            Ui.t ctx

        e =
            detail.employee

        change =
            if e.status == "terminated" then
                []

            else if ctx.can "employment.change" then
                [ Menu.item (t C.changeJobPay) (go (Route.EmployeeChange e.id)) |> Menu.withIcon Icon.edit ]

            else if ctx.can "compensation.change" then
                [ Menu.item (Ui.pick ctx "Endre lønn" "Change pay") (go (Route.EmployeeChange e.id)) |> Menu.withIcon Icon.edit ]

            else if detail.can.proposeChange then
                [ Menu.item (Ui.pick ctx "Foreslå endring" "Propose a change") (go (Route.EmployeeChange e.id)) |> Menu.withIcon Icon.edit ]

            else
                []

        preview =
            if ctx.can "roles.manage" then
                [ Menu.item (t A.previewTitle) (go (Route.AdminRoles (Just e.id))) |> Menu.withIcon Icon.lock ]

            else
                []

        end =
            if ctx.can "employment.change" && e.state == "leaving" then
                [ Menu.separator
                , Menu.item (t C.undoLastDay) undoTermination |> Menu.withIcon Icon.undo
                ]

            else if ctx.can "employment.change" && e.status /= "terminated" && detail.terminationDate == "" then
                [ Menu.separator
                , Menu.item (t C.endEmployment) terminate |> Menu.danger
                ]

            else
                []
    in
    Menu.view toMsg
        [ Menu.label (t C.actions)
        , Menu.items (change ++ [ Menu.item (t C.historyCompare) (go (Route.EmployeeHistory e.id)) ] ++ preview ++ end)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        ]
        menu
