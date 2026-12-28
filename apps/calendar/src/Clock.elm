module Clock exposing (Change(..), Model, Msg, choose, init, subscriptions, update)

{-| What time it is and where: the zone of the browser (first one offset all year, then
the same zone with its changes of the clock), the reading of the clock every half minute,
and today in that zone. A person may choose another zone in Settings (`choose`); the zone of the
device is kept, to go back to.
-}

import Klar.Date as Date exposing (Date)
import Klar.Remote exposing (Problem)
import Task
import Time
import Zone


type alias Model =
    { zone : Time.Zone
    , zoneName : String
    , now : Time.Posix
    , today : Date
    , device : { name : String, zone : Time.Zone }
    , chosen : Maybe String
    }


type Msg
    = Tick Time.Posix
    | GotZone Time.Zone
    | GotZoneName Time.ZoneName
    | GotDevice String (Result Problem Time.Zone)
    | GotZoneEras String (Result Problem Time.Zone)


{-| What the shell has to do about an answer.
-}
type Change
    = Ticked Bool
    | ZoneSet Date
    | ZoneChosen Date


init : ( Model, Cmd Msg )
init =
    ( { zone = Time.utc, zoneName = "UTC", now = Time.millisToPosix 0, today = Date.fromEpochDay 0, device = { name = "UTC", zone = Time.utc }, chosen = Nothing }
    , Cmd.batch
        [ Task.perform GotZone Time.here
        , Task.perform GotZoneName Time.getZoneName
        , Task.perform Tick Time.now
        ]
    )


{-| The zone the person chose in Settings; the empty text is the zone of the device. The clock goes
over to it when its changes of the clock have been read, and answers `ZoneChosen`.
-}
choose : String -> Model -> ( Model, Cmd Msg )
choose name model =
    if name == Maybe.withDefault "" model.chosen then
        ( model, Cmd.none )

    else if name == "" then
        ( { model | chosen = Nothing }, Zone.fetch model.device.name (GotZoneEras model.device.name) )

    else
        ( { model | chosen = Just name }, Zone.fetch name (GotZoneEras name) )


subscriptions : Sub Msg
subscriptions =
    Time.every 30000 Tick


{-| `Ticked True` is the first reading of the clock; `ZoneSet before` carries the
date that was today in the zone before.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe Change )
update msg model =
    case msg of
        Tick now ->
            ( { model | now = now, today = Date.fromPosix model.zone now }
            , Cmd.none
            , Just (Ticked (Time.posixToMillis model.now == 0))
            )

        GotZone zone ->
            ofDevice zone model

        GotZoneName (Time.Name name) ->
            let
                device =
                    { name = name, zone = model.device.zone }
            in
            ( if model.chosen == Nothing then
                { model | zoneName = name, device = device }

              else
                { model | device = device }
            , Zone.fetch name (GotDevice name)
            , Nothing
            )

        GotZoneName (Time.Offset _) ->
            ( model, Cmd.none, Nothing )

        GotDevice name (Ok zone) ->
            -- The same zone with its changes of the clock: the grid lays out every week right.
            ofDevice zone { model | device = { name = name, zone = zone } }

        GotDevice _ (Err _) ->
            -- Keep the zone of `Time.here` (one offset all year).
            ( model, Cmd.none, Nothing )

        GotZoneEras name (Ok zone) ->
            if name == Maybe.withDefault model.device.name model.chosen then
                ( { model | zone = zone, zoneName = name, today = Date.fromPosix zone model.now }
                , Cmd.none
                , Just (ZoneChosen (Date.fromPosix model.zone model.now))
                )

            else
                ( model, Cmd.none, Nothing )

        GotZoneEras _ (Err _) ->
            -- Keep the zone of `Time.here` (one offset all year).
            ( model, Cmd.none, Nothing )


ofDevice : Time.Zone -> Model -> ( Model, Cmd Msg, Maybe Change )
ofDevice zone model =
    let
        device =
            { name = model.device.name, zone = zone }
    in
    if model.chosen == Nothing then
        ( { model | zone = zone, today = Date.fromPosix zone model.now, device = device }
        , Cmd.none
        , Just (ZoneSet (Date.fromPosix model.zone model.now))
        )

    else
        ( { model | device = device }, Cmd.none, Nothing )
