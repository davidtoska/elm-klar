module Api.Search exposing (Answer, Hit, Kind(..), hitDetail, hitRoute, request)

{-| `GET /api/search?q=`: up to ten services, incidents, postmortems and alert rules; a list the role may not read is absent.
-}

import Api
import Copy.Alerts as Alerts
import Copy.Incidents as Incidents
import Copy.Postmortems as Postmortems
import Json.Decode as D
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Route exposing (Route)
import Url.Builder


type Kind
    = Service
    | Incident
    | Rule
    | Postmortem


type alias Hit =
    { kind : Kind, key : String, title : String, number : Int, severity : String, status : String, level : String }


type alias Answer =
    { query : String
    , services : Maybe (List Hit)
    , incidents : Maybe (List Hit)
    , rules : Maybe (List Hit)
    , postmortems : Maybe (List Hit)
    }


request : Locale -> String -> (Result Remote.Problem Answer -> msg) -> Cmd msg
request locale text toMsg =
    Api.get locale ("/search" ++ Url.Builder.toQuery [ Url.Builder.string "q" text ]) decoder toMsg


decoder : D.Decoder Answer
decoder =
    D.map5 Answer
        (D.field "query" D.string)
        (D.maybe (D.field "services" (D.list hitDecoder)))
        (D.maybe (D.field "incidents" (D.list hitDecoder)))
        (D.maybe (D.field "rules" (D.list hitDecoder)))
        (D.maybe (D.field "postmortems" (D.list hitDecoder)))


hitDecoder : D.Decoder Hit
hitDecoder =
    let
        code name =
            D.oneOf [ D.field name D.string, D.succeed "" ]
    in
    D.map7 Hit
        (D.field "kind" D.string |> D.map kindFromCode)
        (D.field "key" D.string)
        (D.field "title" D.string)
        (D.oneOf [ D.field "number" D.int, D.succeed 0 ])
        (code "severity")
        (code "status")
        (code "level")


{-| What a hit is beside its title, in the words the rest of the app uses for its codes.
-}
hitDetail : Locale -> Hit -> String
hitDetail l hit =
    String.join " · "
        (case hit.kind of
            Service ->
                [ hit.key ]

            Incident ->
                [ Incidents.label hit.number, Incidents.severityName l hit.severity, Incidents.statusName l hit.status ]

            Rule ->
                [ Alerts.levelName l hit.level ]

            Postmortem ->
                [ Incidents.label hit.number, Postmortems.statusName l hit.status ]
        )


kindFromCode : String -> Kind
kindFromCode code =
    case code of
        "incident" ->
            Incident

        "rule" ->
            Rule

        "postmortem" ->
            Postmortem

        _ ->
            Service


hitRoute : Hit -> Route
hitRoute hit =
    case ( hit.kind, String.toInt hit.key ) of
        ( Incident, Just n ) ->
            Route.Incident n

        ( Rule, Just id ) ->
            Route.AlertRule id

        ( Postmortem, Just id ) ->
            Route.Postmortem id

        _ ->
            Route.Service hit.key
