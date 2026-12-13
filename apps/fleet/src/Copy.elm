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
    | DriverHome
    | NotFoundTitle
    | NotFoundBody
    | SkipToContent
    | SessionExpired
    | WrongCredentials
    | OnlyForRole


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

        other ->
            other
