module Copy.Change exposing
    ( Terms
    , appliesNow
    , appliesOn
    , bulkExtend
    , bulkExtended
    , cancelAtEnd
    , cancelChange
    , cancelChangeDone
    , changeApplied
    , changeLine
    , changePlan
    , changeScheduled
    , closeLabel
    , closedBody
    , closedDelete
    , closedDownloads
    , closedTitle
    , compareLabel
    , confirmChange
    , currentColumn
    , dayCount
    , downloadAudit
    , downloadInvoices
    , downloadMembers
    , endQuestion
    , endingText
    , extendDone
    , extendTitle
    , fieldInterval
    , fieldPeriodPrice
    , fieldPlan
    , fieldSeats
    , noRestoreRight
    , noneEnds
    , noneFree
    , pendingTarget
    , pendingText
    , pendingTitle
    , previewFailed
    , previewHint
    , previewMoved
    , previewTitle
    , reasonLabel
    , restore
    , restoreBilling
    , resume
    , resumeDone
    , seatsHint
    , sendExtend
    , targetColumn
    , totalLine
    , trialLimit
    , usageAfter
    )

{-| The words of S20: the Change plan dialog, the scheduled-change alert, cancel and resume, the
extended trial and the page of a closed organisation. Norwegian first, as in `Copy.Invoices`.
-}

import Copy.Count exposing (counted)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


changePlan : Locale -> String
changePlan locale =
    pick locale "Endre plan" "Change plan"


compareLabel : Locale -> String
compareLabel locale =
    pick locale "Nåværende plan og ny plan" "Current plan and new plan"


currentColumn : Locale -> String
currentColumn locale =
    pick locale "Nå" "Now"


targetColumn : Locale -> String
targetColumn locale =
    pick locale "Etter endringen" "After the change"


fieldPlan : Locale -> String
fieldPlan locale =
    pick locale "Plan" "Plan"


fieldInterval : Locale -> String
fieldInterval locale =
    pick locale "Betalingsperiode" "Billing interval"


fieldSeats : Locale -> String
fieldSeats locale =
    pick locale "Seter" "Seats"


fieldPeriodPrice : Locale -> String
fieldPeriodPrice locale =
    pick locale "Pris per periode" "Price per period"


seatsHint : Locale -> String
seatsHint locale =
    pick locale "Ikke færre enn aktive medlemmer." "Not fewer than the active members."


appliesNow : Locale -> String
appliesNow locale =
    pick locale "Gjelder nå" "Applies now"


appliesOn : Locale -> String -> String
appliesOn locale date =
    pick locale ("Gjelder fra " ++ date) ("Applies on " ++ date)


previewTitle : Locale -> String
previewTitle locale =
    pick locale "Slik blir fakturaen" "What you will be invoiced"


previewHint : Locale -> String
previewHint locale =
    pick locale "Endre plan, periode eller antall seter for å se prisen." "Change the plan, the interval or the seats to see the price."


previewFailed : Locale -> String
previewFailed locale =
    pick locale "Prisen kunne ikke beregnes." "The price could not be worked out."


previewMoved : Locale -> String
previewMoved locale =
    pick locale "Prisen har endret seg. Sjekk den nye summen og bekreft på nytt." "The price changed. Check the new total and confirm again."


{-| How usage is priced around a scheduled change of plan, and what a month's usage as of late would cost
on the new plan (Nothing when it would cost nothing extra).
-}
usageAfter : Locale -> { plan : String, extra : Maybe String } -> String
usageAfter locale { plan, extra } =
    pick locale
        "Bruk faktureres i tillegg, måneden etter. Måneden planen endres i, regnes med det den største av de to planene inkluderer."
        "Usage is billed in addition, a month later. The month the plan changes in is priced with what the larger of the two plans includes."
        ++ (case extra of
                Just amount ->
                    pick locale
                        (" Deretter ville bruk som i forrige måned og hittil i denne koste opptil " ++ amount ++ " i måneden på " ++ plan ++ ", før MVA.")
                        (" After that, usage like that of last month and this month so far would cost up to " ++ amount ++ " per month on " ++ plan ++ ", before VAT.")

                Nothing ->
                    ""
           )


totalLine : Locale -> String -> String
totalLine locale amount =
    pick locale ("Å betale nå: " ++ amount) ("To pay now: " ++ amount)


confirmChange : Locale -> String
confirmChange locale =
    pick locale "Bekreft endring" "Confirm change"


closeLabel : Locale -> String
closeLabel locale =
    pick locale "Lukk" "Close"


changeApplied : Locale -> String
changeApplied locale =
    pick locale "Planen er endret." "The plan has been changed."


changeScheduled : Locale -> String -> String
changeScheduled locale date =
    pick locale ("Endringen er planlagt til " ++ date ++ ".") ("The change is scheduled for " ++ date ++ ".")


pendingTitle : Locale -> String
pendingTitle locale =
    pick locale "Planlagt endring" "Scheduled change"


type alias Terms =
    { plan : String, seats : Int, interval : String }


