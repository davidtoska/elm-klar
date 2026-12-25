module Keys exposing (all, forModel)

{-| Every keyboard shortcut of the application, in one list (plan section 7). The global
keys work everywhere; the triage keys exist only in the inbox, so `a` or `s` never fire
on another page; the reply box's keys exist where a reply box is. A single key never
fires while typing (`Shortcut` skips text fields unless a shortcut is marked
`inInputs`), and `g` only starts sequences. `Ctrl+Enter` is not here: it is a key of the
reply box's editor (`Page.Ticket.Composer`), so it never sends a reply from elsewhere.
-}

import Api.Session as Session
import Copy
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Page.Inbox as Inbox
import Page.Ticket
import Page.Ticket.ArticlePicker as ArticlePicker
import Page.Ticket.Assistant as Assistant
import Page.Ticket.Composer as Composer
import Page.Ticket.Properties as Properties
import Route exposing (Route(..))
import Types exposing (Model, Msg(..), Session(..))


forModel : Model -> List (Shortcut Msg)
forModel model =
    let
        ( single, works ) =
            case model.session of
                SignedIn user ->
                    ( user.singleKeys, List.member "ticket.update" user.permissions )

                _ ->
                    ( True, False )
    in
    forRoute (Settings.locale model.settings) model.route { single = single, works = works }


{-| The keys of every page at once, for `ShortcutTest`: the inbox has them all.
-}
all : List (Shortcut Msg)
all =
    forRoute Locale.en (Inbox "needsReply" Nothing) { single = True, works = True }


{-| With single-key shortcuts off (WCAG 2.1.4) only `Mod+K` and Escape stay; sequences and
letters go. Someone who only reads tickets (`works` False) has no keys that change one.
-}
forRoute : Locale -> Route -> { single : Bool, works : Bool } -> List (Shortcut Msg)
forRoute l route { single, works } =
    if single then
        characterKeys l route works ++ otherKeys l route

    else
        otherKeys l route


otherKeys : Locale -> Route -> List (Shortcut Msg)
otherKeys l route =
    let
        escape label msg =
            Shortcut.shortcut Shortcut.escape (Copy.p l "Svar" "Reply") label msg |> Shortcut.inInputs

        leave =
            escape (Copy.p l "Gå ut av svarfeltet" "Leave the reply box") (TicketMsg Page.Ticket.blurComposer)
    in
    (Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (Copy.p l "Navigasjon" "Navigation") (Copy.p l "Åpne kommandopaletten" "Open the command palette") OpenPalette |> Shortcut.inInputs)
        :: (case route of
                Ticket _ ->
                    [ leave ]

                TicketAssist _ ->
                    [ leave ]

                Inbox _ _ ->
                    [ escape (Copy.p l "Tilbake til køen" "Back to the queue") (InboxMsg Inbox.FocusQueue) ]

                _ ->
                    []
           )


