module Clock exposing (Change(..), Model, Msg, init, subscriptions, update)

{-| What time it is and where: the zone of the browser (first one offset all year, then
the same zone with its changes of the clock), the reading of the clock every half minute,
and today in that zone.
-}

import Http
import Klar.Date as Date exposing (Date)
import Task
import Time
import Zone


type alias Model =
    { zone : Time.Zone
    , zoneName : String
    , now : Time.Posix
    , today : Date
    }


type Msg
    = Tick Time.Posix
    | GotZone Time.Zone
    | GotZoneName Time.ZoneName
    | GotZoneEras String (Result Http.Error Time.Zone)


{-| What the shell has to do about an answer.
-}
type Change
    = Ticked Bool
    | ZoneSet Date


init : ( Model, Cmd Msg )
init =
    ( { zone = Time.utc, zoneName = "UTC", now = Time.millisToPosix 0, today = Date.fromEpochDay 0 }
    , Cmd.batch
        [ Task.perform GotZone Time.here
        , Task.perform GotZoneName Time.getZoneName
        , Task.perform Tick Time.now
        ]
    )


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
            ( { model | zone = zone, today = Date.fromPosix zone model.now }
            , Cmd.none
            , Just (ZoneSet (Date.fromPosix model.zone model.now))
            )

        GotZoneName (Time.Name name) ->
            ( { model | zoneName = name }, Zone.fetch name (GotZoneEras name), Nothing )

        GotZoneName (Time.Offset _) ->
            ( model, Cmd.none, Nothing )

        GotZoneEras name (Ok zone) ->
            if name == model.zoneName then
                -- The same zone with its changes of the clock: the grid lays out every week right.
                update (GotZone zone) model

            else
                ( model, Cmd.none, Nothing )

        GotZoneEras _ (Err _) ->
            -- Keep the zone of `Time.here` (one offset all year).
            ( model, Cmd.none, Nothing )
