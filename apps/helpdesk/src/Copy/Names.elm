module Copy.Names exposing (about, action, actions, actor, articleStatus, availabilities, availability, entities, entity, eventName, events, field, fields, permission, permissionGroup, permissionGroups, permissions, systemView, systemViews, tagColor, ticketType, types)

{-| Codes the server sends, in the person's words: every list holds the codes in use and the
function beside it answers the code itself for one it does not know (`CopyTest` holds
both languages to that).
-}

import Dict exposing (Dict)
import Klar.Locale as Locale exposing (Locale)


type alias Names =
    Dict String { nb : String, en : String }


{-| Who did it: the server signs its own work "System". A row without a name was written with
nobody signed in: a sign-in that failed, or a customer who rated a ticket.
-}
actor : Locale -> { row | action : String, actor : String } -> String
actor l row =
    if row.actor == "System" then
        Locale.pick l { nb = "Systemet", en = "System" }

    else if row.actor /= "" then
        row.actor

    else if String.startsWith "auth." row.action then
        Locale.pick l { nb = "Ikke innlogget", en = "Not signed in" }

    else
        Locale.pick l { nb = "Kunden", en = "Customer" }


{-| What an audit row is about, with its number. A row about no single record (a failed sign-in,
a bulk change) has the number 0, which is not shown.
-}
about : Locale -> { row | entity : String, entityId : Int } -> String
about l row =
    if row.entityId == 0 then
        entity l row.entity

    else
        entity l row.entity ++ " #" ++ String.fromInt row.entityId


{-| The colour of a tag, as the list of colours names it.
-}
tagColor : Locale -> String -> String
tagColor l color =
    case color of
        "info" ->
            Locale.pick l { nb = "Blå", en = "Blue" }

        "success" ->
            Locale.pick l { nb = "Grønn", en = "Green" }

        "warning" ->
            Locale.pick l { nb = "Gul", en = "Amber" }

        "danger" ->
            Locale.pick l { nb = "Rød", en = "Red" }

        _ ->
            Locale.pick l { nb = "Grå", en = "Grey" }


name : Names -> Locale -> String -> String
name names l code =
    Dict.get code names |> Maybe.map (Locale.pick l) |> Maybe.withDefault code


{-| What an automation listens for.
-}
eventName : Locale -> String -> String
eventName =
    name eventNameNames


events : List String
events =
    [ "ticket.created", "ticket.updated", "message.customer", "message.agent", "sla.atRisk", "sla.breached", "csat.received" ]


eventNameNames : Names
eventNameNames =
    Dict.fromList
        [ ( "ticket.created", { nb = "Ny sak", en = "Ticket created" } )
        , ( "ticket.updated", { nb = "Saken endres", en = "Ticket changed" } )
        , ( "message.customer", { nb = "Kunden skriver", en = "Customer writes" } )
        , ( "message.agent", { nb = "En agent svarer", en = "Agent replies" } )
        , ( "sla.atRisk", { nb = "SLA i faresonen", en = "SLA at risk" } )
        , ( "sla.breached", { nb = "SLA brutt", en = "SLA breached" } )
        , ( "csat.received", { nb = "Vurdering mottatt", en = "Rating received" } )
        ]


{-| Where an article is on its way to the readers.
-}
articleStatus : Locale -> String -> String
articleStatus =
    name
        (Dict.fromList
            [ ( "draft", { nb = "Utkast", en = "Draft" } )
            , ( "review", { nb = "Til vurdering", en = "In review" } )
            , ( "published", { nb = "Publisert", en = "Published" } )
            , ( "archived", { nb = "Arkivert", en = "Archived" } )
            ]
        )


{-| The kind of a ticket.
-}
ticketType : Locale -> String -> String
ticketType =
    name ticketTypeNames


types : List String
types =
    [ "question", "incident", "problem", "task" ]


