module Page.Dispatch.Types exposing (Action(..), Answer, Model, Msg(..), Section(..), dispatchPath, editsDepot, shiftDay)

{-| The model and messages of the dispatch board, apart so that the view can read them.
-}

import Api exposing (Failure)
import Api.Board as Board
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date
import Klar.Drawer as Drawer
import Klar.Kanban as Kanban
import Klar.Remote exposing (Remote)
import Klar.Select as Select
import Klar.Tabs as Tabs
import Klar.Toast as Toast
import Page.Dispatch.Lane exposing (Lane)
import Ui
import Ui.DayControls as DayControls


type Section
    = RoutesTab
    | OrdersTab


{-| What a move on board B asks of the server, one request each. The routes and the order are ids.
-}
type Action
    = Insert Int Int
    | Split Int Int Int
    | Remove Int Int


{-| The version of the route the move left behind (what an Undo is sent against), and for an insert the
position, the added minutes and the late stops; zeros for the other actions.
-}
type alias Answer =
    { version : Int, position : Int, addedMin : Int, late : Int }


type alias Model =
    { seed : String
    , counter : Int
    , attempt : Ui.Attempt
    , date : String
    , wanted : Maybe Int
    , depotIds : List Int
    , controls : DayControls.Model
    , depots : Remote (List Api.Depot)
    , depot : Select.State Int
    , data : Remote Board.Data
    , tabs : Tabs.State Section
    , routes : Lane Board.Route
    , orders : Lane Api.Order
    , menu : ContextMenu.State Int
    , drawer : Drawer.State
    , opened : Maybe Int
    , toasts : Toast.State Msg
    }


type Msg
    = GotDepots (Result Failure (List Api.Depot))
    | GotBoard Bool (Result Failure Board.Data)
    | Reload
    | DepotMsg (Select.Msg Int)
    | ControlsMsg DayControls.Msg
    | TabsMsg (Tabs.Msg Section)
    | RoutesBoard Kanban.Msg
    | OrdersBoard Kanban.Msg
    | SavedRoute Int (Result Failure Int)
    | SavedOrder Int (Result Failure Answer)
    | RetryRoute Int
    | RetryOrder Int
    | OpenCard Int
    | OpenOrder Int
    | MenuMsg (ContextMenu.Msg Int)
    | DrawerMsg Drawer.Msg
    | CloseDrawer
    | GoTo String
    | Undo Action Int
    | GotUndo Action (Result Failure Answer)
    | ToastMsg Toast.Msg


dispatchPath : String -> Maybe Int -> String
dispatchPath day depot =
    "/dispatch/" ++ day ++ (Maybe.map (\d -> "?depot=" ++ String.fromInt d) depot |> Maybe.withDefault "")


{-| A person without depots of their own works on every depot.
-}
editsDepot : List Int -> Maybe Int -> Bool
editsDepot depotIds depot =
    List.isEmpty depotIds || (Maybe.map (\d -> List.member d depotIds) depot |> Maybe.withDefault False)


shiftDay : Int -> String -> String
shiftDay days date =
    Date.fromIso date |> Maybe.map (Date.addDays days >> Date.toIso) |> Maybe.withDefault date
