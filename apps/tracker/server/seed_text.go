package main

import (
	"fmt"
	"math/rand/v2"
	"strings"
)

// Seed text is English (the demo company is Northwind Labs); the screens' own texts are in both
// languages. Titles are built from parts: about 60 shared objects plus 8 per project, 24 verbs
// per type, 20 tails and a handful of bug sentences, so a small seed never repeats a title often.

var sharedObjects = []string{
	"login flow", "invoice export", "search index", "email templates", "permission checks", "dashboard charts",
	"upload limits", "retry logic", "audit trail", "notification settings", "pagination", "date handling",
	"webhook delivery", "cache invalidation", "onboarding wizard", "report scheduler", "session timeout",
	"rate limiting", "payment retries", "keyboard shortcuts", "dark theme", "import wizard", "role mapping",
	"health checks", "build pipeline", "error pages", "data export", "tenant settings", "address form",
	"tax rules", "profile page", "team directory", "file previews", "bulk actions", "saved filters",
	"activity feed", "user avatars", "language switcher", "password reset", "two-factor prompt",
	"usage limits", "export to CSV", "inline editing", "tooltips", "empty states", "loading skeletons",
	"breadcrumbs", "table sorting", "column picker", "currency display", "time zone handling",
	"mobile layout", "print stylesheet", "accessibility labels", "focus order", "release notes page",
	"API tokens", "status page", "scheduled jobs", "backup job",
}

var projectObjects = map[string][]string{
	"WEB": {"checkout page", "product gallery", "cookie banner", "landing page", "cart summary", "order history", "help center", "wishlist"},
	"API": {"partner endpoints", "OpenAPI spec", "webhook signatures", "pagination cursors", "API keys page", "sandbox environment", "SDK examples", "error catalogue"},
	"MOB": {"push notifications", "biometric unlock", "offline queue", "deep links", "app startup", "camera upload", "settings screen", "tab bar"},
	"INF": {"load balancer", "container images", "TLS certificates", "log shipping", "autoscaling rules", "database replica", "DNS records", "staging cluster"},
	"DAT": {"ingest job", "warehouse schema", "nightly aggregates", "event stream", "data catalogue", "report cache", "dedupe step", "backfill script"},
	"DSN": {"button variants", "colour tokens", "icon set", "form field spacing", "modal pattern", "typography scale", "chart palette", "dark tokens"},
	"BIL": {"invoice PDF", "plan upgrade", "proration", "VAT numbers", "payment methods", "dunning emails", "credit notes", "usage meter"},
	"INT": {"CRM connector", "calendar sync", "chat bot", "single sign-on", "webhook relay", "import mapping", "accounting export", "marketplace listing"},
	"SEC": {"access review", "secret rotation", "audit export", "password policy", "dependency scan", "session revocation", "IP allow list", "pen test findings"},
	"SUP": {"ticket form", "reply templates", "satisfaction survey", "status updates", "knowledge base", "contact page", "chat widget", "escalation rules"},
	"LAB": {"prototype", "voice input", "map view", "offline sync experiment", "gesture shortcuts", "AR preview", "battery profile", "sketch import"},
	"LEG": {"old portal login", "report archive", "fax gateway", "legacy export", "batch printer", "paper forms", "ftp import", "retirement checklist"},
}

var storyVerbs = []string{"Add", "Support", "Show", "Allow export of", "Let admins configure", "Enable", "Redesign", "Introduce", "Add filters to", "Add a summary to", "Make editable:", "Remember the last choice in", "Add a shortcut to", "Offer a preview of", "Explain", "Add search to", "Show history of", "Let users hide", "Add undo to", "Highlight changes in", "Add an empty state to", "Group by team:", "Surface errors in", "Add sorting to"}
var taskVerbs = []string{"Refactor", "Migrate", "Document", "Upgrade", "Clean up", "Add tests for", "Rename", "Remove unused code from", "Review", "Set up monitoring for", "Speed up", "Simplify", "Validate", "Cache", "Investigate", "Split", "Profile", "Harden", "Log more detail in", "Replace the library behind", "Write a runbook for", "Archive old data of", "Reduce noise in", "Tidy"}
var tails = []string{"for large accounts", "on slow networks", "after the last release", "in Safari", "with empty data", "for new customers", "under load", "in the admin area", "for partners", "when offline", "before launch", "in the mobile layout", "for the Norwegian market", "in the nightly job", "with long names", "across time zones", "behind the feature flag", "for read-only users", "in the sandbox", ""}

