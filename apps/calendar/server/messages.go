package main

import (
	"fmt"
	"net/http"
	"strings"
)

// Messages of the new routes, English and Norwegian. c.say picks the language of the request
// (langOf); the sentences of the legacy routes are in messages_legacy.go.
var catalog = map[string][2]string{
	"unauthenticated":     {"Sign in first.", "Logg inn først."},
	"forbidden":           {"Your role may not do this. It needs the permission \"%s\".", "Rollen din har ikke lov til dette. Det krever tillatelsen «%s»."},
	"idempotencyRequired": {"Send an Idempotency-Key header of 1 to 120 characters.", "Send en Idempotency-Key-header på 1 til 120 tegn."},
	"idempotencyReused":   {"This Idempotency-Key was already used for another request.", "Denne Idempotency-Key er brukt til en annen forespørsel."},
	"badRequest":          {"The request could not be read.", "Forespørselen kunne ikke leses."},
	"unsupportedMedia":    {"Send the body as application/json.", "Send innholdet som application/json."},
	"tooLarge":            {"The request is too large.", "Forespørselen er for stor."},
	"validation":          {"Some fields need attention.", "Noen felt må rettes."},
	"notFound":            {"Not found.", "Finnes ikke."},
	"internal":            {"Something went wrong on the server.", "Noe gikk galt på serveren."},
	"databaseDown":        {"The database does not answer.", "Databasen svarer ikke."},
	"unknownZone":         {"Unknown time zone.", "Ukjent tidssone."},
	"fieldInvalid":        {"This value is not allowed.", "Verdien er ikke tillatt."},
	"fieldRange":          {"Use a number from %d to %d.", "Bruk et tall fra %d til %d."},
	"versionRequired":     {"Send the version you are changing.", "Send versjonen du endrer."},
	"conflict":            {"Someone changed this meanwhile, so your change was not saved.", "Noen endret dette i mellomtiden, så endringen din ble ikke lagret."},
	"listNumber":          {"Use a whole number of at least %d.", "Bruk et heltall på minst %d."},
	"listPageSize":        {"Use a page size from 1 to %d.", "Bruk en sidestørrelse fra 1 til %d."},
	"listSyntax":          {"The query string is malformed.", "Spørrestrengen er ugyldig."},
	"listSort":            {"Unknown sort key.", "Ukjent sorteringsnøkkel."},
	"listDir":             {"Use asc or desc.", "Bruk asc eller desc."},
	"listDate":            {"Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD."},
	"listFilter":          {"Unknown value for this filter.", "Ukjent verdi for dette filteret."},
	"private":             {"Private", "Privat"},
	"busy":                {"Busy", "Opptatt"},
	"rangeTooLarge":       {"Ask for at most %d days at a time.", "Be om høyst %d dager om gangen."},
	"dateRequired":        {"Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD."},
	"csvStart":            {"Start", "Start"},
	"csvEnd":              {"End", "Slutt"},
	"csvTitle":            {"Title", "Tittel"},
	"csvCalendar":         {"Calendar", "Kalender"},
	"csvOrganizer":        {"Organiser", "Arrangør"},
	"csvRoom":             {"Room", "Rom"},
	"csvAttendees":        {"Attendees", "Deltakere"},
	"csvReply":            {"My reply", "Mitt svar"},
	"csvRepeats":          {"Repeats", "Gjentas"},
	"csvYes":              {"Yes", "Ja"},
	"csvNo":               {"No", "Nei"},
	"fieldRequired":       {"Fill in this field.", "Fyll ut dette feltet."},
	"fieldTooLong":        {"Use at most %d characters.", "Bruk høyst %d tegn."},
	"tooShort":            {"An event lasts at least %d minutes.", "En hendelse varer minst %d minutter."},
	"tooLong":             {"An event lasts at most %d days.", "En hendelse varer høyst %d dager."},
	"ruleUnreadable":      {"This repeat rule cannot be read.", "Gjentakelsesregelen kan ikke leses."},
	"countTooHigh":        {"Repeat at most %d times.", "Gjenta høyst %d ganger."},
	"groupEmpty":          {"This group has no members.", "Gruppen har ingen medlemmer."},
	"emailInvalid":        {"Use an email address.", "Bruk en e-postadresse."},
	"tooManyGuests":       {"Invite at most %d people.", "Inviter høyst %d personer."},
	"attendeeBusy":        {"%d guests are busy then.", "%d gjester er opptatt da."},
	"attendeeBusyOne":     {"%d guest is busy then.", "%d gjest er opptatt da."},
	"calendarNotWritable": {"You may not add events to this calendar.", "Du kan ikke legge til hendelser i denne kalenderen."},
	"attendeeOnly":        {"You are a guest: you may only reply.", "Du er gjest: du kan bare svare."},
	"notInvited":          {"You are not a guest of this event.", "Du er ikke gjest på denne hendelsen."},
	"eventCancelled":      {"This event is cancelled.", "Hendelsen er avlyst."},
	"occurrenceUnknown":   {"The series has no occurrence at that time.", "Serien har ingen forekomst på det tidspunktet."},
	"undoUnknown":         {"There is no change of yours to undo.", "Det finnes ingen endring fra deg å angre."},
	"undoExpired":         {"Too late to undo: a change can be undone for 60 seconds.", "For sent å angre: en endring kan angres i 60 sekunder."},
	"undoNotOffered":      {"A change of this and following events cannot be undone.", "En endring av denne og følgende hendelser kan ikke angres."},
	"roomBusy":            {"The room is already booked on %s.", "Rommet er allerede booket %s."},
	"roomGivenAway":       {"The room was given to another meeting at that time.", "Rommet ble gitt til et annet møte på det tidspunktet."},
	"attendeeAway":        {"%s is out of office then and has declined.", "%s er fraværende da og har takket nei."},
	"attendeeAwayMore":    {"%s and %d more are out of office then and have declined.", "%s og %d til er fraværende da og har takket nei."},
	"ownHoursOnly":        {"Only the person can change these working hours.", "Bare personen selv kan endre denne arbeidstiden."},
	"clockRequired":       {"Use a time as HH:MM.", "Bruk et klokkeslett som TT:MM."},
	"hoursOverlap":        {"This overlaps %s to %s on the same day.", "Dette overlapper %s til %s samme dag."},
	"tooManyHours":        {"Use at most %d rows.", "Bruk høyst %d rader."},
	"csvName":             {"Name", "Navn"},
	"csvEmail":            {"Email", "E-post"},
	"csvJobTitle":         {"Job title", "Stilling"},
	"csvDepartment":       {"Department", "Avdeling"},
	"csvSite":             {"Site", "Sted"},
	"csvZone":             {"Time zone", "Tidssone"},
	"csvManager":          {"Manager", "Leder"},
	"csvActive":           {"Active", "Aktiv"},
	"awayTitle":           {"Out of office", "Fraværende"},
	"awayPast":            {"The first day has already been.", "Den første dagen har allerede vært."},
	"awayTooLong":         {"Days away can span at most %d days.", "Fravær kan vare i høyst %d dager."},
	"awayOverlaps":        {"You are already out of office from %s to %s.", "Du er allerede fraværende fra %s til %s."},
	"requestDecided":      {"Somebody has already decided this request.", "Noen har allerede behandlet denne forespørselen."},
	"reasonRequired":      {"Say why, so the organiser knows what to do.", "Skriv hvorfor, så arrangøren vet hva som må gjøres."},
	"roomUnknown":         {"Unknown room.", "Ukjent rom."},
	"roomRestricted":      {"%s may only be booked by %s.", "%s kan bare bookes av %s."},
	"roomTooLong":         {"This room may be booked for at most %d minutes.", "Dette rommet kan bookes i høyst %d minutter."},
	"roomNotice":          {"This room must be booked at least %d minutes ahead.", "Dette rommet må bookes minst %d minutter i forveien."},
	"roomTooSmall":        {"%s has %d seats for %d people.", "%s har %d plasser til %d personer."},
	"tooFarAhead":         {"Rooms can be booked only as far ahead as the calendar reaches.", "Rom kan bare bookes så langt frem som kalenderen rekker."},
	"searchLength":        {"Search for at least %d characters.", "Søk etter minst %d tegn."},
	"rangeOrder":          {"The end date is before the start date.", "Sluttdatoen er før startdatoen."},
	"timeOrder":           {"The end time is before the start time.", "Sluttiden er før starttiden."},
	"csvTime":             {"Time", "Tid"},
	"csvAction":           {"Action", "Handling"},
	"csvRecord":           {"Record", "Post"},
	"csvRecordID":         {"Record id", "Post-id"},
	"csvSummary":          {"Summary", "Sammendrag"},
	"siteExists":          {"There is already a site with this name.", "Det finnes allerede et sted med dette navnet."},
	"roomExists":          {"%s already has a room with this name.", "%s har allerede et rom med dette navnet."},
	"roomDepartments":     {"Choose the departments that may book the room.", "Velg avdelingene som kan booke rommet."},
	"csvFloor":            {"Floor", "Etasje"},
	"csvFeatures":         {"Equipment", "Utstyr"},
	"csvPolicy":           {"Who may book", "Hvem kan booke"},
	"csvComing":           {"Bookings next 7 days", "Bookinger neste 7 dager"},
	"reportDate":          {"Choose the first and the last day.", "Velg første og siste dag."},
	"reportTooLong":       {"A report covers at most %d days.", "En rapport dekker høyst %d dager."},
	"noDepartment":        {"No department", "Uten avdeling"},
	"csvPeople":           {"People with a calendar", "Personer med kalender"},
	"csvMeetings":         {"Meetings", "Møter"},
	"csvHours":            {"Hours", "Timer"},
	"csvHoursPerson":      {"Hours per person and week", "Timer per person og uke"},
	"csvRepeating":        {"Repeating (%)", "Gjentas (%)"},
	"csvAverage":          {"Average people", "Personer i snitt"},
	"csvRoomName":         {"Room", "Rom"},
	"csvSeats":            {"Seats", "Plasser"},
	"csvBooked":           {"Booked hours", "Bookede timer"},
	"csvBookable":         {"Bookable hours", "Bookbare timer"},
	"csvUtilisation":      {"Used (%)", "Brukt (%)"},
	"csvBookings":         {"Bookings", "Bookinger"},
	"csvReleased":         {"Released (no-show)", "Frigitt (ingen kom)"},
	"checkInClosed":       {"Check-in is open from 5 minutes before the start to 10 minutes after it.", "Innsjekking er åpen fra 5 minutter før start til 10 minutter etter."},
	"roomNotFree":         {"The room is not free for the next %d minutes.", "Rommet er ikke ledig de neste %d minuttene."},
	"walkUpTitle":         {"Booked at the door", "Booket ved døren"},
	"csvDeclined":         {"Declined requests", "Avslåtte forespørsler"},
	"ownRole":             {"Somebody else must change your own role and account.", "Noen andre må endre rollen og kontoen din."},
	"personExists":        {"Somebody already has this address.", "Noen har allerede denne adressen."},
	"nameLength":          {"Write a name of 1 to %d characters.", "Skriv et navn på 1 til %d tegn."},
	"unknownPerson":       {"Choose somebody who is active in the company.", "Velg noen som er aktive i bedriften."},
	"ownManager":          {"A person cannot be their own manager.", "En person kan ikke være sin egen leder."},
	"holdsMeetingsOne":    {"%s organises %d coming meeting. Decide what happens to it first.", "%s arrangerer %d kommende møte. Bestem først hva som skal skje med det."},
	"holdsMeetings":       {"%s organises %d coming meetings. Decide what happens to them first.", "%s arrangerer %d kommende møter. Bestem først hva som skal skje med dem."},
	"noManager":           {"There is no active manager with a calendar who can take over the meetings.", "Det finnes ingen aktiv leder med kalender som kan overta møtene."},
	"alreadyInactive":     {"This person is already deactivated.", "Denne personen er allerede deaktivert."},
	"accountInactive":     {"This account is deactivated.", "Denne kontoen er deaktivert."},
	"notOrganizer":        {"Only meetings you organise can be cancelled.", "Bare møter du arrangerer, kan avlyses."},
	"tooManyItems":        {"Choose from 1 to %d.", "Velg fra 1 til %d."},
	"slugShape":           {"Use 3 to 40 small letters (a to z), digits and hyphens.", "Bruk 3 til 40 små bokstaver (a til z), sifre og bindestreker."},
	"slugTaken":           {"This address is taken. Choose another.", "Denne adressen er tatt. Velg en annen."},
	"windowsRequired":     {"Add at least one time of the week.", "Legg til minst ett tidsrom i uken."},
	"windowsTooShort":     {"No time of the week is %d minutes long.", "Ingen av tidsrommene er %d minutter lange."},
	"roomNeedsApproval":   {"%s must be approved each time. Choose a room you can book yourself.", "%s må godkjennes hver gang. Velg et rom du kan booke selv."},
	"hasBookingsOne":      {"%d booked time is still to come. Close the page instead, or cancel it first.", "%d booket tid gjenstår. Steng siden i stedet, eller avlys den først."},
	"hasBookings":         {"%d booked times are still to come. Close the page instead, or cancel them first.", "%d bookede tider gjenstår. Steng siden i stedet, eller avlys dem først."},
	"slotTaken":           {"This time is no longer free. Choose another.", "Denne tiden er ikke lenger ledig. Velg en annen."},
	"ownBooking":          {"This is the address of the person you are booking.", "Dette er adressen til den du booker."},
	"visitorsWaitOne":     {"Too many requests just now. Try again in %d second.", "For mange forespørsler akkurat nå. Prøv igjen om %d sekund."},
	"visitorsWait":        {"Too many requests just now. Try again in %d seconds.", "For mange forespørsler akkurat nå. Prøv igjen om %d sekunder."},
	"bookingClosed":       {"This booking can no longer be changed here. Contact %s.", "Denne bookingen kan ikke lenger endres her. Kontakt %s."},
	"notDelegate":         {"This person has not named you as a delegate.", "Denne personen har ikke gjort deg til stedfortreder."},
	"delegateSelf":        {"Choose somebody else than yourself.", "Velg en annen enn deg selv."},
	"delegateNoAccount":   {"Choose somebody who is active and signs in to Northstar.", "Velg en som er aktiv og logger inn i Northstar."},
	"delegateMayNotWrite": {"This person's role may not change calendars.", "Rollen til denne personen kan ikke endre kalendere."},
	"delegateExists":      {"This person is already your delegate.", "Denne personen er allerede din stedfortreder."},
	"delegateLimit":       {"Name at most %d delegates.", "Velg høyst %d stedfortredere."},
	"feedOwnerOnly":       {"Only the owner of a calendar gives it an address.", "Bare eieren av en kalender kan gi den en adresse."},
	"feedLimit":           {"A calendar has at most %d addresses. Take one away first.", "En kalender har høyst %d adresser. Fjern en først."},
	"ownCalendarStays":    {"Your own calendar stays on your list.", "Din egen kalender blir på listen din."},
}

