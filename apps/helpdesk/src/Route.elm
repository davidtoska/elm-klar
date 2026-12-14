module Route exposing (Route(..), fromUrl, href, key, title)

{-| The pages of the application. A route lives in the fragment (`#/tickets/12`), as
the application shell expects. The ticket list keeps its filters, sort and page in the
query part of its own address, so a list can be linked and Back restores it.
-}

import Klar.Locale as Locale exposing (Locale)
import Url exposing (Url)


type Route
    = SignIn
    | Dashboard
    | Tickets String
    | Ticket Int
    | NewTicket
    | Customers String
    | Customer Int
    | Organisations String
    | Organisation Int
    | Settings
    | NotFound


fromUrl : Url -> Route
fromUrl url =
    let
        raw =
            Maybe.withDefault "/" url.fragment

        ( path, query ) =
            case String.split "?" raw of
                first :: rest ->
                    ( first, String.join "?" rest )

                [] ->
                    ( "/", "" )
    in
    case String.split "/" path |> List.filter ((/=) "") of
        [] ->
            Dashboard

        [ "sign-in" ] ->
            SignIn

        [ "tickets" ] ->
            Tickets query

        [ "tickets", "new" ] ->
            NewTicket

        [ "tickets", id ] ->
            String.toInt id |> Maybe.map Ticket |> Maybe.withDefault NotFound

        [ "customers" ] ->
            Customers query

        [ "customers", id ] ->
            String.toInt id |> Maybe.map Customer |> Maybe.withDefault NotFound

        [ "organisations" ] ->
            Organisations query

        [ "organisations", id ] ->
            String.toInt id |> Maybe.map Organisation |> Maybe.withDefault NotFound

        [ "settings" ] ->
            Settings

        _ ->
            NotFound


href : Route -> String
href route =
    case route of
        SignIn ->
            "#/sign-in"

        Dashboard ->
            "#/"

        Tickets "" ->
            "#/tickets"

        Tickets query ->
            "#/tickets?" ++ query

        Ticket id ->
            "#/tickets/" ++ String.fromInt id

        NewTicket ->
            "#/tickets/new"

        Customers "" ->
            "#/customers"

        Customers query ->
            "#/customers?" ++ query

        Customer id ->
            "#/customers/" ++ String.fromInt id

        Organisations "" ->
            "#/organisations"

        Organisations query ->
            "#/organisations?" ++ query

        Organisation id ->
            "#/organisations/" ++ String.fromInt id

        Settings ->
            "#/settings"

        NotFound ->
            "#/"


{-| The menu entry a route belongs to: a ticket and the list are both "Tickets".
-}
key : Route -> Route
key route =
    case route of
        Tickets _ ->
            Tickets ""

        Ticket _ ->
            Tickets ""

        NewTicket ->
            Tickets ""

        Customers _ ->
            Customers ""

        Customer _ ->
            Customers ""

        Organisations _ ->
            Organisations ""

        Organisation _ ->
            Organisations ""

        other ->
            other


title : Locale -> Route -> String
title locale route =
    case route of
        SignIn ->
            Locale.pick locale { nb = "Logg inn", en = "Sign in" }

        Dashboard ->
            Locale.pick locale { nb = "Oversikt", en = "Dashboard" }

        Tickets _ ->
            Locale.pick locale { nb = "Saker", en = "Tickets" }

        Ticket id ->
            Locale.pick locale { nb = "Sak #", en = "Ticket #" } ++ String.fromInt id

        NewTicket ->
            Locale.pick locale { nb = "Ny sak", en = "New ticket" }

        Customers _ ->
            Locale.pick locale { nb = "Kunder", en = "Customers" }

        Customer id ->
            Locale.pick locale { nb = "Kunde #", en = "Customer #" } ++ String.fromInt id

        Organisations _ ->
            Locale.pick locale { nb = "Organisasjoner", en = "Organisations" }

        Organisation id ->
            Locale.pick locale { nb = "Organisasjon #", en = "Organisation #" } ++ String.fromInt id

        Settings ->
            Locale.pick locale { nb = "Innstillinger", en = "Settings" }

        NotFound ->
            Locale.pick locale { nb = "Fant ikke siden", en = "Page not found" }