{-| A scheduled change: the terms now, the terms to come and the date. How often it is billed is said when
that changes, and is all that is said when nothing else does.
-}
pendingText : Locale -> Terms -> Terms -> String -> String
pendingText locale now next from =
    let
        target =
            next.plan ++ pick locale " med " " with " ++ counted locale next.seats (pick locale "sete" "seat") (pick locale "seter" "seats")
    in
    if now.interval == next.interval then
        pick locale ("Går over til " ++ target ++ " fra " ++ from) ("Changes to " ++ target ++ " on " ++ from)

    else if now.plan == next.plan && now.seats == next.seats then
        pick locale ("Går over til " ++ billing locale next.interval ++ " fra " ++ from) ("Changes to " ++ billing locale next.interval ++ " on " ++ from)

    else
        pick locale
            ("Går over til " ++ target ++ " og " ++ billing locale next.interval ++ " fra " ++ from)
            ("Changes to " ++ target ++ " and " ++ billing locale next.interval ++ " on " ++ from)


{-| What a scheduled change goes to, in few words: the plan, or the billing when only that changes.
-}
pendingTarget : Locale -> Terms -> Terms -> String
pendingTarget locale now next =
    if now.plan == next.plan && now.interval /= next.interval then
        billing locale next.interval

    else
        next.plan


billing : Locale -> String -> String
billing locale interval =
    if interval == "year" then
        pick locale "årlig betaling" "yearly billing"

    else
        pick locale "månedlig betaling" "monthly billing"


cancelChange : Locale -> String
cancelChange locale =
    pick locale "Avbryt endringen" "Cancel change"


cancelChangeDone : Locale -> String
cancelChangeDone locale =
    pick locale "Den planlagte endringen er avbrutt." "The scheduled change was cancelled."


cancelAtEnd : Locale -> String
cancelAtEnd locale =
    pick locale "Avslutt ved periodens slutt" "Cancel at period end"


endQuestion : Locale -> { date : String, pending : Maybe String } -> { question : String, message : String, consequences : List String, confirm : String }
endQuestion locale { date, pending } =
    { question = pick locale "Avslutte abonnementet?" "Cancel the subscription?"
    , message =
        pick locale
            ("Abonnementet avsluttes " ++ date ++ ". Til da kan det gjenopptas her.")
            ("The subscription ends on " ++ date ++ ". Until then it can be resumed here.")
    , consequences =
        [ pick locale "Alt fungerer som før til den datoen." "Everything works as before until that date."
        , pick locale "Deretter stenges organisasjonen: medlemmene kan ikke lenger bruke Console, og API-nøklene slutter å virke." "After it the organisation is closed: its members can no longer use Console, and its API keys stop working."
        , pick locale "Det kommer ingen flere fakturaer." "No more invoices are issued."
        ]
            ++ (case pending of
                    Just plan ->
                        [ pick locale ("Den planlagte endringen til " ++ plan ++ " faller bort, også om abonnementet gjenopptas.") ("The scheduled change to " ++ plan ++ " is dropped, also if the subscription is resumed.") ]

                    Nothing ->
                        []
               )
    , confirm = cancelAtEnd locale
    }


endingText : Locale -> String -> String
endingText locale date =
    pick locale ("Abonnementet avsluttes " ++ date ++ ". Alt fungerer til da.") ("The subscription ends on " ++ date ++ ". Everything works until then.")


resume : Locale -> String
resume locale =
    pick locale "Gjenoppta abonnementet" "Resume subscription"


resumeDone : Locale -> String
resumeDone locale =
    pick locale "Abonnementet fortsetter." "The subscription continues."


extendTitle : Locale -> String
extendTitle locale =
    pick locale "Forleng prøveperioden" "Extend trial"


dayCount : Locale -> String
dayCount locale =
    pick locale "Antall dager (1-30)" "Days (1-30)"


reasonLabel : Locale -> String
reasonLabel locale =
    pick locale "Begrunnelse" "Reason"


sendExtend : Locale -> String
sendExtend locale =
    pick locale "Forleng" "Extend"


extendDone : Locale -> String
extendDone locale =
    pick locale "Prøveperioden er forlenget." "The trial was extended."


trialLimit : Locale -> String
trialLimit locale =
    pick locale "En prøveperiode kan forlenges høyst to ganger." "A trial can be extended twice at most."



-- THE CLOSED ORGANISATION


closedTitle : Locale -> String
closedTitle locale =
    pick locale "Organisasjonen er stengt" "Organisation closed"


{-| What the person may do is in the text: download, restore, both or neither.
-}
closedBody : Locale -> { download : Bool, restore : Bool } -> String -> String -> String
closedBody locale may name date =
    let
        offer =
            case ( may.download, may.restore ) of
                ( True, True ) ->
                    pick locale " Du kan laste ned dataene dine eller gjenopprette organisasjonen." " You can download your data or restore the organisation."

                ( True, False ) ->
                    pick locale " Du kan laste ned dataene dine." " You can download your data."

                ( False, True ) ->
                    pick locale " Du kan gjenopprette organisasjonen." " You can restore the organisation."

                ( False, False ) ->
                    ""
    in
    pick locale (name ++ " ble stengt " ++ date ++ ".") (name ++ " was closed on " ++ date ++ ".") ++ offer


