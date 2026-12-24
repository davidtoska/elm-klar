module CopyTest exposing (suite)

import Copy
import Copy.Customers
import Copy.Names as Names
import Copy.NewTicket
import Copy.Session
import Expect
import Klar.Locale as Locale exposing (Locale)
import Page.Tickets.Saved as Saved
import Test exposing (Test, describe, test)


{-| Every code the server sends has a name in both languages.
-}
suite : Test
suite =
    describe "Copy"
        (List.map named
            [ ( "status", [ "new", "open", "pending", "solved", "closed" ], Copy.statusName )
            , ( "priority", [ "low", "normal", "high", "urgent" ], Copy.priorityName )
            , ( "SLA state", [ "breached", "atRisk", "paused", "ok", "met", "missed" ], Copy.slaName )
            , ( "channel", [ "email", "web", "chat", "phone" ], Copy.NewTicket.channelName )
            , ( "plan", [ "standard", "business", "enterprise" ], Copy.Customers.planName )
            , ( "role", [ "observer", "lead", "admin" ], Copy.Session.roleName )
            , ( "type", Names.types, Names.ticketType )
            , ( "availability", Names.availabilities, Names.availability )
            , ( "event", Names.events, Names.eventName )
            , ( "audit entity", Names.entities, Names.entity )
            , ( "audit action", Names.actions, Names.action )
            , ( "audit field", Names.fields, Names.field )
            , ( "permission group", Names.permissionGroups, Names.permissionGroup )
            , ( "permission", Names.permissions, Names.permission )
            , ( "system view", Names.systemViews, Names.systemView )
            ]
            ++ [ test "most action names differ between the languages" <|
                    \_ -> List.filter (\a -> Names.action Locale.nb a == Names.action Locale.en a) Names.actions |> Expect.equal []
               , test "every permission belongs to a group with a name" <|
                    \_ ->
                        List.map (String.split "." >> List.head >> Maybe.withDefault "") Names.permissions
                            |> List.filter (\group -> not (List.member group Names.permissionGroups))
                            |> Expect.equal []
               , test "an unknown code is shown as it is" <|
                    \_ -> Names.action Locale.nb "ticket.unheard" |> Expect.equal "ticket.unheard"
               , test "a link to a system view made in one language opens in the other" <|
                    \_ -> Saved.localAddress Locale.nb "view=Pending%20over%203%20days&sort=due" |> Expect.equal "view=Ventet%20i%20over%203%20dager&sort=due"
               , test "a view of a person keeps its name" <|
                    \_ -> Saved.localAddress Locale.nb "view=Mine%20viktige" |> Expect.equal "view=Mine%20viktige"
               ]
        )


named : ( String, List String, Locale -> String -> String ) -> Test
named ( what, codes, name ) =
    test (what ++ " codes have names in both languages") <|
        \_ ->
            [ Locale.en, Locale.nb ]
                |> List.concatMap (\l -> List.filter (\code -> String.isEmpty (name l code) || name l code == code) codes)
                |> Expect.equal []
