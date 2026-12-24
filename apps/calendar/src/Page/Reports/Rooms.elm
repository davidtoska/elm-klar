module Page.Reports.Rooms exposing (Model, Msg, addressChanged, enter, init, update, view)

{-| The use of the rooms (screen 19, N18b), for those who may read reports: by weekday and hour, by
site and by room, as a share of the working hours of each site.
-}

import Api.Reports as Reports exposing (Room, Rooms)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Reports as Copy
import Html exposing (Html)
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote
import Klar.Table as Table
import Page.Reports.HeatMap as HeatMap
import Page.Reports.Shell as Shell


type alias Model =
    Shell.Model Rooms


type alias Msg =
    Shell.Msg Rooms


report : Shell.Report Rooms
report =
    { name = "rooms", parameter = "site", decoder = Reports.rooms }


init : Model
init =
    Shell.init report (Table.columnId "used")


enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key =
    Shell.enter ctx key report


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key =
    Shell.addressChanged ctx key report


update : Nav.Key -> Msg -> Model -> ( Model, Cmd Msg )
update key =
    Shell.update key report


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Shell.view ctx
        report
        { title = Copy.roomsTitle l
        , subtitle = Copy.roomsSubtitle l
        , choice = Copy.site l
        , all = Copy.allSites l
        , choices = .choices >> List.map (\site -> ( site.id, site.name ))
        , csvLink = Copy.roomsCsv l
        , body =
            \found ->
                [ Layout.grid [ Layout.minColumn 320, Layout.gap 4 ]
                    [ Card.view [] [ HeatMap.view ctx "rooms-report-heat" found.heat ]
                    , Card.view []
                        [ Chart.bar
                            [ Chart.id "rooms-report-sites"
                            , Chart.title (Copy.sitesChart l)
                            , Chart.description (Copy.roomsSubtitle l)
                            , Chart.categories (List.map .name found.sites)
                            , Chart.horizontal
                            , Chart.valueLabels
                            , Chart.valueFormat (Format.percent l 0)
                            , Chart.includeZero
                            , Chart.emptyText (Copy.noRooms l)
                            , Chart.settings ctx.settings
                            ]
                            [ Chart.series (Copy.share l) (List.map .utilisation found.sites) ]
                        ]
                    ]
                , Table.view Shell.tableMsg (tableAttributes ctx found.rooms) model.table
                ]
        }
        model


tableAttributes : Context -> List Room -> List (Table.Attribute String Room Msg)
tableAttributes ctx rooms =
    let
        l =
            Context.locale ctx

        id =
            Table.columnId

        hours get =
            get >> (\minutes -> toFloat minutes / 60)
    in
    [ Table.columns
        [ Table.text (id "room") (Copy.room l) .name []
        , Table.text (id "site") (Copy.site l) .site []
        , Table.float (id "booked") (Copy.booked l) 1 (hours .bookedMinutes) [ Table.footerSum ]
        , Table.float (id "bookable") (Copy.bookable l) 1 (hours .bookableMinutes) [ Table.footerSum ]
        , Table.progress (id "used") (Copy.used l) (.utilisation >> (*) 100) []
        , Table.int (id "bookings") (Copy.bookings l) .bookings [ Table.footerSum ]
        , Table.float (id "attendees") (Copy.attendees l) 1 .attendees []
        , Table.int (id "capacity") (Copy.capacity l) .capacity []
        , Table.int (id "declined") (Copy.declined l) .declined [ Table.footerSum ]
        , Table.int (id "released") (Copy.released l) .released [ Table.footerSum ]
        ]
    , Table.remote (Remote.Loaded rooms)
    , Table.rowId Ids.string .id
    , Table.ariaLabel (Copy.roomsTitle l)
    , Table.searchable
    , Table.settings ctx.settings
    ]
