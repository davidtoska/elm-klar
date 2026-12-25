module Page.EventEdit.Rooms exposing
    ( Msg, State, Action(..)
    , init, setChosen, chosen, nameOf, sites, skipDates, sync, update, view, withClash
    )

{-| The room field of the event editor (N11a): a `TreeSelect.single` over Site > Floor > Room
(the person's own site open first, the rooms busy at the chosen time disabled with "Booked until
11:00"), drawn as an own control beside the form, and the answer to a 409 `roomBusy`: a panel with
the clashing dates and three choices, book the rooms on the free dates, use another room for the
whole series, or cancel.

@docs Msg, State, Action
@docs init, setChosen, chosen, nameOf, sites, skipDates, sync, update, view, withClash

-}

import Api exposing (Failure)
import Api.Rooms as Rooms exposing (Alternative, Clash, Room, Site)
import Copy.Rooms
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.TreeSelect as TreeSelect
import Time


type alias State =
    { picker : TreeSelect.State TreeSelect.Single String
    , tree : Remote (List Site)
    , window : String
    , clash : Maybe Clash
    , skip : List String
    }


type Msg
    = PickerMsg (TreeSelect.Msg String)
    | GotTree (Result Failure (List Site))
    | Retry
    | BookFree
    | UseAlternative String
    | CancelClash


{-| What the editor does after a choice in the clash panel: send the form again, or nothing.
-}
type Action
    = Stay
    | Resend


init : State
init =
    { picker = TreeSelect.init "event-room" TreeSelect.single
    , tree = Remote.NotAsked
    , window = ""
    , clash = Nothing
    , skip = []
    }


{-| The rooms of a stored event (one room is offered; the first is shown).
-}
setChosen : List String -> State -> State
setChosen ids state =
    { state | picker = TreeSelect.setValue Ids.string (List.head ids) state.picker, skip = [], clash = Nothing }


{-| The rooms to send: the picked room, never a site or a floor (`TreeSelect.leavesOnly`).
-}
chosen : State -> List String
chosen state =
    TreeSelect.value state.picker |> Maybe.map List.singleton |> Maybe.withDefault []


{-| A room by its name and site, once the rooms are here; until then by its id.
-}
nameOf : State -> String -> String
nameOf state id =
    Remote.toMaybe state.tree
        |> Maybe.withDefault []
        |> List.concatMap (\site -> List.concatMap .rooms site.floors |> List.filter (\room -> room.id == id) |> List.map (\room -> room.name ++ ", " ++ site.name))
        |> List.head
        |> Maybe.withDefault id


{-| The sites that have rooms, once the rooms are here.
-}
sites : State -> List { id : String, name : String }
sites state =
    Remote.toMaybe state.tree |> Maybe.withDefault [] |> List.map (\s -> { id = s.id, name = s.name })


skipDates : State -> List String
skipDates state =
    state.skip


{-| The refusal of a save, when it is a clash: the panel opens.
-}
withClash : Failure -> State -> State
withClash failure state =
    { state | clash = Rooms.clashOf failure }


{-| Asks for the rooms when the time the form shows has changed (`start`, `end`, `zone`).
-}
sync : String -> String -> String -> State -> ( State, Cmd Msg )
sync start end zone state =
    let
        key =
            start ++ "|" ++ end ++ "|" ++ zone
    in
    if start == "" || end == "" then
        ( { state | window = "", tree = Remote.NotAsked }, Cmd.none )

    else if start >= end then
        -- half-typed times: the rooms stay as they were until the window makes sense
        ( state, Cmd.none )

    else if key == state.window then
        ( state, Cmd.none )

    else
        ( { state | window = key, tree = Remote.refresh state.tree }
        , Rooms.tree { start = start, end = end, zone = zone } GotTree
        )


update : Msg -> State -> ( State, Cmd Msg, Action )
update msg state =
    case msg of
        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    TreeSelect.update inner state.picker

                changed =
                    TreeSelect.value picker /= TreeSelect.value state.picker
            in
            ( { state | picker = picker, skip = keepIf (not changed) state.skip }, Cmd.map PickerMsg cmd, Stay )

        GotTree result ->
            ( { state | tree = Remote.settle state.tree (Result.mapError Api.toProblem result) }, Cmd.none, Stay )

        Retry ->
            ( { state | window = "" }, Cmd.none, Stay )

        BookFree ->
            case state.clash of
                Just clash ->
                    ( { state | skip = clash.dates, clash = Nothing }, Cmd.none, Resend )

                Nothing ->
                    ( state, Cmd.none, Stay )

        UseAlternative id ->
            ( { state | picker = TreeSelect.setValue Ids.string (Just id) state.picker, skip = [], clash = Nothing }, Cmd.none, Resend )

        CancelClash ->
            ( { state | clash = Nothing, skip = [] }, Cmd.none, Stay )


keepIf : Bool -> List a -> List a
keepIf keep items =
    if keep then
        items

    else
        []


{-| The field, with the clash panel above it when the last save was refused.
-}
view : Settings -> Locale -> Time.Zone -> Maybe String -> State -> Html Msg
view settings locale zone problem state =
    Layout.stack [ Layout.gap 2 ]
        [ case state.clash of
            Just clash ->
                clashPanel settings locale state clash

            Nothing ->
                Html.text ""
        , TreeSelect.view PickerMsg
            [ TreeSelect.label (Locale.pick locale { en = "Room", nb = "Rom" })
            , TreeSelect.hint (Locale.pick locale { en = "Rooms that are taken at this time cannot be chosen.", nb = "Rom som er opptatt på dette tidspunktet kan ikke velges." })
            , TreeSelect.remote (Remote.map (List.map (siteNode locale zone)) state.tree)
            , TreeSelect.onRetry Retry
            , TreeSelect.leavesOnly
            , TreeSelect.clearable
            , TreeSelect.errorMaybe problem
            , TreeSelect.placeholder (Locale.pick locale { en = "No room", nb = "Ingen rom" })
            , TreeSelect.settings settings
            ]
            state.picker
        ]


clashPanel : Settings -> Locale -> State -> Clash -> Html Msg
clashPanel settings locale _ clash =
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ]
            (Copy.Rooms.takenOn locale (List.filterMap Date.fromIso clash.dates))
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            (Button.view [ Button.id "room-book-free", Button.onClick BookFree, Button.settings settings ]
                (Locale.pick locale { en = "Book the room on the free dates", nb = "Book rommet på de ledige dagene" })
                :: List.map (alternative settings locale) (List.take 3 clash.alternatives)
                ++ [ Button.view [ Button.id "room-clash-cancel", Button.onClick CancelClash, Button.settings settings ]
                        (Locale.pick locale { en = "Cancel", nb = "Avbryt" })
                   ]
            )
        ]


