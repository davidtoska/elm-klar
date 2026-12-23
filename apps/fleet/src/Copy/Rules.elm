module Copy.Rules exposing (permission, permissionGroup, ruleHint, ruleName)

{-| The names of the permissions and of the planning rules, in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


permissionGroup : Locale -> String -> String
permissionGroup locale value =
    case String.split "." value |> List.head |> Maybe.withDefault value of
        "order" ->
            pick locale "Ordrer og kunder" "Orders and customers"

        "customer" ->
            pick locale "Ordrer og kunder" "Orders and customers"

        "route" ->
            pick locale "Ruter og levering" "Routes and delivery"

        "stop" ->
            pick locale "Ruter og levering" "Routes and delivery"

        "pod" ->
            pick locale "Ruter og levering" "Routes and delivery"

        "exception" ->
            pick locale "Ruter og levering" "Routes and delivery"

        "driver" ->
            pick locale "Sjåfører og skift" "Drivers and shifts"

        "shift" ->
            pick locale "Sjåfører og skift" "Drivers and shifts"

        "vehicle" ->
            pick locale "Kjøretøy og verksted" "Vehicles and workshop"

        "maintenance" ->
            pick locale "Kjøretøy og verksted" "Vehicles and workshop"

        _ ->
            pick locale "Rapporter og administrasjon" "Reports and administration"


permission : Locale -> String -> String
permission locale value =
    case value of
        "order.read" ->
            pick locale "Se ordrer" "See orders"

        "order.write" ->
            pick locale "Opprette og endre ordrer" "Create and change orders"

        "order.cancel" ->
            pick locale "Kansellere ordrer" "Cancel orders"

        "order.import" ->
            pick locale "Importere ordrer" "Import orders"

        "customer.read" ->
            pick locale "Se kunder" "See customers"

        "customer.write" ->
            pick locale "Endre kunder" "Change customers"

        "route.read" ->
            pick locale "Se ruter" "See routes"

        "route.plan" ->
            pick locale "Planlegge ruter" "Plan routes"

        "route.dispatch" ->
            pick locale "Publisere og laste ruter" "Publish and load routes"

        "route.execute" ->
            pick locale "Starte og fullføre ruter" "Start and complete routes"

        "stop.record" ->
            pick locale "Registrere stopp" "Record stops"

        "pod.read" ->
            pick locale "Se leveringsbevis" "See proof of delivery"

        "pod.upload" ->
            pick locale "Laste opp leveringsbevis" "Upload proof of delivery"

        "exception.read" ->
            pick locale "Se avvik" "See exceptions"

        "exception.resolve" ->
            pick locale "Løse avvik" "Resolve exceptions"

        "driver.read" ->
            pick locale "Se sjåfører" "See drivers"

        "driver.write" ->
            pick locale "Endre sjåfører" "Change drivers"

        "shift.read" ->
            pick locale "Se skift og fravær" "See shifts and absences"

        "shift.write" ->
            pick locale "Endre skift og fravær" "Change shifts and absences"

        "vehicle.read" ->
            pick locale "Se kjøretøy" "See vehicles"

        "vehicle.write" ->
            pick locale "Endre kjøretøy" "Change vehicles"

        "maintenance.read" ->
            pick locale "Se vedlikehold" "See maintenance"

        "maintenance.write" ->
            pick locale "Endre planer og verkstedordrer" "Change plans and work orders"

        "report.read" ->
            pick locale "Se oversikt og rapporter" "See the dashboard and reports"

        "export.csv" ->
            pick locale "Eksportere CSV" "Export CSV"

        "audit.read" ->
            pick locale "Se endringsloggen" "See the audit log"

        "user.admin" ->
            pick locale "Administrere brukere" "Administer users"

        "note.write" ->
            pick locale "Skrive interne notater" "Write internal notes"

        other ->
            other


ruleName : Locale -> String -> String
ruleName locale key =
    case key of
        "maxContinuousDriveMin" ->
            pick locale "Kjøring før pause" "Driving before a break"

        "breakMin" ->
            pick locale "Pausens lengde" "Length of the break"

        "maxDailyDriveMin" ->
            pick locale "Kjøring per dag" "Driving a day"

        "maxWeeklyDriveMin" ->
            pick locale "Kjøring per uke" "Driving a week"

        "maxFortnightDriveMin" ->
            pick locale "Kjøring på to uker" "Driving in two weeks"

        "minRestMin" ->
            pick locale "Hvile mellom skift" "Rest between shifts"

        "maxShiftMin" ->
            pick locale "Lengste skift" "Longest shift"

        "maxWeekWorkMin" ->
            pick locale "Arbeid per uke" "Work a week"

        "loadingMin" ->
            pick locale "Lasting på depotet" "Loading at the depot"

        "serviceBaseMin" ->
            pick locale "Tid per stopp" "Time at a stop"

        "servicePer50kgMin" ->
            pick locale "Tillegg per 50 kg" "Added per 50 kg"

        "speedNearKmh" ->
            pick locale "Fart, korte strekninger" "Speed, short legs"

        "speedMidKmh" ->
            pick locale "Fart, mellomlange strekninger" "Speed, middle legs"

        "speedFarKmh" ->
            pick locale "Fart, lange strekninger" "Speed, long legs"

        "detourPercent" ->
            pick locale "Veilengde mot luftlinje" "Road length against straight line"

        "rangePercent" ->
            pick locale "Brukbar rekkevidde, elbil" "Usable range, electric"

        "longWaitMin" ->
            pick locale "Lang ventetid varsles fra" "Long wait is flagged from"

        "onTimeToleranceMin" ->
            pick locale "Slingringsmonn for punktlighet" "On-time tolerance"

        "lateReasonMin" ->
            pick locale "Forsinkelse krever årsak fra" "A late reason is asked from"

        "maxAttempts" ->
            pick locale "Leveringsforsøk" "Delivery attempts"

        "onTimeTargetPercent" ->
            pick locale "Mål for punktlighet" "On-time target"

        "exceptionUrgentMin" ->
            pick locale "Frist for hasteavvik" "Deadline, urgent exception"

        "exceptionFailedMin" ->
            pick locale "Frist for mislykket levering" "Deadline, failed delivery"

        other ->
            other


{-| Where a legal limit comes from. The app holds the numbers; the text says which rule set
they are taken from, for vehicles over 3.5 tonnes and for employees.
-}
ruleHint : Locale -> String -> Maybe String
ruleHint locale key =
    let
        driving article =
            Just (pick locale ("Forordning (EF) 561/2006, artikkel " ++ article ++ ". Gjelder kjøretøy over 3,5 tonn.") ("Regulation (EC) 561/2006, article " ++ article ++ ". For vehicles over 3.5 tonnes."))

        work paragraph =
            Just (pick locale ("Arbeidsmiljøloven § " ++ paragraph ++ ".") ("Norwegian Working Environment Act, section " ++ paragraph ++ "."))
    in
    case key of
        "maxContinuousDriveMin" ->
            driving "7"

        "breakMin" ->
            driving "7"

        "maxDailyDriveMin" ->
            driving "6"

        "maxWeeklyDriveMin" ->
            driving "6"

        "maxFortnightDriveMin" ->
            driving "6"

        "minRestMin" ->
            work "10-8"

        "maxShiftMin" ->
            work "10-6"

        "maxWeekWorkMin" ->
            work "10-6"

        _ ->
            Nothing
