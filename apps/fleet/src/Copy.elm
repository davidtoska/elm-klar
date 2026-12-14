module Copy exposing (Key(..), priority, role, status, text)

{-| All of the application's own texts, in English and Norwegian.

Every text is a constructor of `Key`, so a missing translation is a compile error.
Klar's built-in texts follow `Settings.locale`; these are the texts Klar does not own.

-}

import Klar.Locale as Locale exposing (Locale)


type Key
    = AppName
    | SignInTitle
    | SignInIntro
    | Email
    | Password
    | SignIn
    | SignOut
    | DemoUsers
    | DemoUsersHint
    | DemoSynthetic
    | Dashboard
    | Orders
    | Vehicles
    | SettingsTitle
    | Operations
    | Administration
    | SearchOrders
    | SearchVehicles
    | NoOrders
    | NoVehicles
    | TryAnotherSearch
    | Number
    | Customer
    | City
    | Depot
    | Window
    | Weight
    | Priority
    | Status
    | Plate
    | Kind
    | Capacity
    | Odometer
    | NextService
    | AllStatuses
    | StatusFilter
    | Refresh
    | Language
    | LanguageHint
    | ThemeMode
    | ThemeModeHint
    | Light
    | Dark
    | Density
    | DensityHint
    | Compact
    | Normal
    | Comfortable
    | OpenOrders
    | OpenExceptions
    | RoutesToday
    | VehiclesAvailable
    | VehiclesInMaintenance
    | ServiceDueSoon
    | OnTimeRate
    | WelcomeBack String
    | WindowLine Int String
    | AllDatesLink
    | ExportCsv
    | DriverHome
    | NotFoundTitle
    | NotFoundBody
    | SkipToContent
    | SessionExpired
    | WrongCredentials
    | OnlyForRole
    | NewOrder
    | EditOrder
    | OrderTitle
    | NewVehicle
    | EditVehicle
    | VehicleTitle
    | RouteTitle
    | Drivers
    | DriverTitle
    | BackToOrders
    | BackToVehicles
    | BackToDrivers
    | Edit
    | Cancel
    | Delivery
    | Address
    | Created
    | Updated
    | RouteLabel
    | DriverLabel
    | VehicleLabel
    | NotOnRoute
    | StopTitle
    | NoStop
    | NoStopHint
    | Sequence
    | CompletedAt
    | OnTime
    | Yes
    | No
    | Note
    | ExceptionsTitle
    | NoExceptions
    | ProofTitle
    | NoProof
    | Download
    | WindowStart
    | WindowEnd
    | WindowEndsBefore
    | WindowTooLong
    | WindowSection
    | WindowHint
    | SavedOk
    | OrderLocked
    | ConflictTitle
    | ConflictBody
    | MergedNotice
    | CreateOrder
    | SaveChanges
    | PlannedOn
    | Stops
    | LoadTitle
    | LoadHint
    | OverCapacity
    | StopsTitle
    | NoStops
    | RouteActionFailed
    | RouteAction String
    | MaintenanceHistory
    | NoMaintenance
    | ScheduleMaintenance
    | DueOn
    | DoneOn
    | Actions
    | MarkDone
    | MaintenanceScheduled
    | MaintenanceCompleted
    | RecentRoutes
    | NoRoutes
    | Progress
    | PlateFormat
    | LoadLatest
    | VehicleConflictBody
    | CreateVehicle
    | AllDrivers
    | Active
    | Inactive
    | Name
    | Licence
    | Phone
    | NoDrivers
    | SearchDrivers
    | RouteBoardTitle
    | BoardHint
    | DayLabel
    | ChooseDay
    | NoRoutesForDay
    | MoveFailed
    | MoveConflictHint
    | ReloadBoard
    | ExceptionsQueue
    | ResolveAction
    | ResolveTitle
    | ResolutionLabel
    | ResolutionHint
    | ExceptionResolved
    | KindFilter
    | AllKinds
    | SearchExceptions
    | NoExceptionsFound
    | ReportedBy
    | ResolutionColumn
    | AuditTitle
    | When
    | UserLabel
    | ActionLabel
    | EntityLabel
    | DetailLabel
    | SearchAudit
    | NoAudit
    | AllEntities
    | PaletteLabel
    | PalettePlaceholder
    | PaletteGoTo
    | PaletteRecords
    | PaletteOpen
    | PaletteGroup
    | PaletteNothing
    | RouteHitKind