alternative : Settings -> Locale -> Alternative -> Html Msg
alternative settings locale room =
    Button.view [ Button.id ("room-use-" ++ room.id), Button.onClick (UseAlternative room.id), Button.settings settings ]
        (Locale.pick locale { en = "Use " ++ room.name ++ " for the whole series", nb = "Bruk " ++ room.name ++ " for hele serien" })


siteNode : Locale -> Time.Zone -> Site -> Picking.Node String
siteNode locale zone site =
    Picking.branch Ids.string
        ("~site:" ++ site.id)
        site.name
        (List.map (floorNode locale zone site) site.floors)


floorNode : Locale -> Time.Zone -> Site -> Rooms.Floor -> Picking.Node String
floorNode locale zone site floor =
    Picking.branch Ids.string
        ("~floor:" ++ site.id ++ ":" ++ String.fromInt floor.floor)
        (Locale.pick locale { en = "Floor " ++ String.fromInt floor.floor, nb = String.fromInt floor.floor ++ ". etasje" })
        (List.map (roomNode locale zone) floor.rooms)


roomNode : Locale -> Time.Zone -> Room -> Picking.Node String
roomNode locale zone room =
    let
        seats =
            String.fromInt room.capacity ++ Locale.pick locale { en = " seats", nb = " plasser" }

        features =
            String.join ", " (seats :: room.features)

        node =
            Picking.leaf Ids.string room.id room.name
                |> Picking.withKeywords room.features
    in
    case room.busyUntilMs of
        Just until ->
            node
                |> Picking.withDescription (Locale.pick locale { en = "Booked until ", nb = "Booket til " } ++ clock zone until)
                |> Picking.disabled

        Nothing ->
            Picking.withDescription
                (if room.policy == "approval" then
                    features ++ Locale.pick locale { en = " - needs approval", nb = " - krever godkjenning" }

                 else
                    features
                )
                node


clock : Time.Zone -> Int -> String
clock zone ms =
    let
        at =
            Time.millisToPosix ms

        two n =
            String.padLeft 2 '0' (String.fromInt n)
    in
    two (Time.toHour zone at) ++ ":" ++ two (Time.toMinute zone at)
