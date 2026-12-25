module Page.Rooms.Print exposing (Model, Msg, enter, init, update, view)

{-| The door sign of a room (screen 23, N11b): its name, its seats and the bookings of one day in the
time of its site, on paper. It is drawn without the app shell and in light mode.
-}

import Api exposing (Failure)
import Api.Occurrences exposing (Mask(..))
import Api.RoomRecords as Records exposing (Booking, Detail)
import Context exposing (Context, Out(..))
import Copy.Admin
import Copy.RoomRecords as Copy
import Copy.Rooms
import Dict
import Html exposing (Html)
import Html.Attributes as Attributes
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Page.EventEdit.Wall exposing (queryPairs)
import Page.Status as Status


type alias Model =
    { id : String, date : Maybe Date, detail : Remote Detail, table : Table.State String }


type Msg
    = Got (Result Failure Detail)
    | Retry
    | TableMsg Table.Msg
    | Print


init : Model
init =
    { id = "", date = Nothing, detail = Remote.NotAsked, table = Table.init "door-sign" }


enter : String -> String -> ( Model, Cmd Msg )
enter id query =
    let
        date =
            Dict.fromList (queryPairs query) |> Dict.get "date" |> Maybe.andThen Date.fromIso
    in
    ( { init | id = id, date = date, detail = Remote.Loading }, Records.detail id date Got )


update : Msg -> Model -> ( Model, Cmd Msg, List Out )
update msg model =
    case msg of
        Got result ->
            ( { model | detail = Remote.settle model.detail (Result.mapError Api.toProblem result) }, Cmd.none, [] )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, Records.detail model.id model.date Got, [] )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, [] ))

        Print ->
            ( model, Cmd.none, [ PrintPage ] )


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = "#/rooms/list", label = Copy.back (Context.locale ctx) } model.detail (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.container [ Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 5 ]
            (RemoteView.view [ RemoteView.id "door-sign-read", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (\{ room, date, bookings } ->
                    [ Html.div [ Attributes.class "print-hide" ]
                        [ Button.view [ Button.primary, Button.id "door-sign-print", Button.icon Icon.print, Button.onClick Print, Button.settings ctx.settings ] (Copy.print l) ]
                    , Text.title room.name
                    , DescriptionList.view [ DescriptionList.settings ctx.settings, DescriptionList.columns 3 ]
                        [ DescriptionList.text (Copy.Rooms.site l) (room.site ++ " · " ++ Copy.Rooms.floorName l room.floor)
                        , DescriptionList.text (Copy.capacity l) (Format.int l room.capacity)
                        , DescriptionList.text (Copy.policyHelp l) (Copy.policy l room.policy)
                        ]
                    , Text.headingAt 2 (Copy.bookingsOn l (Maybe.map (Format.dateLong l) date |> Maybe.withDefault ""))
                    , if List.isEmpty bookings then
                        Text.lead (Copy.free l)

                      else
                        Table.view TableMsg
                            [ Table.columns
                                [ Table.text (Table.columnId "time") (Copy.Admin.time l) (\booking -> booking.from ++ "–" ++ booking.to) [ Table.unsortable ]
                                , Table.text (Table.columnId "title") (Copy.Admin.field l "title") (titleOf ctx) [ Table.unsortable ]
                                ]
                            , Table.remote (Remote.Loaded bookings)
                            , Table.rowId Ids.string (\booking -> booking.occurrence.eventId ++ "/" ++ String.fromInt booking.occurrence.startMs)
                            , Table.ariaLabel (Copy.bookings l)
                            , Table.unpaged
                            , Table.settings ctx.settings
                            ]
                            model.table
                    ]
                )
            )
        ]


{-| Everybody who passes reads a door: a private event has no title there, whoever prints it.
-}
titleOf : Context -> Booking -> String
titleOf ctx booking =
    if not booking.private && booking.occurrence.masked == Unmasked && booking.occurrence.title /= "" then
        booking.occurrence.title

    else
        Copy.booked (Context.locale ctx)