text : Locale -> Key -> String
text locale key =
    Locale.pick locale <|
        case key of
            AppName ->
                { nb = "Fleet", en = "Fleet" }

            SignInTitle ->
                { nb = "Logg inn i Fleet", en = "Sign in to Fleet" }

            SignInIntro ->
                { nb = "Planlegg ruter, følg opp leveranser og hold flåten i gang.", en = "Plan routes, follow deliveries and keep the fleet moving." }

            Email ->
                { nb = "E-post", en = "Email" }

            Password ->
                { nb = "Passord", en = "Password" }

            SignIn ->
                { nb = "Logg inn", en = "Sign in" }

            SignOut ->
                { nb = "Logg ut", en = "Sign out" }

            DemoUsers ->
                { nb = "Demobrukere", en = "Demo users" }

            DemoUsersHint ->
                { nb = "Velg en bruker for å fylle ut e-posten. Passordene står i README.", en = "Choose a user to fill in the email. The passwords are in the README." }

            DemoSynthetic ->
                { nb = "Syntetiske data · lokal demo", en = "Synthetic data · local demo" }

            Dashboard ->
                { nb = "Oversikt", en = "Dashboard" }

            Orders ->
                { nb = "Ordrer", en = "Orders" }

            Vehicles ->
                { nb = "Kjøretøy", en = "Vehicles" }

            SettingsTitle ->
                { nb = "Innstillinger", en = "Settings" }

            Operations ->
                { nb = "Drift", en = "Operations" }

            Administration ->
                { nb = "Innstillinger", en = "Preferences" }

            SearchOrders ->
                { nb = "Søk etter ordrenummer, kunde eller by", en = "Search by order number, customer or city" }

            SearchVehicles ->
                { nb = "Søk etter registreringsnummer", en = "Search by plate" }

            NoOrders ->
                { nb = "Ingen ordrer funnet", en = "No orders found" }

            NoVehicles ->
                { nb = "Ingen kjøretøy funnet", en = "No vehicles found" }

            TryAnotherSearch ->
                { nb = "Prøv et annet søk eller fjern filteret.", en = "Try another search or clear the filter." }

            Number ->
                { nb = "Nummer", en = "Number" }

            Customer ->
                { nb = "Kunde", en = "Customer" }

            City ->
                { nb = "By", en = "City" }

            Depot ->
                { nb = "Depot", en = "Depot" }

            Window ->
                { nb = "Leveringsvindu", en = "Time window" }

            Weight ->
                { nb = "Vekt (kg)", en = "Weight (kg)" }

            Priority ->
                { nb = "Prioritet", en = "Priority" }

            Status ->
                { nb = "Status", en = "Status" }

            Plate ->
                { nb = "Registreringsnr.", en = "Plate" }

            Kind ->
                { nb = "Type", en = "Kind" }

            Capacity ->
                { nb = "Kapasitet (kg)", en = "Capacity (kg)" }

            Odometer ->
                { nb = "Kilometerstand", en = "Odometer (km)" }

            NextService ->
                { nb = "Neste service", en = "Next service" }

            AllStatuses ->
                { nb = "Alle statuser", en = "All statuses" }

            StatusFilter ->
                { nb = "Filtrer på status", en = "Filter by status" }

            Refresh ->
                { nb = "Oppdater", en = "Refresh" }

            Language ->
                { nb = "Språk", en = "Language" }

            LanguageHint ->
                { nb = "Gjelder hele applikasjonen, også Klars egne tekster.", en = "Applies to the whole application, including Klar's own texts." }

            ThemeMode ->
                { nb = "Fargemodus", en = "Colour mode" }

            ThemeModeHint ->
                { nb = "Lys, mørk eller etter systemet.", en = "Light, dark or follow the system." }

            Light ->
                { nb = "Lys", en = "Light" }

            Dark ->
                { nb = "Mørk", en = "Dark" }

            Density ->
                { nb = "Tetthet", en = "Density" }

            DensityHint ->
                { nb = "Hvor tett tabeller og skjemaer pakkes.", en = "How tightly tables and forms are packed." }

            Compact ->
                { nb = "Kompakt", en = "Compact" }

            Normal ->
                { nb = "Normal", en = "Normal" }

            Comfortable ->
                { nb = "Romslig", en = "Comfortable" }

            OpenOrders ->
                { nb = "Åpne ordrer", en = "Open orders" }

            OpenExceptions ->
                { nb = "Åpne avvik", en = "Open exceptions" }

            RoutesToday ->
                { nb = "Ruter i dag", en = "Routes today" }

            VehiclesAvailable ->
                { nb = "Ledige kjøretøy", en = "Vehicles available" }

            VehiclesInMaintenance ->
                { nb = "Kjøretøy på verksted", en = "Vehicles in maintenance" }

            ServiceDueSoon ->
                { nb = "Service innen 14 dager", en = "Service due within 14 days" }

            OnTimeRate ->
                { nb = "Punktlighet (30 dager)", en = "On-time rate (30 days)" }

            WelcomeBack name ->
                { nb = "Hei, " ++ name, en = "Welcome back, " ++ name }

            WindowLine days from ->
                { nb = "Viser ordrer med leveringsdato siste " ++ String.fromInt days ++ " dager, fra " ++ from ++ "."
                , en = "Showing orders due in the last " ++ String.fromInt days ++ " days, from " ++ from ++ "."
                }

            ExportCsv ->
                { nb = "Eksporter CSV", en = "Export CSV" }

            AllDatesLink ->
                { nb = "Alle datoer", en = "All dates" }

            DriverHome ->
                { nb = "Se dagens ruter under Ordrer.", en = "See today's deliveries under Orders." }

            NotFoundTitle ->
                { nb = "Siden finnes ikke", en = "Page not found" }

            NotFoundBody ->
                { nb = "Adressen peker ikke på noen side i Fleet.", en = "This address does not lead to a page in Fleet." }

            SkipToContent ->
                { nb = "Hopp til innhold", en = "Skip to content" }

            SessionExpired ->
                { nb = "Økten er utløpt. Logg inn igjen.", en = "Your session has ended. Sign in again." }

            WrongCredentials ->
                { nb = "E-post eller passord er feil.", en = "Email or password is wrong." }

            OnlyForRole ->
                { nb = "Denne siden er ikke tilgjengelig for din rolle.", en = "This page is not available for your role." }

            NewOrder ->
                { nb = "Ny ordre", en = "New order" }

            EditOrder ->
                { nb = "Rediger ordre", en = "Edit order" }

            OrderTitle ->
                { nb = "Ordre", en = "Order" }

            NewVehicle ->
                { nb = "Nytt kjøretøy", en = "New vehicle" }

            EditVehicle ->
                { nb = "Rediger kjøretøy", en = "Edit vehicle" }

            VehicleTitle ->
                { nb = "Kjøretøy", en = "Vehicle" }

            RouteTitle ->
                { nb = "Rute", en = "Route" }

            Drivers ->
                { nb = "Sjåfører", en = "Drivers" }

            DriverTitle ->
                { nb = "Sjåfør", en = "Driver" }

            BackToOrders ->
                { nb = "Til ordrer", en = "Back to orders" }

            BackToVehicles ->
                { nb = "Til kjøretøy", en = "Back to vehicles" }

            BackToDrivers ->
                { nb = "Til sjåfører", en = "Back to drivers" }

            Edit ->
                { nb = "Rediger", en = "Edit" }

            Cancel ->
                { nb = "Avbryt", en = "Cancel" }

            Delivery ->
                { nb = "Levering", en = "Delivery" }

            Address ->
                { nb = "Adresse", en = "Address" }

            Created ->
                { nb = "Opprettet", en = "Created" }

            Updated ->
                { nb = "Endret", en = "Updated" }

            RouteLabel ->
                { nb = "Rute", en = "Route" }

            DriverLabel ->
                { nb = "Sjåfør", en = "Driver" }

            VehicleLabel ->
                { nb = "Kjøretøy", en = "Vehicle" }

            NotOnRoute ->
                { nb = "Ikke på en rute", en = "Not on a route" }

            StopTitle ->
                { nb = "Stopp", en = "Stop" }

            NoStop ->
                { nb = "Ingen stopp ennå", en = "No stop yet" }

            NoStopHint ->
                { nb = "Ordren er ikke lagt på en rute.", en = "The order has not been assigned to a route." }

            Sequence ->
                { nb = "Nr.", en = "No." }

            CompletedAt ->
                { nb = "Fullført", en = "Completed" }

            OnTime ->
                { nb = "I tide", en = "On time" }

            Yes ->
                { nb = "Ja", en = "Yes" }

            No ->
                { nb = "Nei", en = "No" }

            Note ->
                { nb = "Merknad", en = "Note" }

            ExceptionsTitle ->
                { nb = "Avvik", en = "Exceptions" }

            NoExceptions ->
                { nb = "Ingen avvik", en = "No exceptions" }

            ProofTitle ->
                { nb = "Leveringsbevis", en = "Proof of delivery" }

            NoProof ->
                { nb = "Ingen filer lastet opp", en = "No files uploaded" }

            Download ->
                { nb = "Last ned", en = "Download" }

            WindowStart ->
                { nb = "Vindu fra", en = "Window start" }

            WindowEnd ->
                { nb = "Vindu til", en = "Window end" }

            WindowEndsBefore ->
                { nb = "Vinduet må slutte etter at det starter.", en = "The window must end after it starts." }

            WindowTooLong ->
                { nb = "Et vindu kan være høyst 12 timer.", en = "A window may be at most 12 hours." }

            WindowSection ->
                { nb = "Tidsvindu og last", en = "Time window and load" }

            WindowHint ->
                { nb = "Vinduet er høyst 12 timer. Vekten er mellom 1 og 20 000 kg.", en = "The window is at most 12 hours. The weight is between 1 and 20,000 kg." }

            SavedOk ->
                { nb = "Lagret.", en = "Saved." }

            OrderLocked ->
                { nb = "En ordre som er sendt ut eller avsluttet kan ikke endres.", en = "A dispatched or finished order can no longer be edited." }

            ConflictTitle ->
                { nb = "Andre har endret dette", en = "Someone else changed this" }

            ConflictBody ->
                { nb = "Velg per felt om din eller deres verdi skal gjelde, og lagre på nytt.", en = "Choose per field whether your value or theirs applies, then save again." }

            MergedNotice ->
                { nb = "De andre endringene er hentet inn. Kontroller og lagre på nytt.", en = "The other changes were loaded. Check them and save again." }

            CreateOrder ->
                { nb = "Opprett ordre", en = "Create order" }

            SaveChanges ->
                { nb = "Lagre endringer", en = "Save changes" }

            PlannedOn ->
                { nb = "Dato", en = "Date" }

            Stops ->
                { nb = "Stopp", en = "Stops" }

            LoadTitle ->
                { nb = "Last mot kapasitet", en = "Load against capacity" }

            LoadHint ->
                { nb = "Summen av ordrevekt på ruten mot kjøretøyets kapasitet.", en = "The weight of the orders on the route against the vehicle's capacity." }

            OverCapacity ->
                { nb = "Lasten er større enn kjøretøyets kapasitet.", en = "The load is larger than the vehicle's capacity." }

            StopsTitle ->
                { nb = "Stopp i rekkefølge", en = "Stops in sequence" }

            NoStops ->
                { nb = "Ruten har ingen stopp", en = "The route has no stops" }

            RouteActionFailed ->
                { nb = "Statusen kunne ikke endres", en = "The status could not be changed" }

            RouteAction target ->
                case target of
                    "planned" ->
                        { nb = "Planlegg", en = "Plan" }

                    "draft" ->
                        { nb = "Tilbake til utkast", en = "Back to draft" }

                    "dispatched" ->
                        { nb = "Send ut", en = "Dispatch" }

                    "in_progress" ->
                        { nb = "Start ruten", en = "Start route" }

                    "completed" ->
                        { nb = "Fullfør ruten", en = "Complete route" }

                    other ->
                        { nb = other, en = other }

            MaintenanceHistory ->
                { nb = "Vedlikeholdshistorikk", en = "Maintenance history" }

            NoMaintenance ->
                { nb = "Ingen vedlikehold registrert", en = "No maintenance recorded" }

            ScheduleMaintenance ->
                { nb = "Planlegg vedlikehold", en = "Schedule maintenance" }

            DueOn ->
                { nb = "Forfall", en = "Due" }

            DoneOn ->
                { nb = "Utført", en = "Done" }

            Actions ->
                { nb = "Handlinger", en = "Actions" }

            MarkDone ->
                { nb = "Marker utført", en = "Mark done" }

            MaintenanceScheduled ->
                { nb = "Vedlikehold er planlagt.", en = "Maintenance scheduled." }

            MaintenanceCompleted ->
                { nb = "Vedlikehold er markert som utført.", en = "Maintenance marked as done." }

            RecentRoutes ->
                { nb = "Siste ruter", en = "Latest routes" }

            NoRoutes ->
                { nb = "Ingen ruter", en = "No routes" }

            Progress ->
                { nb = "Fremdrift", en = "Progress" }

            PlateFormat ->
                { nb = "Bruk to bokstaver, mellomrom og fire eller fem sifre, som AB 12345.", en = "Use two letters, a space and four or five digits, like AB 12345." }

            LoadLatest ->
                { nb = "Hent siste versjon", en = "Load latest" }

            VehicleConflictBody ->
                { nb = "Kjøretøyet er endret av andre. Hent siste versjon og legg inn endringene dine på nytt.", en = "The vehicle was changed by someone else. Load the latest version and enter your changes again." }

            CreateVehicle ->
                { nb = "Opprett kjøretøy", en = "Create vehicle" }

            AllDrivers ->
                { nb = "Alle sjåfører", en = "All drivers" }

            Active ->
                { nb = "Aktiv", en = "Active" }

            Inactive ->
                { nb = "Inaktiv", en = "Inactive" }

            Name ->
                { nb = "Navn", en = "Name" }

            Licence ->
                { nb = "Førerkort", en = "Licence" }

            Phone ->
                { nb = "Telefon", en = "Phone" }

            NoDrivers ->
                { nb = "Ingen sjåfører funnet", en = "No drivers found" }

            SearchDrivers ->
                { nb = "Søk etter navn", en = "Search by name" }

            RouteBoardTitle ->
                { nb = "Rutetavle", en = "Route board" }

            BoardHint ->
                { nb = "Flytt et kort med «Flytt til …»-knappen. Serveren endrer rutens status og sjekker versjonen.", en = "Move a card with its “Move to …” button. The server changes the route status and checks the version." }

            DayLabel ->
                { nb = "Dag", en = "Day" }

            ChooseDay ->
                { nb = "Velg en dag for å se tavlen.", en = "Choose a day to see the board." }

            NoRoutesForDay ->
                { nb = "Ingen ruter denne dagen og i dette depotet.", en = "No routes on this day at this depot." }

            MoveFailed ->
                { nb = "Flyttingen ble ikke lagret", en = "The move was not saved" }

            MoveConflictHint ->
                { nb = "Ruten er endret av andre eller flyttingen er ikke tillatt. Last tavlen på nytt.", en = "The route was changed by someone else or the move is not allowed. Reload the board." }

            ReloadBoard ->
                { nb = "Last tavlen på nytt", en = "Reload the board" }

            ExceptionsQueue ->
                { nb = "Avvik", en = "Exceptions" }

            ResolveAction ->
                { nb = "Løs avvik", en = "Resolve" }

            ResolveTitle ->
                { nb = "Løs avvik", en = "Resolve exception" }

            ResolutionLabel ->
                { nb = "Hvordan ble det løst?", en = "How was it resolved?" }

            ResolutionHint ->
                { nb = "Maks 500 tegn. Teksten lagres i revisjonsloggen.", en = "At most 500 characters. The text is kept in the audit log." }

            ExceptionResolved ->
                { nb = "Avviket er løst.", en = "The exception is resolved." }

            KindFilter ->
                { nb = "Type avvik", en = "Kind of exception" }

            AllKinds ->
                { nb = "Alle typer", en = "All kinds" }

            SearchExceptions ->
                { nb = "Søk etter ordrenummer eller kunde", en = "Search by order number or customer" }

            NoExceptionsFound ->
                { nb = "Ingen avvik funnet", en = "No exceptions found" }

            ReportedBy ->
                { nb = "Meldt av", en = "Reported by" }

            ResolutionColumn ->
                { nb = "Løsning", en = "Resolution" }

            AuditTitle ->
                { nb = "Revisjonslogg", en = "Audit log" }

            When ->
                { nb = "Tidspunkt", en = "When" }

            UserLabel ->
                { nb = "Bruker", en = "User" }

            ActionLabel ->
                { nb = "Handling", en = "Action" }

            EntityLabel ->
                { nb = "Objekt", en = "Entity" }

            DetailLabel ->
                { nb = "Detaljer", en = "Detail" }

            SearchAudit ->
                { nb = "Søk etter bruker eller detalj", en = "Search by user or detail" }

            NoAudit ->
                { nb = "Ingen oppføringer funnet", en = "No entries found" }

            AllEntities ->
                { nb = "Alle objekter", en = "All entities" }

            PaletteLabel ->
                { nb = "Kommandopalett", en = "Command palette" }

            PalettePlaceholder ->
                { nb = "Søk etter ordre, kjøretøy, sjåfører eller sider …", en = "Search orders, vehicles, drivers or pages …" }

            PaletteGoTo ->
                { nb = "Gå til", en = "Go to" }

            PaletteRecords ->
                { nb = "Treff i data", en = "Records" }

            PaletteOpen ->
                { nb = "Åpne kommandopaletten", en = "Open the command palette" }

            PaletteGroup ->
                { nb = "Navigasjon", en = "Navigation" }

            PaletteNothing ->
                { nb = "Ingen treff", en = "No results" }

            RouteHitKind ->
                { nb = "Rute", en = "Route" }


