package main

// Product area 3, Accounts and access.
var topicsAccess = []topicDef{
	{2, "SSO login loop", "Innloggingssløyfe i SSO", 4, "high", []string{"sso", "login loop"}, []string{"sso", "innloggingssløyfe"}, []int{1, 11},
		[]string{
			"Single sign-on loops back ({err})", "Cannot sign in through SSO, error {err}", "Identity provider redirect fails",
			"SSO sends users back to the login page", "Sign-in loop after changing the SAML certificate", "Okta login ends on a blank page ({err})",
			"New SSO domain not recognised", "Users bounce between our IdP and Tindra",
		},
		[]string{
			"After the identity provider step we land on the login page again ({err}).",
			"Since we changed the SAML certificate nobody gets past sign-in. Error {err}.",
			"SSO works for old users but not for people added in {month}.",
		},
		[]string{
			"Etter steget hos identitetsleverandøren havner vi på innloggingssiden igjen ({err}).",
			"Siden vi byttet SAML-sertifikat kommer ingen forbi innloggingen. Feil {err}.",
		},
		[]string{"The identity provider mapping was fixed.", "The attribute mapping for the email claim was corrected and sign-in works."},
		[]string{"Koblingen mot identitetsleverandøren er rettet."}, "incident"},
	{2, "Password reset not arriving", "Tilbakestillingsmail kommer ikke", 4, "normal", []string{"password reset", "reset mail"}, []string{"glemt passord", "tilbakestille passord"}, []int{6},
		[]string{
			"Password reset mail never arrives ({err})", "Cannot reset the password for our admin", "No reset email after three tries",
			"Reset link expired immediately", "Forgot password sends nothing to our domain", "Reset mail lands in quarantine",
			"Account locked and no way to reset ({month})", "Reset email delayed by an hour",
		},
		[]string{
			"The password reset mail never arrives, we tried three times today.",
			"Our mail gateway may block the reset message. The error we see on our side is {err}.",
			"The link in the reset mail says it has expired as soon as I click it.",
		},
		[]string{
			"Mailen for nytt passord kommer aldri fram, vi har prøvd tre ganger i dag.",
			"Lenken i mailen sier at den er utløpt med en gang jeg klikker.",
		},
		[]string{"The mail was blocked by a filter and has been released.", "We resent the reset mail from a different sender and it arrived."},
		[]string{"Mailen satt i et filter og er sluppet gjennom."}, "question"},
	{2, "User seats", "Brukerlisenser", 4, "low", []string{"seats", "add user"}, []string{"lisenser", "legge til bruker"}, []int{6},
		[]string{
			"Add 5 seats before {month}", "Remove a former employee ({err})", "Seat count is wrong on {inv}",
			"We are billed for more users than we have", "Transfer a seat to a new colleague", "Reduce seats for the next period",
			"Seat limit reached, cannot invite", "Pending invitations count as seats?",
		},
		[]string{
			"We need to change the number of seats from the {plan} plan.",
			"{inv} bills us for more users than we have. Please check the seat count.",
			"A colleague left in {month}. How do we free up the seat?",
		},
		[]string{
			"Vi må endre antall lisenser på {plan}-planen.",
			"{inv} fakturerer flere brukere enn vi har. Kan dere sjekke antallet?",
		},
		[]string{"The seats were updated.", "We removed the inactive users and corrected the seat count from the next invoice."},
		[]string{"Lisensene er oppdatert."}, "task"},
	{2, "Two-factor lockout", "Utestengt av tofaktor", 6, "urgent", []string{"2fa", "two-factor", "locked out"}, []string{"tofaktor", "låst ute"}, []int{7},
		[]string{
			"Locked out by two-factor ({err})", "Lost our authenticator, account locked", "2FA code rejected every time",
			"New phone, cannot pass two-factor", "Recovery codes do not work", "Administrator locked out before month end",
			"Two-factor prompt never appears", "Backup code already used?",
		},
		[]string{
			"I lost my phone and cannot pass the two-factor step ({err}).",
			"The recovery codes we stored are rejected. Our finance admin is locked out.",
			"After changing phones the six-digit code is always wrong.",
		},
		[]string{
			"Jeg mistet telefonen og kommer ikke forbi tofaktor ({err}).",
			"Gjenopprettingskodene vi lagret blir avvist. Økonomisjefen er låst ute.",
		},
		[]string{"Access was restored after identity verification.", "We verified the account owner by phone and reset the second factor."},
		[]string{"Tilgangen er gjenopprettet etter identitetskontroll."}, "incident"},
}
