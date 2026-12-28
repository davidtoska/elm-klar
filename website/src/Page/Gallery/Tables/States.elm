module Page.Gallery.Tables.States exposing (Demo, Mode(..), choose, describe, init, picker, pickerFor, remote, retryDone, retrying)

{-| The six states of a `Remote` that a table page shows, behind one picker: data,
loading, failed, empty, refreshing and old. The pretend backend is down on
purpose, so "Try again" shows loading (or refreshing) for a moment and the same
failure again.
-}

import Html exposing (Html)
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Page.Gallery.DataDisplay.Pretend as Pretend


type Mode
    = Data
    | Loading
    | Failed
    | Empty
    | Refreshing
    | Old


{-| The state that is picked and whether a retry is under way.
-}
type alias Demo =
    { mode : Mode
    , retrying : Bool
    }


init : Demo
init =
    { mode = Data, retrying = False }


choose : String -> Demo -> Demo
choose value demo =
    { demo | mode = fromValue value, retrying = False }


retrying : Demo -> Demo
retrying demo =
    { demo | retrying = True }


retryDone : Demo -> Demo
retryDone demo =
    { demo | retrying = False }


{-| What the table is given for the picked state, from the data it would show.
-}
remote : Locale -> Demo -> a -> a -> Remote a
remote locale demo empty rows =
    case demo.mode of
        Data ->
            Remote.Loaded rows

        Loading ->
            Remote.Loading

        Failed ->
            Pretend.down locale demo.retrying

        Empty ->
            Remote.Loaded empty

        Refreshing ->
            Pretend.refreshing rows

        Old ->
            Pretend.old demo.retrying rows


describe : Mode -> String
describe mode =
    case mode of
        Data ->
            "Data: Remote.Loaded with the rows."

        Loading ->
            "Loading: Remote.Loading shows skeleton rows under the header."

        Failed ->
            "Failed: Remote.Failed with Table.onRetry. Try again shows loading for a moment, and the service is still down."

        Empty ->
            "Empty: Remote.Loaded with no rows shows the empty state."

        Refreshing ->
            "Refreshing: Remote.refresh keeps the rows and dims them while a new copy is on its way."

        Old ->
            "Old data: the last refresh failed (Remote.refreshWith with an Err), so the rows stay, with the time they were loaded and Try again."


{-| The picker, for a page that draws it once. Its id comes from its label.
-}
picker : (String -> msg) -> Mode -> Html msg
picker onPick mode =
    SegmentedControl.view (pickerAttributes onPick mode)


{-| The picker with an id of its own, for a page that draws several of them
(the ids of their radio groups and labels must not repeat).
-}
pickerFor : String -> (String -> msg) -> Mode -> Html msg
pickerFor id onPick mode =
    SegmentedControl.view (SegmentedControl.id id :: pickerAttributes onPick mode)


pickerAttributes : (String -> msg) -> Mode -> List (SegmentedControl.Attribute String msg)
pickerAttributes onPick mode =
    [ SegmentedControl.label "State of the data"
    , SegmentedControl.labelHidden
    , SegmentedControl.options (List.map (\m -> SegmentedControl.option (toValue m) (title m)) all)
    , SegmentedControl.selected (toValue mode)
    , SegmentedControl.onChange onPick
    ]


all : List Mode
all =
    [ Data, Loading, Failed, Empty, Refreshing, Old ]


title : Mode -> String
title mode =
    case mode of
        Data ->
            "Data"

        Loading ->
            "Loading"

        Failed ->
            "Failed"

        Empty ->
            "Empty"

        Refreshing ->
            "Refreshing"

        Old ->
            "Old data"


toValue : Mode -> String
toValue mode =
    case mode of
        Data ->
            "data"

        Loading ->
            "loading"

        Failed ->
            "failed"

        Empty ->
            "empty"

        Refreshing ->
            "refreshing"

        Old ->
            "old"


fromValue : String -> Mode
fromValue value =
    List.filter (\m -> toValue m == value) all |> List.head |> Maybe.withDefault Data