ticketTypeNames : Names
ticketTypeNames =
    Dict.fromList
        [ ( "question", { nb = "Spørsmål", en = "Question" } )
        , ( "incident", { nb = "Hendelse", en = "Incident" } )
        , ( "problem", { nb = "Problem", en = "Problem" } )
        , ( "task", { nb = "Oppgave", en = "Task" } )
        ]


availability : Locale -> String -> String
availability =
    name availabilityNames


availabilities : List String
availabilities =
    [ "online", "away", "offline" ]


availabilityNames : Names
availabilityNames =
    Dict.fromList
        [ ( "online", { nb = "Pålogget", en = "Online" } )
        , ( "away", { nb = "Borte", en = "Away" } )
        , ( "offline", { nb = "Avlogget", en = "Offline" } )
        ]


{-| What an audit entry is about.
-}
entity : Locale -> String -> String
entity =
    name entityNames


entities : List String
entities =
    Dict.keys entityNames


entityNames : Names
entityNames =
    Dict.fromList
        [ ( "article", { nb = "Artikkel", en = "Article" } )
        , ( "attachment", { nb = "Vedlegg", en = "Attachment" } )
        , ( "automation", { nb = "Automatisering", en = "Automation" } )
        , ( "calendar", { nb = "Åpningstider", en = "Business hours" } )
        , ( "category", { nb = "Kategori", en = "Category" } )
        , ( "customer", { nb = "Kunde", en = "Customer" } )
        , ( "shift", { nb = "Vakt", en = "Shift" } )
        , ( "customerImport", { nb = "Kundeimport", en = "Customer import" } )
        , ( "macro", { nb = "Makro", en = "Macro" } )
        , ( "organisation", { nb = "Organisasjon", en = "Organisation" } )
        , ( "preferences", { nb = "Innstillinger", en = "Preferences" } )
        , ( "queue", { nb = "Kø", en = "Queue" } )
        , ( "sla_plan", { nb = "SLA-avtale", en = "SLA plan" } )
        , ( "tag", { nb = "Merke", en = "Tag" } )
        , ( "topic", { nb = "Kontaktårsak", en = "Contact reason" } )
        , ( "ticket", { nb = "Sak", en = "Ticket" } )
        , ( "user", { nb = "Bruker", en = "User" } )
        , ( "view", { nb = "Visning", en = "View" } )
        ]


{-| The actions of the audit log.
-}
action : Locale -> String -> String
action =
    name actionNames


actions : List String
actions =
    Dict.keys actionNames


