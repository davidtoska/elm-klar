module Klar.Chart.Types exposing (..)

{-| Internal chart data, configuration, axis and prepared-geometry contracts; no chart rendering.
-}

import Array exposing (Array)
import Klar.Date exposing (Date)
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Tone(..))
import Time


type Series
    = Series
        { name : String
        , values : List (Maybe Float)
        , color : Maybe Int
        , tone : Maybe Tone
        , dashed : Bool
        , kind : SeriesKind
        , secondary : Bool
        }


{-| How a series is drawn in a combo chart.
-}
type SeriesKind
    = AsLine
    | AsBars


type Point
    = Point
        { x : Float
        , y : Float
        , size : Maybe Float
        , label : Maybe String
        }


type PointSeries
    = PointSeries
        { name : String
        , points : List Point
        , color : Maybe Int
        , tone : Maybe Tone

        -- joined by a line in the order given (`Chart.joined`)
        , joined : Bool

        -- the point labels drawn beside the points (`Chart.labelled`)
        , labelled : Bool
        }


type Grid
    = Grid
        { rows : List String
        , columns : List String
        , cells : List (List (Maybe Float))
        }


type Segment
    = Segment
        { label : String
        , value : Float
        , color : Maybe Int
        , tone : Maybe Tone
        }


type Attribute msg
    = Attribute (Config msg -> Config msg)


type State
    = Ready
    | Busy
    | Failed Problem


type alias Config msg =
    { title : Maybe String
    , description : Maybe String
    , ariaLabel : Maybe String
    , categories : List String
    , dates : List Date
    , times : List Time.Posix
    , height : Maybe Int
    , width : Maybe Int
    , area : Bool
    , pointsOnHover : Bool
    , stacked : Bool
    , horizontal : Bool
    , valueLabels : Bool
    , legend : Maybe Bool
    , yMin : Maybe Float
    , yMax : Maybe Float
    , includeZero : Bool
    , valueFormat : Maybe (Float -> String)
    , unit : String
    , locale : Locale
    , settings : Settings
    , tone : Maybe Tone
    , busy : Bool
    , failure : Maybe Problem
    , freshness : Freshness
    , fromRemote : Bool
    , onRetry : Maybe msg
    , onSelect : Maybe (Int -> msg)
    , id : Maybe String
    , emptyText : Maybe String
    , centerLabel : Maybe String
    , centerCaption : Maybe String
    , thresholds : List Zone
    , rangeMin : Maybe Float
    , rangeMax : Maybe Float
    , maxLabels : Maybe Int
    , secondaryUnit : String
    , secondaryValueFormat : Maybe (Float -> String)
    , secondaryYMin : Maybe Float
    , secondaryYMax : Maybe Float
    , xAxisLabel : Maybe String
    , yAxisLabel : Maybe String
    , xMin : Maybe Float
    , xMax : Maybe Float
    , xValueFormat : Maybe (Float -> String)
    , sizeLabel : Maybe String
    , reference : Maybe Reference
    , annotations : List Annotation
    }


{-| A zone of a gauge, meter or heat map (`Chart.thresholds`): the values up to
`upTo` are in it; `label` names it (empty for no name).
-}
type alias Zone =
    { upTo : Float
    , label : String
    , tone : Tone
    }


{-| A marker at a point of the category or time axis (`Chart.annotationAt`,
`Chart.annotationOn`): a vertical line through the plot with a short label.
-}
type Annotation
    = Annotation { at : AnnotationAt, label : String }


{-| Where an annotation sits: at a moment (a `times` or `dates` axis) or at a category.
-}
type AnnotationAt
    = AtMoment Time.Posix
    | AtCategory String


{-| A reference line across the plot at a value on the value axis (`Chart.referenceLine`).
-}
type alias Reference =
    { value : Float
    , label : String
    }


type alias Texts =
    { noData : String
    , loading : String
    , line : String
    , bar : String
    , donut : String
    , gauge : String
    , meter : String
    , sparkline : String
    , combo : String
    , scatter : String
    , heatmap : String
    , x : String
    , y : String
    , label : String
    , size : String
    , series : String
    , row : String
    , column : String
    , cell : String
    , category : String
    , value : String
    , share : String
    , total : String
    , other : String
    , tableTruncated : Int -> String
    , tableShowMore : Int -> String
    , tableRowsFrom : Int -> Int -> String
    , seriesCount : Int -> String
    , pointCount : Int -> String
    , segmentCount : Int -> String
    , of_ : String
    , low : String
    , high : String
    , last : String
    , from_ : String
    , to_ : String
    , noValue : String
    , keysHint : String
    }


type alias PSeries =
    { name : String
    , values : Array (Maybe Float)
    , cls : String

    -- the marker shape class of the series (Colors.shapeClass), its second cue beside the color
    , shape : String
    , dashed : Bool
    }


type alias Prepared =
    { n : Int
    , cats : Array String
    , short : Array String
    , series : List PSeries
    }


type alias Axis =
    { lo : Float
    , hi : Float
    , ticks : List Float
    , decimals : Int
    }


type alias LegendItem msg =
    { label : String
    , cls : String

    -- the marker shape class drawn in the swatch, "" for none (bars, slices)
    , shape : String
    , detail : String
    , dashed : Bool
    , select : Maybe msg
    }


type alias Piece =
    { series : PSeries
    , index : Int
    , value : Float
    , from : Float
    , to : Float
    , outer : Bool
    }


type alias Slice =
    { label : String
    , value : Float
    , color : Maybe Int
    , tone : Maybe Tone

    -- the position in the list of segments; Nothing for "Other"
    , index : Maybe Int
    }


type Data
    = Data { categories : List String, dates : List Date, times : List Time.Posix, series : List Series }