var bugTemplates = []string{
	"Crash when %[2]s on %[3]s",
	"%[1]s is wrong after %[4]s",
	"%[1]s not saved when %[2]s",
	"%[1]s shows stale data on %[3]s",
	"Error 500 from %[1]s when %[2]s",
	"%[1]s flickers on %[3]s",
	"%[1]s ignores the setting after %[4]s",
	"Duplicate entries in %[1]s after %[4]s",
}
var bugActions = []string{"saving twice", "pasting long text", "opening two tabs", "rotating the screen", "uploading a large file", "searching with an apostrophe", "switching language", "going offline", "resizing the window", "using the back button", "sorting by date", "clearing the filter", "importing a file", "using emoji", "signing in again"}
var bugPlaces = []string{"Firefox", "Safari", "small screens", "the settings page", "the dashboard", "iOS 17", "Android 14", "the print view", "slow connections", "the admin area", "Edge", "the sandbox", "tablets", "the staging site"}
var bugEvents = []string{"the last deploy", "a timeout", "a retry", "a role change", "a clock change", "a restore from backup", "a cache flush", "a refresh", "daylight saving time", "an import"}

var epicNames = []string{"Self-service onboarding", "Multi-tenant settings", "Faster search", "Audit and compliance", "Partner API v2", "Offline mode", "Billing overhaul", "Accessibility pass", "Observability stack", "Data warehouse", "Design tokens", "Single sign-on", "Usage analytics", "Notification center", "Import and export", "Performance budget"}
var epicQualifiers = []string{"", " 2026", " 2027", " phase 2", " for partners", " for enterprise", " (pilot)", " for mobile", " in the admin area", " and reporting", " groundwork", " rollout", " clean-up", " for Norway", " for new customers", " v3", " follow-up", " in the sandbox", " for support", " with guardrails", " second wave", " wrap-up", " for EU", " for trials"}

var stepsPool = []string{"Sign in as a normal user", "Open the project page", "Open the issue list and filter by label", "Click New in the top bar", "Fill in the form and leave one field empty", "Press Save twice quickly", "Switch the language to Norwegian", "Reload the page", "Scroll to the bottom of the list", "Open the menu on the second row", "Paste a long text into the field", "Log out and sign in again", "Use the back button after saving", "Resize the window to a phone width", "Turn on dark mode", "Open the same page in a second tab", "Disconnect the network", "Export the table to CSV", "Select three rows and open bulk edit", "Wait for the session to time out"}
var expectedPool = []string{"The change is saved and a confirmation appears.", "The page keeps the filter and the scroll position.", "The list shows the newest item first.", "No error is shown.", "The text is cut with an ellipsis and a tooltip.", "The total matches the sum of the rows.", "The form tells me which field is wrong.", "The setting is remembered after a reload."}
var actualPool = []string{"The page shows a blank area for about two seconds.", "An error toast appears with a technical message.", "The previous value comes back after a reload.", "The row appears twice until I refresh.", "The total is off by one.", "The button stays disabled.", "The layout overlaps on narrow screens.", "Nothing happens and the console shows a 409."}
var envPool = []string{"Firefox 128 on Windows 11", "Safari 17 on macOS 14", "Chrome 126 on Android 14", "Edge 126 on Windows 11", "Safari on iPadOS 17", "Chrome 125 on Linux"}
var logPool = []string{
	"```\nTypeError: Cannot read properties of undefined (reading 'id')\n    at render (list.js:218)\n    at flush (queue.js:41)\n```",
	"```\nERROR 2026-11-30T08:12:44Z request failed status=409 path=/api/issues\n```",
	"```\npanic: runtime error: index out of range [3] with length 3\n```",
	"```\nWARN  retry 3/5 after timeout (4000 ms) upstream=billing\n```",
}
var criteriaPool = []string{"The result is visible without a reload", "A keyboard user can reach every control", "Texts exist in English and Norwegian", "Empty and error states are designed", "The change is covered by a test", "Large accounts stay fast", "The audit trail records who changed what", "The mobile layout works at 375 px wide", "Existing data keeps working", "The settings page explains the option"}
var personas = []string{"project lead", "developer", "support agent", "finance admin", "new customer", "partner engineer", "auditor", "team member"}
var goalsPool = []string{"Ship %s to the pilot customers", "Cut the open bugs in %s by half", "Make %s fast enough for the largest account", "Finish the design review of %s", "Move %s to the new platform", "Close the loop on the feedback about %s", "Reach feature parity for %s", "Harden %s before the audit", "Document %s for the support team", "Remove the manual steps from %s", "Prepare %s for the autumn release", "Stabilise %s after the migration", "Give %s a proper empty and error state", "Get %s through accessibility testing", "Decide what to do about %s", "Measure %s before changing it", "Roll out %s to everyone", "Hand %s over to the new owner", "Reduce the support requests about %s", "Test %s with real data", "Cover %s with automated tests", "Simplify %s for new users", "Finish what is left of %s", "Prove that %s works under load"}

