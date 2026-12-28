module Klar.Internal.Pagination exposing (Attribute(..), Config, configure, lowerBound)

{-| The attributes of `Klar.Pagination`, kept here so that `Klar.Table` can set one
that the public module does not offer: `lowerBound`.

`Klar.Pagination` re-exports `Attribute` as an alias, so the constructor stays out of
the public API and the application still names the type `Pagination.Attribute`.

-}

import Html exposing (Html)
import Klar.Locale as Locale exposing (Locale)


{-| A setting of a pagination.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


{-| `lowerBound`: the total is the least there can be, not the count (a server that
does not count its rows). Then no page is called the last one, the row of pages ends
in a gap after the highest page known to exist, and "Go to page" has no maximum.
-}
type alias Config msg =
    { onPage : Maybe (Int -> msg)
    , onPageSize : Maybe (Int -> msg)
    , pageSizes : List Int
    , compact : Bool
    , jumpToPage : Bool
    , siblings : Int
    , disabled : Bool
    , id : String
    , ariaLabel : Maybe String
    , locale : Locale
    , summary : Maybe (List (Html msg))
    , rangeText : Maybe (Int -> Int -> Int -> String)
    , lowerBound : Bool
    }


{-| The attributes folded over the defaults; later ones win.
-}
configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { onPage = Nothing
        , onPageSize = Nothing
        , pageSizes = [ 10, 25, 50, 100 ]
        , compact = False
        , jumpToPage = False
        , siblings = 1
        , disabled = False
        , id = "klar-pagination"
        , ariaLabel = Nothing
        , locale = Locale.default
        , summary = Nothing
        , rangeText = Nothing
        , lowerBound = False
        }
        attributes


{-| The total given to `view` is a lower bound: more items may follow it. Used by
`Klar.Table` for a server that does not count (`server { total = Nothing }`), where the
total is the rows up to the page plus one. The range reads "1–50 of more than 50"
(a custom `rangeText` cannot say "more than", so it is not used), "Last page" is
`aria-disabled`, and "Go to page" takes any page from 1 up.
-}
lowerBound : Attribute msg
lowerBound =
    Attribute (\config -> { config | lowerBound = True })