// languageCookie holds the language the page is drawn in (boot.js writes it). Somebody who has not chosen a
// language reads the page in the last one used in this browser, and the server has to answer in the same.
const languageCookie = "northstar_language"

// langOf is the language the person chose (withLanguage), otherwise that of the page, otherwise the first
// language of Accept-Language: nb, no and nn give Norwegian.
func langOf(r *http.Request) string {
	if chosen, ok := r.Context().Value(languageKey{}).(string); ok {
		return chosen
	}
	if page, err := r.Cookie(languageCookie); err == nil && oneOf(page.Value, preferenceLocales) {
		return page.Value
	}
	tag := strings.ToLower(strings.TrimSpace(strings.Split(strings.Split(r.Header.Get("Accept-Language"), ",")[0], ";")[0]))
	if tag == "nb" || tag == "no" || tag == "nn" || strings.HasPrefix(tag, "nb-") || strings.HasPrefix(tag, "no-") || strings.HasPrefix(tag, "nn-") {
		return "nb"
	}
	return "en"
}

// sayCount is say for a message about n things, in the singular (the key with One) when n is 1.
func (c *Ctx) sayCount(key string, n int, args ...any) string {
	if n == 1 {
		key += "One"
	}
	return c.say(key, args...)
}

// say returns the message for key in the request's language, filled with args.
func (c *Ctx) say(key string, args ...any) string {
	texts, ok := catalog[key]
	if !ok {
		return key
	}
	text := texts[0]
	if c.lang == "nb" {
		text = texts[1]
	}
	if len(args) > 0 {
		return fmt.Sprintf(text, args...)
	}
	return text
}