{-| The words of the server's fixed vocabulary: order and vehicle statuses.
-}
status : Locale -> String -> String
status locale value =
    case value of
        "new" ->
            Locale.pick locale { nb = "Ny", en = "New" }

        "planned" ->
            Locale.pick locale { nb = "Planlagt", en = "Planned" }

        "dispatched" ->
            Locale.pick locale { nb = "Sendt ut", en = "Dispatched" }

        "delivered" ->
            Locale.pick locale { nb = "Levert", en = "Delivered" }

        "failed" ->
            Locale.pick locale { nb = "Mislyktes", en = "Failed" }

        "out" ->
            Locale.pick locale { nb = "Ute", en = "Out" }

        "on_hold" ->
            Locale.pick locale { nb = "På vent", en = "On hold" }

        "returned" ->
            Locale.pick locale { nb = "Returnert", en = "Returned" }

        "cancelled" ->
            Locale.pick locale { nb = "Kansellert", en = "Cancelled" }

        "in_service" ->
            Locale.pick locale { nb = "I drift", en = "In service" }

        "workshop" ->
            Locale.pick locale { nb = "På verksted", en = "In the workshop" }

        "cargo_bike" ->
            Locale.pick locale { nb = "Lastesykkel", en = "Cargo bike" }

        "electric_van" ->
            Locale.pick locale { nb = "Elektrisk varebil", en = "Electric van" }

        "box_truck" ->
            Locale.pick locale { nb = "Skapbil", en = "Box truck" }

        "reefer_van" ->
            Locale.pick locale { nb = "Kjølebil, liten", en = "Reefer van" }

        "reefer_truck" ->
            Locale.pick locale { nb = "Kjølebil, stor", en = "Reefer truck" }

        "available" ->
            Locale.pick locale { nb = "Ledig", en = "Available" }

        "maintenance" ->
            Locale.pick locale { nb = "På verksted", en = "In maintenance" }

        "retired" ->
            Locale.pick locale { nb = "Utrangert", en = "Retired" }

        "van" ->
            Locale.pick locale { nb = "Varebil", en = "Van" }

        "truck" ->
            Locale.pick locale { nb = "Lastebil", en = "Truck" }

        "refrigerated" ->
            Locale.pick locale { nb = "Kjølebil", en = "Refrigerated" }

        "cargo-bike" ->
            Locale.pick locale { nb = "Lastesykkel", en = "Cargo bike" }

        "draft" ->
            Locale.pick locale { nb = "Utkast", en = "Draft" }

        "in_progress" ->
            Locale.pick locale { nb = "Underveis", en = "In progress" }

        "completed" ->
            Locale.pick locale { nb = "Fullført", en = "Completed" }

        "pending" ->
            Locale.pick locale { nb = "Venter", en = "Pending" }

        "late" ->
            Locale.pick locale { nb = "For sen", en = "Late" }

        "damaged" ->
            Locale.pick locale { nb = "Skadet", en = "Damaged" }

        "open" ->
            Locale.pick locale { nb = "Åpen", en = "Open" }

        "resolved" ->
            Locale.pick locale { nb = "Løst", en = "Resolved" }

        "service" ->
            Locale.pick locale { nb = "Service", en = "Service" }

        "inspection" ->
            Locale.pick locale { nb = "Kontroll", en = "Inspection" }

        "repair" ->
            Locale.pick locale { nb = "Reparasjon", en = "Repair" }

        "tires" ->
            Locale.pick locale { nb = "Dekk", en = "Tires" }

        other ->
            other


priority : Locale -> String -> String
priority locale value =
    case value of
        "low" ->
            Locale.pick locale { nb = "Lav", en = "Low" }

        "normal" ->
            Locale.pick locale { nb = "Normal", en = "Normal" }

        "high" ->
            Locale.pick locale { nb = "Høy", en = "High" }

        "express" ->
            Locale.pick locale { nb = "Ekspress", en = "Express" }

        "critical" ->
            Locale.pick locale { nb = "Kritisk", en = "Critical" }

        "urgent" ->
            Locale.pick locale { nb = "Haster", en = "Urgent" }

        other ->
            other


role : Locale -> String -> String
role locale value =
    case value of
        "dispatcher" ->
            Locale.pick locale { nb = "Disponent", en = "Dispatcher" }

        "driver" ->
            Locale.pick locale { nb = "Sjåfør", en = "Driver" }

        "manager" ->
            Locale.pick locale { nb = "Leder", en = "Manager" }

        "admin" ->
            Locale.pick locale { nb = "Administrator", en = "Administrator" }

        "mechanic" ->
            Locale.pick locale { nb = "Mekaniker", en = "Mechanic" }

        "viewer" ->
            Locale.pick locale { nb = "Leser", en = "Viewer" }

        other ->
            other
