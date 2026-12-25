module Page.EmployeeJob exposing (view)

{-| The Job and pay tab of a record: the current pay, then the dated job and pay records.
The tables' states and messages stay with the record page.
-}

import Api.Employee exposing (Records)
import Context exposing (Context)
import Copy
import Copy.Employee as C
import Copy.Labels as Labels
import Copy.Leave as L
import Html exposing (Html)
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Page.EmployeePay as EmployeePay
import Ui


type alias Config msg =
    { job : Table.Msg -> msg, pay : Table.Msg -> msg, onRetry : msg, money : Maybe Int -> Maybe String -> String }


view : Context -> Config msg -> { jobTable : Table.State Int, payTable : Table.State Int, records : Remote Records } -> List (Html msg)
view ctx config model =
    let
        t =
            Ui.t ctx

        list =
            DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]

        state r =
            C.recordState r.state (Ui.lang ctx)
    in
    (Remote.toMaybe model.records |> Maybe.map (EmployeePay.view ctx) |> Maybe.withDefault [])
        ++ [ Card.view [ Card.title (t C.jobHistory) ]
                [ case Remote.map .job model.records of
                    Remote.Loaded Nothing ->
                        list [ Ui.restricted ctx (t C.jobHistory) "employment.viewAll" ]

                    remote ->
                        Table.view config.job
                            [ Table.rowId Ids.int .id
                            , Table.rowLabel (.effectiveFrom >> Ui.day ctx)
                            , Table.remote (Remote.map (Maybe.withDefault []) remote)
                            , Table.columns
                                [ Table.text (Table.columnId "from") (t C.recordFrom) .effectiveFrom [ Table.cell (\r -> Html.text (Ui.day ctx r.effectiveFrom)), Table.width 120 ]
                                , Table.text (Table.columnId "title") (t Copy.jobTitle) .title []
                                , Table.text (Table.columnId "department") (t Copy.departmentName) .departmentName []
                                , Table.text (Table.columnId "manager") (t Copy.manager) .managerName []
                                , Table.text (Table.columnId "reason") (t C.recordReason) (.reason >> Labels.reasonLabel (Ui.lang ctx)) []
                                , Table.text (Table.columnId "state") (t Copy.status) state []
                                ]
                            , Table.settings ctx.settings
                            , Table.onRetry config.onRetry
                            , Table.ariaLabel (t C.jobHistory)
                            , Table.emptyState [ EmptyState.title (t Copy.noHistory) ]
                            ]
                            model.jobTable
                ]
           , Card.view [ Card.title (t C.payHistory) ]
                [ case Remote.map .pay model.records of
                    Remote.Loaded Nothing ->
                        list [ Ui.restricted ctx (t Copy.salary) "compensation.viewAll" ]

                    remote ->
                        Table.view config.pay
                            [ Table.rowId Ids.int .id
                            , Table.rowLabel (.effectiveFrom >> Ui.day ctx)
                            , Table.remote (Remote.map (Maybe.withDefault []) remote)
                            , Table.columns
                                [ Table.text (Table.columnId "from") (t C.recordFrom) .effectiveFrom [ Table.cell (\r -> Html.text (Ui.day ctx r.effectiveFrom)), Table.width 120 ]
                                , Table.text (Table.columnId "salary") (t Copy.salary) (\r -> config.money (Just r.salaryMinor) (Just r.currency)) []
                                , Table.text (Table.columnId "bonus") (t Copy.bonus) (\r -> String.fromInt r.bonusPercent ++ " %") []
                                , Table.text (Table.columnId "reason") (t C.recordReason) (.reason >> Labels.reasonLabel (Ui.lang ctx)) []
                                , Table.text (Table.columnId "state") (t Copy.status) state []
                                ]
                            , Table.settings ctx.settings
                            , Table.onRetry config.onRetry
                            , Table.ariaLabel (t C.payHistory)
                            , Table.emptyState [ EmptyState.title (t Copy.noHistory) ]
                            ]
                            model.payTable
                ]
           ]