actionNames : Names
actionNames =
    Dict.fromList
        [ ( "article.create", { nb = "Artikkel opprettet", en = "Article created" } )
        , ( "article.restore", { nb = "Artikkel gjenopprettet", en = "Article restored" } )
        , ( "article.status", { nb = "Artikkelstatus endret", en = "Article status changed" } )
        , ( "article.update", { nb = "Artikkel endret", en = "Article changed" } )
        , ( "attachment.remove", { nb = "Vedlegg fjernet", en = "File removed" } )
        , ( "attachment.upload", { nb = "Vedlegg lastet opp", en = "File uploaded" } )
        , ( "auth.failed", { nb = "Mislykket innlogging", en = "Failed sign-in" } )
        , ( "auth.login", { nb = "Logget inn", en = "Signed in" } )
        , ( "auth.logout", { nb = "Logget ut", en = "Signed out" } )
        , ( "auth.switch", { nb = "Byttet demobruker", en = "Switched demo user" } )
        , ( "automation.create", { nb = "Automatisering opprettet", en = "Automation created" } )
        , ( "automation.delete", { nb = "Automatisering slettet", en = "Automation deleted" } )
        , ( "automation.order", { nb = "Rekkefølge på automatiseringer endret", en = "Automations reordered" } )
        , ( "automation.update", { nb = "Automatisering endret", en = "Automation changed" } )
        , ( "category.create", { nb = "Kategori opprettet", en = "Category created" } )
        , ( "category.update", { nb = "Kategori endret", en = "Category changed" } )
        , ( "customer.create", { nb = "Kunde opprettet", en = "Customer created" } )
        , ( "customer.import", { nb = "Kunder importert", en = "Customers imported" } )
        , ( "shift.create", { nb = "Vakt lagt til", en = "Shift added" } )
        , ( "shift.update", { nb = "Vakt endret", en = "Shift changed" } )
        , ( "shift.delete", { nb = "Vakt slettet", en = "Shift deleted" } )
        , ( "customer.importCheck", { nb = "Kundefil kontrollert", en = "Customer file checked" } )
        , ( "customer.update", { nb = "Kunde endret", en = "Customer changed" } )
        , ( "demo.csat", { nb = "Demo: vurdering", en = "Demo: rating" } )
        , ( "demo.customerReply", { nb = "Demo: kundesvar", en = "Demo: customer reply" } )
        , ( "demo.newTicket", { nb = "Demo: ny sak", en = "Demo: new ticket" } )
        , ( "macro.create", { nb = "Makro opprettet", en = "Macro created" } )
        , ( "macro.delete", { nb = "Makro slettet", en = "Macro deleted" } )
        , ( "macro.update", { nb = "Makro endret", en = "Macro changed" } )
        , ( "organisation.update", { nb = "Organisasjon endret", en = "Organisation changed" } )
        , ( "preferences.update", { nb = "Innstillinger endret", en = "Preferences changed" } )
        , ( "queue.members", { nb = "Kømedlemmer endret", en = "Queue members changed" } )
        , ( "queue.update", { nb = "Kø endret", en = "Queue changed" } )
        , ( "sla.calendar", { nb = "Åpningstider endret", en = "Business hours changed" } )
        , ( "sla.order", { nb = "Rekkefølge på SLA-avtaler endret", en = "SLA plans reordered" } )
        , ( "sla.plan", { nb = "SLA-avtale endret", en = "SLA plan changed" } )
        , ( "sla.recalculate", { nb = "SLA-frister regnet på nytt", en = "SLA due times recalculated" } )
        , ( "queue.create", { nb = "Kø opprettet", en = "Queue created" } )
        , ( "organisation.create", { nb = "Organisasjon opprettet", en = "Organisation created" } )
        , ( "tag.archive", { nb = "Merke arkivert", en = "Tag archived" } )
        , ( "tag.create", { nb = "Merke opprettet", en = "Tag created" } )
        , ( "tag.restore", { nb = "Merke gjenopprettet", en = "Tag restored" } )
        , ( "tag.update", { nb = "Merke endret", en = "Tag changed" } )
        , ( "topic.archive", { nb = "Kontaktårsak arkivert", en = "Contact reason archived" } )
        , ( "topic.create", { nb = "Kontaktårsak opprettet", en = "Contact reason created" } )
        , ( "topic.restore", { nb = "Kontaktårsak gjenopprettet", en = "Contact reason restored" } )
        , ( "topic.update", { nb = "Kontaktårsak endret", en = "Contact reason changed" } )
        , ( "ticket.assist", { nb = "Assistentforslag", en = "Assistant suggestion" } )
        , ( "ticket.bulk", { nb = "Masseendring", en = "Bulk change" } )
        , ( "ticket.bulkPreview", { nb = "Masseendring forhåndsvist", en = "Bulk change previewed" } )
        , ( "ticket.create", { nb = "Sak opprettet", en = "Ticket created" } )
        , ( "ticket.customerReply", { nb = "Kunden svarte", en = "Customer replied" } )
        , ( "ticket.draft", { nb = "Utkast lagret", en = "Draft saved" } )
        , ( "ticket.followers", { nb = "Følgere endret", en = "Followers changed" } )
        , ( "ticket.link", { nb = "Koblet til problem", en = "Linked to a problem" } )
        , ( "ticket.macro", { nb = "Makro brukt", en = "Macro applied" } )
        , ( "ticket.merge", { nb = "Saker slått sammen", en = "Tickets merged" } )
        , ( "ticket.note", { nb = "Internt notat", en = "Internal note" } )
        , ( "ticket.surveyLink", { nb = "Lenke til undersøkelse laget", en = "Survey link made" } )
        , ( "ticket.rated", { nb = "Kunden ga vurdering", en = "Customer gave a rating" } )
        , ( "ticket.reply", { nb = "Svar sendt", en = "Reply sent" } )
        , ( "ticket.slaAtRisk", { nb = "SLA i faresonen", en = "SLA at risk" } )
        , ( "ticket.slaBreached", { nb = "SLA brutt", en = "SLA breached" } )
        , ( "ticket.snooze", { nb = "Sak utsatt", en = "Ticket snoozed" } )
        , ( "ticket.solve", { nb = "Sak løst", en = "Ticket solved" } )
        , ( "ticket.solveIncidents", { nb = "Hendelser løst", en = "Incidents solved" } )
        , ( "ticket.take", { nb = "Sak tatt", en = "Ticket taken" } )
        , ( "ticket.takeNext", { nb = "Neste sak tatt", en = "Next ticket taken" } )
        , ( "ticket.update", { nb = "Sak endret", en = "Ticket changed" } )
        , ( "user.create", { nb = "Bruker opprettet", en = "User created" } )
        , ( "user.deactivate", { nb = "Bruker deaktivert", en = "User deactivated" } )
        , ( "user.password", { nb = "Passord endret", en = "Password changed" } )
        , ( "user.passwordReset", { nb = "Nytt passord fra administrator", en = "Password set by an administrator" } )
        , ( "user.preferences", { nb = "Utseende endret", en = "Appearance changed" } )
        , ( "user.profile", { nb = "Profil endret", en = "Profile changed" } )
        , ( "user.reactivate", { nb = "Bruker aktivert igjen", en = "User reactivated" } )
        , ( "user.update", { nb = "Bruker endret", en = "User changed" } )
        , ( "view.create", { nb = "Visning opprettet", en = "View created" } )
        , ( "view.delete", { nb = "Visning slettet", en = "View deleted" } )
        , ( "view.update", { nb = "Visning endret", en = "View changed" } )
        ]


