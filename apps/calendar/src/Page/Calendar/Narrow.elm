module Page.Calendar.Narrow exposing (Model, Msg, Out(..), close, columns, init, isNarrow, isOpen, measure, open, opener, state, subscriptions, update)

{-| The calendar on a small window: how many days the grid has room for, and the drawer that holds
the mini month and the lists of calendars, which stand in the sidebar on a wide one.

Below 700 pixels a week is three days, below 480 pixels it is one. A window that has not been
measured counts as wide.

-}

import Browser.Dom
import Browser.Events
import Klar.Drawer as Drawer
import Task


type alias Model =
    { width : Int
    , drawer : Drawer.State
    }


type Msg
    = Sized Int
    | DrawerMsg Drawer.Msg


{-| `Reshaped`: the grid has room for another number of days than before.
-}
type Out
    = Same
    | Reshaped


opener : String
opener =
    "open-calendars"


init : Model
init =
    { width = 0, drawer = Drawer.init "calendars-drawer" }


measure : Cmd Msg
measure =
    Task.perform (\v -> Sized (round v.viewport.width)) Browser.Dom.getViewport


subscriptions : Sub Msg
subscriptions =
    Browser.Events.onResize (\width _ -> Sized width)


isNarrow : Model -> Bool
isNarrow model =
    columns model < 7


{-| The most days a week has on this window: 7, 3 or 1.
-}
columns : { a | width : Int } -> Int
columns { width } =
    if width == 0 || width >= 700 then
        7

    else if width >= 480 then
        3

    else
        1


isOpen : Model -> Bool
isOpen model =
    Drawer.isOpen model.drawer


open : Model -> ( Model, Cmd Msg )
open model =
    Drawer.open opener model.drawer |> Tuple.mapBoth (\drawer -> { model | drawer = drawer }) (Cmd.map DrawerMsg)


close : Model -> ( Model, Cmd Msg )
close model =
    if isOpen model then
        Drawer.close model.drawer |> Tuple.mapBoth (\drawer -> { model | drawer = drawer }) (Cmd.map DrawerMsg)

    else
        ( model, Cmd.none )


{-| What `Drawer.view` needs.
-}
state : Model -> { drawer : Drawer.State, toMsg : Drawer.Msg -> Msg }
state model =
    { drawer = model.drawer, toMsg = DrawerMsg }


update : Msg -> Model -> ( Model, Cmd Msg, Out )
update msg model =
    case msg of
        Sized width ->
            let
                next =
                    { model | width = width }

                ( closed, cmd ) =
                    if isNarrow next then
                        ( next, Cmd.none )

                    else
                        close next
            in
            ( closed
            , cmd
            , if columns next == columns model then
                Same

              else
                Reshaped
            )

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Same ))
