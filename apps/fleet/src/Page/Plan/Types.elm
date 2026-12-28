module Page.Plan.Types exposing (Day, Model, Msg(..), currentDepot, editsDepot, planPath, shiftDay)

{-| The model and messages of the day plan, apart so that the view can read them.
-}

import Api
import Api.Routes as Routes
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Table as Table
import Klar.Toast as Toast
import Page.Plan.Cards exposing (Outcome)
import Ui.DayControls as DayControls
import Ui.MoveStops as MoveStops
import Ui.NewRoute as NewRoute


type alias Day =
    { depotId : Int
    , routes : List Routes.Row
    , unplanned : List Api.Order
    , total : Int
    , vehicles : List NewRoute.Crew
    , drivers : List NewRoute.Crew
    }


type alias Model =
    { openings : KlarApi.Keys
    , keys : KlarApi.Keys
    , date : String
    , wanted : Maybe Int
    , depotIds : List Int
    , ui : String
    , controls : DayControls.Model
    , newRoute : NewRoute.Model
    , depots : Remote (List Api.Depot)
    , depot : Select.State Int
    , day : Remote Day
    , pool : Table.State Int
    , target : Select.State Int
    , build : ConfirmDialog.State
    , publish : ConfirmDialog.State
    , outcome : Maybe Outcome
    , failed : Maybe Remote.Problem
    , toasts : Toast.State Msg
    , move : MoveStops.Model
    , queue : List Int
    , version : Int
    , busy : Bool
    }


type Msg
    = GotDepots (Result Remote.Problem (List Api.Depot))
    | GotDay Int (Result Remote.Problem Day)
    | Reload
    | DepotMsg (Select.Msg Int)
    | PoolMsg Table.Msg
    | TargetMsg (Select.Msg Int)
    | AskBuild
    | BuildMsg ConfirmDialog.Msg
    | RunBuild
    | GotBuild (KlarApi.Reply Outcome)
    | AskPublish
    | PublishMsg ConfirmDialog.Msg
    | RunPublish
    | GotPublish (KlarApi.Reply Outcome)
    | CancelDialogs
    | AddSelected
    | GotInsert Int String (KlarApi.Reply ( Int, Int ))
    | MoveClick Int
    | GotMoveDetail Int (Result Remote.Problem Routes.Detail)
    | MoveMsg MoveStops.Msg
    | MoveCancel
    | ControlsMsg DayControls.Msg
    | NewRouteMsg NewRoute.Msg
    | OpenNewRoute
    | NewRouteCancel
    | SavedUi (KlarApi.Reply String)
    | ToastMsg Toast.Msg
    | Dismiss
    | Focused


currentDepot : Model -> Maybe Int
currentDepot model =
    case Select.value model.depot of
        Just d ->
            Just d

        Nothing ->
            model.wanted


editsDepot : Model -> Maybe Int -> Bool
editsDepot model depot =
    List.isEmpty model.depotIds || (Maybe.map (\d -> List.member d model.depotIds) depot |> Maybe.withDefault False)


planPath : String -> Maybe Int -> String
planPath day depot =
    "/plan/" ++ day ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault "")


shiftDay : Int -> String -> String
shiftDay days date =
    Date.fromIso date |> Maybe.map (Date.addDays days >> Date.toIso) |> Maybe.withDefault date