{-| The fields named in the changes of an audit entry.
-}
field : Locale -> String -> String
field =
    name fieldNames


fields : List String
fields =
    Dict.keys fieldNames


fieldNames : Names
fieldNames =
    Dict.fromList
        [ ( "accountManager", { nb = "Kundeansvarlig", en = "Account manager" } )
        , ( "active", { nb = "Aktiv", en = "Active" } )
        , ( "assignee", { nb = "Ansvarlig", en = "Assignee" } )
        , ( "assigneeId", { nb = "Ansvarlig", en = "Assignee" } )
        , ( "availability", { nb = "Tilgjengelighet", en = "Availability" } )
        , ( "blocked", { nb = "Blokkert", en = "Blocked" } )
        , ( "calendar", { nb = "Åpningstider", en = "Business hours" } )
        , ( "capacity", { nb = "Kapasitet", en = "Capacity" } )
        , ( "channel", { nb = "Kanal", en = "Channel" } )
        , ( "color", { nb = "Farge", en = "Colour" } )
        , ( "density", { nb = "Tetthet", en = "Density" } )
        , ( "description", { nb = "Beskrivelse", en = "Description" } )
        , ( "domain", { nb = "Domene", en = "Domain" } )
        , ( "email", { nb = "E-post", en = "Email" } )
        , ( "follower", { nb = "Følger", en = "Follower" } )
        , ( "holidays", { nb = "Fridager", en = "Holidays" } )
        , ( "hours", { nb = "Åpningstider", en = "Hours" } )
        , ( "internal", { nb = "Intern", en = "Internal" } )
        , ( "locale", { nb = "Språk", en = "Language" } )
        , ( "matchPlan", { nb = "Gjelder abonnement", en = "Applies to plan" } )
        , ( "matchQueue", { nb = "Gjelder kø", en = "Applies to queue" } )
        , ( "membersAdded", { nb = "Lagt til", en = "Added" } )
        , ( "membersRemoved", { nb = "Fjernet", en = "Removed" } )
        , ( "mode", { nb = "Utseende", en = "Appearance" } )
        , ( "mrrMinor", { nb = "MRR (øre)", en = "MRR (minor units)" } )
        , ( "name", { nb = "Navn", en = "Name" } )
        , ( "nameNb", { nb = "Norsk navn", en = "Norwegian name" } )
        , ( "note", { nb = "Internt notat", en = "Internal note" } )
        , ( "notify", { nb = "Varslet", en = "Notified" } )
        , ( "order", { nb = "Rekkefølge", en = "Order" } )
        , ( "parentId", { nb = "Produktområde", en = "Product area" } )
        , ( "plan", { nb = "Abonnement", en = "Plan" } )
        , ( "priority", { nb = "Prioritet", en = "Priority" } )
        , ( "queue", { nb = "Kø", en = "Queue" } )
        , ( "queueId", { nb = "Kø", en = "Queue" } )
        , ( "queues", { nb = "Køer", en = "Queues" } )
        , ( "reply", { nb = "Svar", en = "Reply" } )
        , ( "restricted", { nb = "Begrenset", en = "Restricted" } )
        , ( "role", { nb = "Rolle", en = "Role" } )
        , ( "rule", { nb = "Regel", en = "Rule" } )
        , ( "shared", { nb = "Delt", en = "Shared" } )
        , ( "shift", { nb = "Vakt", en = "Shift" } )
        , ( "snoozedUntil", { nb = "Utsatt til", en = "Snoozed until" } )
        , ( "status", { nb = "Status", en = "Status" } )
        , ( "subject", { nb = "Emne", en = "Subject" } )
        , ( "tag", { nb = "Merke", en = "Tag" } )
        , ( "tags", { nb = "Merker", en = "Tags" } )
        , ( "title", { nb = "Tittel", en = "Title" } )
        , ( "topic", { nb = "Kontaktårsak", en = "Contact reason" } )
        , ( "topicId", { nb = "Kontaktårsak", en = "Contact reason" } )
        , ( "type", { nb = "Type", en = "Type" } )
        , ( "waitingOn", { nb = "Venter på", en = "Waiting on" } )
        , ( "words", { nb = "Ord", en = "Words" } )
        ]