var commentOpeners = []string{"I looked at this again this morning.", "Thanks for the details.", "Quick update from my side.", "Picking this up after the stand-up.", "I tried to reproduce it.", "Reading back through the thread.", "Following up on the discussion.", "A note before I forget.", "I had a look at the logs.", "Short status."}
var commentMiddles = []string{"It happens only with large accounts.", "The staging data does not show it.", "The fix is small but touches the shared form.", "I need a decision from design before I continue.", "It looks related to the last release.", "The customer confirmed the steps.", "The estimate was too low, there is a migration involved.", "I added a test that covers the edge case.", "The workaround is to reload the page.", "It is not a regression, it was always like this."}
var commentClosers = []string{"Will report back tomorrow.", "Can someone review the branch?", "Moving it to the next sprint if nobody objects.", "Let me know if the scope should change.", "I will update the description.", "Please check the Norwegian copy as well.", "No rush, but it blocks the demo.", "Thanks!", "I will pair with a colleague on it.", "Closing the loop here."}

// textGen draws titles and bodies; every draw uses the seed's own generator.
type textGen struct {
	rng    *rand.Rand
	titles map[string]int
	limit  int
}

func newTextGen(rng *rand.Rand, limit int) *textGen {
	return &textGen{rng: rng, titles: map[string]int{}, limit: limit}
}

func (g *textGen) pick(list []string) string { return list[g.rng.IntN(len(list))] }

func (g *textGen) object(key string) string {
	if own := projectObjects[key]; len(own) > 0 && g.rng.IntN(100) < 40 {
		return g.pick(own)
	}
	return g.pick(sharedObjects)
}

func capital(s string) string {
	if s == "" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}

// title draws a title for an issue type and a project, trying again when the same title was
// already used `limit` times.
func (g *textGen) title(typ, key string) string {
	var t string
	for try := 0; try < 8; try++ {
		switch typ {
		case "epic":
			t = g.pick(epicNames) + g.pick(epicQualifiers)
		case "bug":
			t = fmt.Sprintf(g.pick(bugTemplates), capital(g.object(key)), g.pick(bugActions), g.pick(bugPlaces), g.pick(bugEvents))
		case "story":
			t = g.pick(storyVerbs) + " " + g.object(key)
			if tail := g.pick(tails); tail != "" {
				t += " " + tail
			}
		default:
			t = g.pick(taskVerbs) + " " + g.object(key)
			if tail := g.pick(tails); tail != "" {
				t += " " + tail
			}
		}
		if g.titles[t] < g.limit {
			break
		}
	}
	g.titles[t]++
	return t
}