closedDelete : Locale -> String -> String
closedDelete locale date =
    pick locale ("Dataene fjernes " ++ date ++ ".") ("The data is removed on " ++ date ++ ".")


closedDownloads : Locale -> String
closedDownloads locale =
    pick locale "Last ned" "Downloads"


downloadMembers : Locale -> String
downloadMembers locale =
    pick locale "Medlemmer (CSV)" "Members (CSV)"


downloadInvoices : Locale -> String
downloadInvoices locale =
    pick locale "Fakturaer (CSV)" "Invoices (CSV)"


downloadAudit : Locale -> String
downloadAudit locale =
    pick locale "Revisjonslogg (CSV)" "Audit log (CSV)"


restore : Locale -> String
restore locale =
    pick locale "Gjenopprett organisasjonen" "Restore organisation"


restoreBilling : Locale -> String
restoreBilling locale =
    pick locale
        "Når du gjenoppretter organisasjonen, fortsetter perioden som allerede er fakturert, til den er over. Er den over, starter en ny periode i dag, og den faktureres med en gang."
        "When you restore the organisation, the period that is already invoiced goes on until it ends. If it has ended, a new period starts today and is invoiced at once."


noRestoreRight : Locale -> String
noRestoreRight locale =
    pick locale "Be en eier om å gjenopprette organisasjonen." "Ask an owner to restore the organisation."


bulkExtend : Locale -> String
bulkExtend locale =
    pick locale "Forleng prøve…" "Extend trial…"


bulkExtended : Locale -> Int -> Int -> String
bulkExtended locale extended skipped =
    pick locale
        (counted locale extended "prøveperiode forlenget" "prøveperioder forlenget" ++ ", " ++ Format.int locale skipped ++ " hoppet over (ikke i prøve eller ved grensen).")
        (counted locale extended "trial extended" "trials extended" ++ ", " ++ Format.int locale skipped ++ " skipped (not in trial, or at the limit).")


noneEnds : Locale -> String -> String
noneEnds locale date =
    pick locale
        ("Abonnementet avsluttes " ++ date ++ ". Det kommer ingen flere fakturaer.")
        ("The subscription ends on " ++ date ++ ". No more invoices will be issued.")


noneFree : Locale -> String -> String
noneFree locale date =
    pick locale
        ("Prøveperioden slutter " ++ date ++ " uten betalingsmåte. Organisasjonen går over til gratisplanen, og det kommer ingen faktura.")
        ("The trial ends on " ++ date ++ " without a payment method. The organisation moves to the free plan and no invoice is issued.")


changeLine : Locale -> { kind : String, fromPlan : String, toPlan : String, fromSeats : Int, toSeats : Int, fromInterval : String, toInterval : String } -> String
changeLine locale c =
    let
        seatWord n =
            pick locale (counted locale n "brukerplass" "brukerplasser") (counted locale n "seat" "seats")

        seatChange =
            pick locale "brukerplasser fra " "seats from " ++ Format.int locale c.fromSeats ++ pick locale " til " " to " ++ Format.int locale c.toSeats

        intervalChange =
            if c.toInterval == "year" then
                pick locale "betaling fra månedlig til årlig" "billing from monthly to yearly"

            else
                pick locale "betaling fra årlig til månedlig" "billing from yearly to monthly"

        when holds text =
            if holds then
                Just text

            else
                Nothing

        planChange =
            pick locale "Plan fra " "Plan from " ++ c.fromPlan ++ pick locale " til " " to " ++ c.toPlan

        change =
            if c.fromPlan == "" then
                pick locale "Startet på " "Started on " ++ c.toPlan ++ pick locale " med " " with " ++ seatWord c.toSeats

            else
                case
                    List.filterMap identity
                        [ when (c.fromPlan /= c.toPlan) planChange
                        , when (c.fromSeats /= c.toSeats) seatChange
                        , when (c.fromInterval /= c.toInterval) intervalChange
                        ]
                of
                    [] ->
                        c.toPlan ++ ", " ++ seatWord c.toSeats

                    first :: rest ->
                        String.join ", " ((String.toUpper (String.left 1 first) ++ String.dropLeft 1 first) :: rest)
    in
    case c.kind of
        "scheduled" ->
            pick locale "Planlagt: " "Scheduled: " ++ change

        "cancelChange" ->
            pick locale "Planlagt endring avbrutt: " "Scheduled change cancelled: " ++ change

        "cancel" ->
            pick locale "Avsluttes ved periodens slutt" "Cancelled at the end of the period"

        "resume" ->
            pick locale "Gjenopptatt" "Resumed"

        "trialEnded" ->
            pick locale "Prøveperioden sluttet: " "The trial ended: " ++ planChange

        _ ->
            change