characterKeys : Locale -> Route -> Bool -> List (Shortcut Msg)
characterKeys l route works =
    let
        key c =
            Shortcut.char c

        go keys label target =
            Shortcut.shortcut (Shortcut.sequence [ key 'g', key keys ]) (Copy.p l "Navigasjon" "Navigation") label (Go target)

        global =
            [ go 'd' (Copy.p l "Gå til oversikten" "Go to the dashboard") Dashboard
            , go 'i' (Copy.p l "Gå til innboksen" "Go to the inbox") (Inbox "needsReply" Nothing)
            , go 't' (Copy.p l "Gå til sakene" "Go to the tickets") (Tickets "")
            , go 'c' (Copy.p l "Gå til kundene" "Go to the customers") (Customers "")
            , go 'o' (Copy.p l "Gå til organisasjonene" "Go to the organisations") (Organisations "")
            , go 'k' (Copy.p l "Gå til kunnskapsbasen" "Go to the knowledge base") (Kb Nothing)
            , go 's' (Copy.p l "Gå til søket" "Go to the search") (Search "")
            , Shortcut.shortcut (key 'c') (Copy.p l "Navigasjon" "Navigation") (Copy.p l "Ny sak" "New ticket") (Go NewTicket)
            , Shortcut.shortcut (key '/') (Copy.p l "Navigasjon" "Navigation") (Copy.p l "Søk" "Search") FocusSearch
            , Shortcut.shortcut (key '?') (Copy.p l "Hjelp" "Help") (Copy.p l "Vis hurtigtastene" "Show the keyboard shortcuts") OpenHelp
            ]

        ticketGroup =
            Copy.p l "Svar" "Reply"

        macro =
            Shortcut.shortcut (key 'm') ticketGroup (Copy.p l "Velg en makro" "Pick a macro") (TicketMsg Page.Ticket.openMacros)

        article =
            Shortcut.shortcut (key 'i') ticketGroup (Copy.p l "Sett inn en artikkel" "Insert an article") (TicketMsg (Page.Ticket.ComposerMsg (Composer.ArticlesMsg ArticlePicker.openMsg)))

        tags =
            Shortcut.shortcut (key 'l') inboxGroup (Copy.p l "Gå til merkene" "Go to the tags") (TicketMsg (Page.Ticket.PropertiesMsg Properties.focusTags))

        inboxGroup =
            Copy.p l "Innboks" "Inbox"

        triage c label msg =
            Shortcut.shortcut (key c) inboxGroup label (InboxMsg msg)

        assist =
            [ Shortcut.shortcut (key '.') assistGroup (Copy.p l "Åpne assistenten" "Open the assistant") (TicketMsg (Page.Ticket.AssistantMsg Assistant.openMsg))
            , Shortcut.shortcut (Shortcut.shift (key '.')) assistGroup (Copy.p l "Godkjenn alle forslag fra assistenten" "Approve all the assistant's proposals") (TicketMsg (Page.Ticket.AssistantMsg Assistant.approveAll))
            ]

        assistGroup =
            Copy.p l "Assistent" "Assistant"

        only keys =
            if works then
                keys

            else
                []

        ticketKeys =
            only <|
                [ Shortcut.shortcut (key 'a') inboxGroup (Copy.p l "Tildel meg" "Assign to me") (TicketMsg Page.Ticket.AssignToMe)
                , Shortcut.shortcut (key 'u') inboxGroup (Copy.p l "Fjern tildeling" "Unassign") (TicketMsg Page.Ticket.Unassign)
                , Shortcut.shortcut (key 'p') inboxGroup (Copy.p l "Sett på vent" "Set pending") (TicketMsg (Page.Ticket.SetPending "customer"))
                , Shortcut.shortcut (key 's') inboxGroup (Copy.p l "Løs" "Solve") (TicketMsg (Page.Ticket.SetStatus "solved"))
                , Shortcut.shortcut (key 'z') inboxGroup (Copy.p l "Utsett ett døgn" "Snooze for a day") (TicketMsg Page.Ticket.SnoozeDay)
                , Shortcut.shortcut (key 'r') ticketGroup (Copy.p l "Svar" "Reply") (TicketMsg (Page.Ticket.Write False))
                , Shortcut.shortcut (key 'n') ticketGroup (Copy.p l "Internt notat" "Internal note") (TicketMsg (Page.Ticket.Write True))
                , triage 'x' (Copy.p l "Ta neste" "Take next") Inbox.TakeNext
                , tags
                , macro
                , article
                ]
                    ++ assist
    in
    global
        ++ (case route of
                Ticket _ ->
                    ticketKeys

                TicketAssist _ ->
                    ticketKeys

                Inbox _ _ ->
                    [ triage 'j' (Copy.p l "Neste sak" "Next ticket") (Inbox.Move 1)
                    , triage 'k' (Copy.p l "Forrige sak" "Previous ticket") (Inbox.Move -1)
                    ]
                        ++ only
                            ([ triage 'a' (Copy.p l "Tildel meg" "Assign to me") Inbox.Assign
                             , triage 'u' (Copy.p l "Fjern tildeling" "Unassign") Inbox.Unassign
                             , Shortcut.shortcut (key 'r') inboxGroup (Copy.p l "Svar" "Reply") (InboxMsg (Inbox.Reply False))
                             , Shortcut.shortcut (key 'n') inboxGroup (Copy.p l "Internt notat" "Internal note") (InboxMsg (Inbox.Reply True))
                             , macro
                             , article
                             , tags
                             , triage 'p' (Copy.p l "Sett på vent" "Set pending") Inbox.Pending
                             , triage 's' (Copy.p l "Løs" "Solve") Inbox.Solve
                             , triage 'z' (Copy.p l "Utsett ett døgn" "Snooze for a day") Inbox.Snooze
                             , triage 'x' (Copy.p l "Ta neste" "Take next") Inbox.TakeNext
                             ]
                                ++ assist
                            )

                _ ->
                    []
           )