// description is Markdown: steps to reproduce for a bug (sometimes with a log or a table),
// acceptance criteria for a story, a checklist for a task, a goal for an epic.
func (g *textGen) description(typ, title string, withSteps bool) string {
	var b strings.Builder
	switch typ {
	case "bug":
		if !withSteps {
			return "It does not work for me. Please have a look."
		}
		b.WriteString("## Steps to reproduce\n\n")
		n := 2 + g.rng.IntN(3)
		for i := 0; i < n; i++ {
			fmt.Fprintf(&b, "%d. %s\n", i+1, g.pick(stepsPool))
		}
		fmt.Fprintf(&b, "\n## Expected\n\n%s\n\n## Actual\n\n%s\n\nEnvironment: %s.\n", g.pick(expectedPool), g.pick(actualPool), g.pick(envPool))
		switch g.rng.IntN(5) {
		case 0:
			b.WriteString("\n" + g.pick(logPool) + "\n")
		case 1:
			fmt.Fprintf(&b, "\n| Browser | Reproduced |\n| --- | --- |\n| %s | yes |\n| %s | no |\n", g.pick(envPool), g.pick(envPool))
		}
	case "story":
		fmt.Fprintf(&b, "As a %s I want this so that my work needs fewer steps: %s.\n\n## Acceptance criteria\n\n", g.pick(personas), strings.ToLower(title))
		for _, i := range g.rng.Perm(len(criteriaPool))[:3+g.rng.IntN(2)] {
			fmt.Fprintf(&b, "- [ ] %s\n", criteriaPool[i])
		}
	case "epic":
		fmt.Fprintf(&b, "## Goal\n\n%s. The stories below are small enough to finish in one sprint each.\n\n## Not in scope\n\n- A redesign of the whole page\n- Changes for guests\n", title)
	default:
		fmt.Fprintf(&b, "## Scope\n\n%s.\n\n", capital(strings.ToLower(title)))
		for _, i := range g.rng.Perm(len(criteriaPool))[:2+g.rng.IntN(3)] {
			fmt.Fprintf(&b, "- [ ] %s\n", criteriaPool[i])
		}
		if g.rng.IntN(6) == 0 {
			b.WriteString("\nOwner of the follow-up: whoever picks this up first.\n")
		}
	}
	return b.String()
}

// supportDescription is what a customer writes into the request form.
func (g *textGen) supportDescription(title string) string {
	openers := []string{"Hello, since yesterday we have a problem.", "Hi, can you help us?", "Good morning, a colleague noticed this.", "We are about to go live and need this."}
	return fmt.Sprintf("%s\n\n%s.\n\nIt affects about %d of our users. %s\n\nBest regards", g.pick(openers), capital(strings.ToLower(title)), 3+g.rng.IntN(60), g.pick(actualPool))
}

// comment returns the k-th comment text of an issue; k below 1000 never repeats for one issue
// because the step 37 is coprime with 1000.
func commentText(issue int64, k int) string {
	i := (int(issue)*7 + k*37) % 1000
	return commentOpeners[i%10] + " " + commentMiddles[(i/10)%10] + " " + commentClosers[(i/100)%10]
}

// commentSlots is what a situational comment is filled from: the issue's own data.
type commentSlots struct {
	issue, key, dup  string // id of the issue (for the hash), its key, a neighbour's key
	reporter, helper string // first names
	release          string
}

