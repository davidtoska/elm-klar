module Page.Roadmap.Tabs exposing (view)

{-| The switch between the two views of a roadmap; each is an address of its own.
-}

import Copy.Roadmap as T
import Html exposing (Html)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Route exposing (ProjectsTarget(..))


view : Settings -> (ProjectsTarget -> msg) -> String -> ProjectsTarget -> Html msg
view settings onSwitch key current =
    let
        l =
            Settings.locale settings
    in
    SegmentedControl.view
        [ SegmentedControl.options
            [ SegmentedControl.option (ProjectsRoadmap key) (T.asList l)
            , SegmentedControl.option (ProjectsSchedule key) (T.asSchedule l)
            ]
        , SegmentedControl.selected current
        , SegmentedControl.onChange onSwitch
        , SegmentedControl.label (T.viewLabel l)
        , SegmentedControl.labelHidden
        , SegmentedControl.id "roadmap-view"
        , SegmentedControl.settings settings
        ]
