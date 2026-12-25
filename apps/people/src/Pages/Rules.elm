module Pages.Rules exposing (key, requires)

{-| What holds for an address before its page runs: the permission it needs and the key that
tells the shell whether two addresses are the same page.
-}

import Route exposing (Route)


{-| The permission a route needs; a person without it sees No access.
-}
requires : (String -> Bool) -> Route -> Maybe String
requires can route =
    case route of
        Route.Audit ->
            Just "audit.view"

        Route.ReportWorkforce ->
            Just "reports.view"

        Route.ReportAbsence ->
            Just "reports.view"

        Route.ReportEquality ->
            Just "reports.compensation"

        Route.PrintEquality _ ->
            Just "reports.compensation"

        Route.Documents ->
            Just "documents.manage"

        Route.Pay ->
            Just "compensation.viewAll"

        Route.PayBands ->
            Just "compensation.viewAll"

        Route.PayRound _ ->
            -- A manager fills the sheets of the people below; the server draws the line.
            if can "employment.propose" then
                Nothing

            else
                Just "reports.compensation"

        Route.AdminUsers ->
            Just "users.manage"

        Route.AdminRoles _ ->
            Just "roles.manage"

        Route.EmployeeChange _ ->
            -- Whoever may not change a job may still propose it, or change the pay.
            if can "employment.propose" || can "compensation.change" then
                Nothing

            else
                Just "employment.change"

        Route.NewHire ->
            Just "employee.create"

        Route.Leave ->
            Just "leave.request"

        Route.LeaveNew ->
            Just "leave.request"

        Route.AbsenceNew Nothing ->
            Just "leave.request"

        Route.AbsenceNew (Just _) ->
            Just "leave.approve"

        Route.LeaveCalendar ->
            Just "calendar.view"

        Route.LeavePolicies ->
            Just "leave.manage"

        Route.LeaveBalances ->
            Just "leave.viewAll"

        Route.LeaveEdit _ ->
            Just "leave.request"

        Route.Reviews ->
            Just "reviews.participate"

        Route.ReviewForm _ ->
            Just "reviews.participate"

        Route.Checklists ->
            Just "checklists.work"

        Route.Checklist _ ->
            Just "checklists.work"

        Route.ReviewCycleNew ->
            Just "reviews.manage"

        Route.ReviewCycle _ ->
            Just "reviews.manage"

        Route.ReviewCycleEdit _ ->
            Just "reviews.manage"

        Route.Calibration _ ->
            Just "reviews.manage"

        _ ->
            Nothing


{-| The kind of page, for `AppShell.pageKey`: the tabs of one employee share a key.
-}
key : Route -> String
key route =
    case route of
        Route.Employee id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeJob id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeActivity id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeLeave id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeReviews id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeDocuments id ->
            "employee/" ++ String.fromInt id

        Route.EmployeeEdit id ->
            "employee-edit/" ++ String.fromInt id

        Route.EmployeeChange id ->
            "employee-change/" ++ String.fromInt id

        _ ->
            Route.href route