// Six situations with eight variants each: %[1]s reporter, %[2]s helper, %[3]s key, %[4]s
// duplicate key, %[5]s release, %[6]s environment.
var commentSituations = [6][8]string{
	{ // a question to the reporter
		"@%[1]s, which account does this happen with?",
		"@%[1]s, can you send a screenshot of the page when it fails?",
		"Thanks for the report, @%[1]s. Does it also happen after a reload?",
		"@%[1]s, since when do you see this? Before %[5]s or after?",
		"@%[1]s, is this every time or only now and then?",
		"Could you tell us which browser you use, @%[1]s?",
		"@%[1]s, what did you expect to see instead?",
		"@%[1]s, does it still happen today? We changed something in the meantime.",
	},
	{ // repro confirmed with environment
		"Reproduced on %[6]s. The steps in the description are enough.",
		"I can reproduce it on %[6]s, but not on a fresh account.",
		"Confirmed on %[6]s. It is the second step that fails.",
		"Reproduced with %[6]s and the staging data. Logs attached to the build.",
		"Same result on %[6]s, so it is not a browser quirk.",
		"I see it too (%[6]s). It started with %[5]s as far as I can tell.",
		"Reproduced on %[6]s after clearing the cache, so it is not stale data.",
		"Confirmed, %[6]s. @%[2]s, you know this part best, can you take a look?",
	},
	{ // review request
		"The branch for %[3]s is ready. @%[2]s, can you review it?",
		"Review please: small change, one new test. @%[2]s?",
		"Pull request is up for %[3]s. The diff is larger than I wanted because of the renamed file.",
		"@%[2]s I would like your eyes on the migration part before I merge.",
		"Ready for review. I left two questions as comments in the diff of %[3]s.",
		"Opened the review for %[3]s. Checks are green, only the Norwegian copy is open.",
		"@%[2]s could you review today? It blocks the next step.",
		"Second round of review done on my side, waiting for @%[2]s.",
	},
	{ // fixed in <release>
		"Fixed in %[5]s.",
		"This is fixed and goes out with %[5]s.",
		"Merged. It will be part of %[5]s.",
		"The fix is in %[5]s, please verify on staging, @%[1]s.",
		"Done: fixed in %[5]s, with a test for the edge case.",
		"Shipped in %[5]s. @%[1]s, tell us if you still see it.",
		"Fix merged, planned for %[5]s.",
		"Backported, so it lands in %[5]s.",
	},
	{ // reopened because
		"Reopening: it still happens on %[6]s.",
		"Reopened because the fix in %[5]s does not cover the second case.",
		"I have to reopen this. @%[1]s sent a new example that still fails.",
		"Reopened, the change was rolled back together with the release of %[5]s.",
		"Reopening because the problem is back after the last deploy of %[3]s.",
		"Not fixed for everyone: reopened. It is still there for accounts with many items (%[3]s).",
		"Reopened after the check on %[6]s showed the old behaviour.",
		"Reopening, the test passed but the real flow of %[3]s does not.",
	},
	{ // pointer to a duplicate
		"This looks like a duplicate of %[4]s. @%[2]s, do you agree?",
		"Same problem as %[4]s, I will link them.",
		"See %[4]s, it describes the same behaviour.",
		"Probably a duplicate of %[4]s. Let us continue the discussion there.",
		"I found %[4]s with the same steps. Linking it.",
		"Related to %[4]s, but not the same: this one is about the list, that one about the detail page.",
		"%[4]s was closed with the same symptoms, so check that fix first.",
		"Duplicate of %[4]s, closing this one in favour of it.",
	},
}

// situationalComment is the k-th comment of an issue: the situation, the variant and the
// closing sentence come from a hash of the issue id (no random stream, so the order of the
// main draws never changes), and k walks through all 48 situation/variant pairs before one
// repeats. A closing sentence from the old pool is added after the 48th and a counter after
// the 480th, so no two comments of one issue share a body.
func situationalComment(sl commentSlots, issue int64, k int) string {
	h := uint32(issue)*2654435761 + 0x9e3779b9
	h ^= h >> 15
	h *= 2246822519
	h ^= h >> 13
	sit := (k + int(h%6)) % 6
	variant := (k/6 + int(h/6%8)) % 8
	env := envPool[(int(h/48)+k/48)%len(envPool)]
	text := fmt.Sprintf(commentSituations[sit][variant], sl.reporter, sl.helper, sl.key, sl.dup, sl.release, env)
	if round := k / 48; round > 0 {
		text += " " + commentClosers[(int(h/7)+round)%len(commentClosers)]
		if round >= 10 {
			text += fmt.Sprintf(" (note %d)", k+1)
		}
	}
	return text
}

// sprintGoal is the written goal of a sprint: the pool has 24 sentences, so 24 consecutive
// sprints of one project never repeat one.
func sprintGoal(project string, noun string, n int) string {
	_ = project
	return fmt.Sprintf(goalsPool[n%len(goalsPool)], noun)
}
