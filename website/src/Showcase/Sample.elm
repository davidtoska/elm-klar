module Showcase.Sample exposing
    ( categoryPaths
    , cities
    , countries
    , countryName
    , customers
    , now
    , orderById
    , orders
    , ownerName
    , owners
    , products
    , settings
    , today
    , warehouseName
    , warehouses
    )

{-| Deterministic local fixtures for isolated component demonstrations.
These values have no transport, API or persistence role. Real consumers own
their data and HTTP boundaries under apps/.
-}

import Dict exposing (Dict)
import Klar.Date exposing (Date)
import Klar.Settings as Settings exposing (Settings)
import Showcase.Fixture.Generate as Generate
import Showcase.Fixture.Types exposing (Country, CountryCode, Order, OrderId, OwnerId, Product, Warehouse, WarehouseId, orderIdText)
import Time


{-| The gallery pretends it is this day, so relative dates stay stable.
-}
today : Date
today =
    Generate.today


now : Time.Posix
now =
    Generate.now


{-| The settings of the pretend day: UTC, with the time now on `today` at 10:00. Give
them to the components that mark today or count from it (`DatePicker.settings`).
-}
settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc |> Settings.withNow now


{-| 3 000 orders. Computed once.
-}
orders : List Order
orders =
    Generate.orders 3000


orderIndex : Dict String Order
orderIndex =
    orders |> List.map (\o -> ( orderIdText o.id, o )) |> Dict.fromList


orderById : OrderId -> Maybe Order
orderById id =
    Dict.get (orderIdText id) orderIndex


{-| 420 company names, all different: for selects that must stay fast with many
options.
-}
customers : List String
customers =
    Generate.customers


countries : List Country
countries =
    Generate.countries


cities : List String
cities =
    Generate.cities


{-| The names of the owners. An order holds an `OwnerId`; `ownerName` turns it into
this name.
-}
owners : List String
owners =
    List.map .name Generate.owners


ownerName : OwnerId -> String
ownerName id =
    Showcase.Fixture.Types.ownerName Generate.owners id


countryName : CountryCode -> String
countryName code =
    Showcase.Fixture.Types.countryName countries code


warehouseName : WarehouseId -> String
warehouseName id =
    Showcase.Fixture.Types.warehouseName warehouses id


warehouses : List Warehouse
warehouses =
    Generate.warehouses


{-| 1 500 products.
-}
products : List Product
products =
    Generate.products 1500


{-| The distinct category paths of the products, such as
`[ "Hardware", "Fasteners", "Bolts" ]`, in alphabetical order: a three-level
hierarchy for tree views.
-}
categoryPaths : List (List String)
categoryPaths =
    products
        |> List.map .category
        |> List.map (\path -> ( String.join "/" path, path ))
        |> Dict.fromList
        |> Dict.values
        |> List.sortBy (String.join "/")
