module TrailTest exposing (suite)

import Copy.Admin as Admin
import Copy.Change as Change
import Copy.Notices as Notices
import Copy.Trail as Trail
import Dict exposing (Dict)
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


{-| A notification from before the server sent the parts of the sentence.
-}
old : String -> String -> { kind : String, params : Dict String String }
old title body =
    { kind = "routePublished", params = Dict.fromList [ ( "title", title ), ( "body", body ) ] }


suite : Test
suite =
    describe "the server's stored English sentences for a Norwegian reader"
        [ test "a sentence of each shape" <|
            \_ ->
                List.map (Trail.sentence Locale.nb)
                    [ "Published route OSL-1"
                    , "Route OSL-1: draft to published"
                    , "Route OSL-1 left the depot"
                    , "Failed: nobodyHome"
                    , "Absence (vacation) for Ola Moen, 2026-12-14 to 2026-12-18"
                    , "Imported 12 orders from a.csv"
                    , "3 of 4 parcels delivered"
                    , "1 of 3 parcels collected"
                    , "Built 4 draft routes for 2026-12-17, 2 orders left"
                    , "Created user ola@fleet.test as driver"
                    , "Bulk setDueOn: 3 changed, 1 skipped"
                    , "Shift of Ola Moen is now confirmed"
                    , "Ada Admin signed in"
                    , "Something new"
                    ]
                    |> Expect.equal
                        [ "Publiserte rute OSL-1"
                        , "Rute OSL-1: Utkast til Publisert"
                        , "Rute OSL-1 forlot depotet"
                        , "Mislykket: Ingen hjemme"
                        , "Fravær (Ferie) for Ola Moen, 14.12.2026 til 18.12.2026"
                        , "Importerte 12 ordrer fra a.csv"
                        , "3 av 4 kolli levert"
                        , "1 av 3 kolli hentet"
                        , "Bygget 4 ruteutkast for 17.12.2026, 2 ordrer igjen"
                        , "Opprettet bruker ola@fleet.test: Sjåfør"
                        , "Samlet endring, ny leveringsdato: 3 endret, 1 hoppet over"
                        , "Skift for Ola Moen er nå bekreftet"
                        , "Ada Admin logget inn"
                        , "Something new"
                        ]
        , test "what klar-go writes about the settings and the saved views, in both languages" <|
            \_ ->
                List.concatMap
                    (\locale ->
                        List.map (Trail.sentence locale) [ "Preferences changed", "Saved views changed: orders", "Changed preferences", "Saved views of routes" ]
                            ++ List.map (Admin.action locale) [ "preferences.update", "savedViews.update", "views.save" ]
                            ++ List.map (Admin.entity locale) [ "preferences", "savedViews" ]
                            ++ List.map (Admin.field locale) [ "locale", "mode", "density" ]
                            ++ List.map (\( field, value ) -> Change.value locale field value) [ ( "locale", "nb" ), ( "mode", "system" ), ( "density", "compact" ) ]
                    )
                    [ Locale.nb, Locale.en ]
                    |> Expect.equal
                        [ "Innstillingene er endret", "Lagrede visninger endret: orders", "Endret innstillinger", "Lagret visninger av routes", "Endret innstillinger", "Endret lagrede visninger", "Endret lagrede visninger", "Innstillinger", "Lagrede visninger", "Språk", "Fargemodus", "Tetthet", "Norsk", "Følg systemet", "Kompakt", "Preferences changed", "Saved views changed: orders", "Changed preferences", "Saved views of routes", "Changed preferences", "Changed saved views", "Changed saved views", "Settings", "Saved views", "Language", "Colour mode", "Density", "Norsk", "System", "Compact" ]
        , test "English is left as it is" <|
            \_ -> Trail.sentence Locale.en "Published route OSL-1" |> Expect.equal "Published route OSL-1"
        , test "one day is written once, in both languages (fleet-f2-8)" <|
            \_ ->
                List.concatMap
                    (\locale ->
                        List.map (Trail.sentence locale)
                            [ "Absence (vacation) for Ola Moen, 2026-12-18 to 2026-12-18"
                            , "Removed absence (vacation) for Ola Moen, 2026-12-18 to 2026-12-18"
                            , "Confirmed 2 shifts, 2026-12-18 to 2026-12-18"
                            , "Confirmed 5 shifts, 2026-12-14 to 2026-12-18"
                            ]
                    )
                    [ Locale.nb, Locale.en ]
                    |> Expect.equal
                        [ "Fravær (Ferie) for Ola Moen, 18.12.2026"
                        , "Fjernet fravær (Ferie) for Ola Moen, 18.12.2026"
                        , "Bekreftet 2 skift, 18.12.2026"
                        , "Bekreftet 5 skift, 14.12.2026 til 18.12.2026"
                        , "Absence (vacation) for Ola Moen, 2026-12-18"
                        , "Removed absence (vacation) for Ola Moen, 2026-12-18"
                        , "Confirmed 2 shifts, 2026-12-18"
                        , "Confirmed 5 shifts, 2026-12-14 to 2026-12-18"
                        ]
        , test "but never with the server's codes in it" <|
            \_ ->
                List.map (Trail.sentence Locale.en) [ "Failed: nobodyHome", "Resolved exception EX-1 as returnToSender", "Exported iPhones" ]
                    |> Expect.equal [ "Failed: Nobody at the address", "Resolved exception EX-1 as return to sender", "Exported iPhones" ]
        , test "the values of a changed field are words too" <|
            \_ ->
                List.concatMap
                    (\locale ->
                        List.map (\( field, value ) -> Change.value locale field value)
                            [ ( "role", "viewer" )
                            , ( "role", "mechanic" )
                            , ( "status", "on_hold" )
                            , ( "status", "published" )
                            , ( "service", "pickup" )
                            , ( "coldChain", "yes" )
                            , ( "codeRequired", "false" )
                            , ( "cooled", "1" )
                            , ( "parcels", "1" )
                            , ( "dueOn", "2026-12-17" )
                            , ( "name", "Ola Hansen" )
                            , ( "resolution", "noted" )
                            ]
                    )
                    [ Locale.nb, Locale.en ]
                    |> Expect.equal
                        [ "Leser", "Mekaniker", "På vent", "Publisert", "Henting", "ja", "nei", "ja", "1", "17.12.2026", "Ola Hansen", "Notert", "Viewer", "Mechanic", "On hold", "Published", "Pickup", "yes", "no", "yes", "1", "2026-12-17", "Ola Hansen", "Noted" ]
        , test "notification titles and bodies" <|
            \_ ->
                Expect.equal
                    ( Notices.title Locale.nb (old "Route OSL-1 is published" "")
                    , Notices.title Locale.nb (old "Route OSL-1 needs a driver" "")
                    , Notices.body Locale.nb (old "" "12 orders")
                    )
                    ( "Rute OSL-1 er publisert", "Rute OSL-1 trenger sjåfør", "12 ordrer" )
        ]