{-| The part of a permission before the dot.
-}
permissionGroup : Locale -> String -> String
permissionGroup =
    name permissionGroupNames


permissionGroups : List String
permissionGroups =
    Dict.keys permissionGroupNames


permissionGroupNames : Names
permissionGroupNames =
    Dict.fromList
        [ ( "assist", { nb = "Assistent", en = "Assistant" } )
        , ( "audit", { nb = "Revisjonslogg", en = "Audit log" } )
        , ( "automation", { nb = "Automatiseringer", en = "Automations" } )
        , ( "customer", { nb = "Kunder", en = "Customers" } )
        , ( "demo", { nb = "Demo", en = "Demo" } )
        , ( "kb", { nb = "Kunnskapsbase", en = "Knowledge base" } )
        , ( "macro", { nb = "Makroer", en = "Macros" } )
        , ( "organisation", { nb = "Organisasjoner", en = "Organisations" } )
        , ( "queue", { nb = "Køer", en = "Queues" } )
        , ( "report", { nb = "Rapporter", en = "Reports" } )
        , ( "sla", { nb = "SLA-avtaler", en = "SLA plans" } )
        , ( "shift", { nb = "Vakter", en = "Shifts" } )
        , ( "tag", { nb = "Merker", en = "Tags" } )
        , ( "ticket", { nb = "Saker", en = "Tickets" } )
        , ( "user", { nb = "Brukere", en = "Users" } )
        , ( "view", { nb = "Visninger", en = "Views" } )
        ]


permission : Locale -> String -> String
permission =
    name permissionNames


permissions : List String
permissions =
    Dict.keys permissionNames


