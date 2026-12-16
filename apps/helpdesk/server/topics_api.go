package main

// Product area 4, API and webhooks.
var topicsAPI = []topicDef{
	{3, "Webhook deliveries delayed", "Webhook-leveranser forsinket", 5, "high", []string{"webhook delayed", "webhook late"}, []string{"webhook forsinket", "kommer sent"}, []int{5, 11},
		[]string{
			"Webhook events arrive minutes late ({err})", "No webhook events since the morning", "Delivery queue looks stuck for our endpoint",
			"Late webhooks break our order flow", "Webhook retries pile up ({err})", "Events from {month} still not delivered",
			"Hook for invoice.paid arrives out of order", "Endpoint receives batches instead of live events",
		},
		[]string{
			"Webhook events arrive several minutes late ({err}).",
			"Our endpoint gets no events for hours and then a burst of them.",
			"The invoice.paid events arrive after the customer already sees the payment.",
		},
		[]string{
			"Webhook-hendelser kommer flere minutter for sent ({err}).",
			"Endepunktet vårt får ingen hendelser på timer, og så en hel byge.",
		},
		[]string{"The delivery queue was drained and the delay is gone.", "A backlog on one delivery worker was cleared; events flow in real time again."},
		[]string{"Leveringskøen er tømt og forsinkelsen er borte."}, "incident"},
	{3, "Signature check fails", "Signaturkontroll feiler", 5, "high", []string{"signature", "hmac"}, []string{"signatur", "hmac"}, []int{1, 11},
		[]string{
			"Signature mismatch, error {err}", "HMAC verification fails on every event", "Webhook signature rejected by our gateway",
			"Signing secret does not match ({err})", "Signature header missing on retries", "Timestamp tolerance rejects valid hooks",
			"Verification breaks after deploying {month} release", "Which payload do we sign-check?",
		},
		[]string{
			"Our signature check fails with error {err}.",
			"Since the {month} deploy every webhook is rejected by our HMAC verification.",
			"The timestamp in the signature header looks older than five minutes on retries.",
		},
		[]string{
			"Signaturkontrollen vår feiler med feil {err}.",
			"Siden utrullingen i {month} avvises alle webhooks av HMAC-kontrollen vår.",
		},
		[]string{"The new signing key was applied to the endpoint.", "The raw request body must be hashed before parsing; with that change the check passes."},
		[]string{"Den nye signeringsnøkkelen er lagt inn på endepunktet."}, "question"},
	{3, "Rate limit reached", "Grense for kall nådd", 2, "normal", []string{"rate limit", "429"}, []string{"grense", "429"}, []int{11},
		[]string{
			"429 rate limit on the invoices endpoint", "Rate limit reached during import ({err})", "Raise the API rate limit for {month}",
			"Nightly job gets throttled", "Burst limit too low for our batch", "Retry-After header is missing",
			"Limit hit at {amt} calls per minute", "Throttled even with low traffic",
		},
		[]string{
			"We hit the rate limit ({err}) during our nightly job.",
			"The import in {month} fails with 429 after about a minute.",
			"Can the limit for our account be raised? We need more headroom for the batch.",
		},
		[]string{
			"Vi traff grensen ({err}) under nattkjøringen.",
			"Importen i {month} feiler med 429 etter omtrent ett minutt.",
		},
		[]string{"The limit was raised for the account.", "We raised the burst limit and explained how to back off on 429."},
		[]string{"Grensen er hevet for kontoen."}, "question"},
	{3, "API key rotation", "Bytte av API-nøkkel", 6, "normal", []string{"api key", "rotate key"}, []string{"api-nøkkel", "bytte nøkkel"}, []int{7, 11},
		[]string{
			"Rotate our API key ({month})", "Old API key still works", "New key rejected with {err}",
			"Key leaked in a repository, revoke now", "Restrict a key to one IP range", "Two keys at once during rotation?",
			"Key expiry date question", "Scoped key for the export tool",
		},
		[]string{
			"We need to rotate the API key for our production account.",
			"The old key still works after we created a new one. Please confirm it is revoked.",
			"The new key is rejected with {err} in our staging environment.",
		},
		[]string{
			"Vi må bytte API-nøkkel for produksjonskontoen vår.",
			"Den gamle nøkkelen virker fortsatt etter at vi lagde en ny. Kan dere bekrefte at den er trukket tilbake?",
		},
		[]string{"The key was rotated and the old one revoked.", "We revoked the leaked key and issued a scoped replacement."},
		[]string{"Nøkkelen er byttet og den gamle trukket tilbake."}, "task"},
}