permissionNames : Names
permissionNames =
    Dict.fromList
        [ ( "assist.use", { nb = "Bruke assistenten", en = "Use the assistant" } )
        , ( "audit.read", { nb = "Lese revisjonsloggen", en = "Read the audit log" } )
        , ( "automation.read", { nb = "Se automatiseringer", en = "See automations" } )
        , ( "automation.write", { nb = "Endre automatiseringer", en = "Change automations" } )
        , ( "shift.write", { nb = "Endre vaktplanen", en = "Change the shift plan" } )
        , ( "customer.import", { nb = "Importere kunder", en = "Import customers" } )
        , ( "customer.block", { nb = "Blokkere kunder", en = "Block customers" } )
        , ( "customer.export", { nb = "Eksportere kunder", en = "Export customers" } )
        , ( "customer.read", { nb = "Se kunder", en = "See customers" } )
        , ( "customer.write", { nb = "Endre kunder", en = "Change customers" } )
        , ( "demo.simulate", { nb = "Simulere kunder og kolleger", en = "Simulate customers and colleagues" } )
        , ( "kb.publish", { nb = "Publisere artikler", en = "Publish articles" } )
        , ( "kb.read", { nb = "Lese artikler", en = "Read articles" } )
        , ( "kb.write", { nb = "Skrive artikler", en = "Write articles" } )
        , ( "macro.read", { nb = "Se makroer", en = "See macros" } )
        , ( "macro.use", { nb = "Bruke makroer", en = "Use macros" } )
        , ( "macro.write", { nb = "Endre makroer", en = "Change macros" } )
        , ( "organisation.write", { nb = "Endre organisasjoner", en = "Change organisations" } )
        , ( "queue.manage", { nb = "Styre køer", en = "Manage queues" } )
        , ( "report.read", { nb = "Se rapporter", en = "See reports" } )
        , ( "sla.write", { nb = "Endre SLA-avtaler", en = "Change SLA plans" } )
        , ( "tag.manage", { nb = "Styre merker og kontaktårsaker", en = "Manage tags and contact reasons" } )
        , ( "ticket.assignAny", { nb = "Tildele til andre", en = "Assign to others" } )
        , ( "ticket.assignSelf", { nb = "Ta saker selv", en = "Take tickets" } )
        , ( "ticket.bulk", { nb = "Endre mange saker", en = "Change many tickets" } )
        , ( "ticket.create", { nb = "Opprette saker", en = "Create tickets" } )
        , ( "ticket.export", { nb = "Eksportere saker", en = "Export tickets" } )
        , ( "ticket.merge", { nb = "Slå sammen saker", en = "Merge tickets" } )
        , ( "ticket.note", { nb = "Skrive interne notater", en = "Write internal notes" } )
        , ( "ticket.read", { nb = "Se saker", en = "See tickets" } )
        , ( "ticket.reply", { nb = "Svare kunder", en = "Reply to customers" } )
        , ( "ticket.update", { nb = "Endre saker", en = "Change tickets" } )
        , ( "user.manage", { nb = "Styre brukere", en = "Manage users" } )
        , ( "view.save", { nb = "Lagre visninger", en = "Save views" } )
        , ( "view.share", { nb = "Dele visninger", en = "Share views" } )
        ]


{-| The five views the server makes, by their key.
-}
systemView : Locale -> String -> String
systemView =
    name systemViewNames


systemViews : List String
systemViews =
    Dict.keys systemViewNames


systemViewNames : Names
systemViewNames =
    Dict.fromList
        [ ( "system-breached", { nb = "SLA brutt", en = "Breached" } )
        , ( "system-unassigned", { nb = "Uten ansvarlig", en = "Unassigned" } )
        , ( "system-breached-unassigned", { nb = "SLA brutt og uten ansvarlig", en = "Breached and unassigned" } )
        , ( "system-pending-3", { nb = "Ventet i over 3 dager", en = "Pending over 3 days" } )
        , ( "system-my-solved", { nb = "Løst av meg denne uken", en = "My solved this week" } )
        ]
