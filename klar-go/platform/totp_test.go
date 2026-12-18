package platform

import (
	"encoding/base32"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestGenerateTOTPSecret(t *testing.T) {
	s1, err := GenerateTOTPSecret()
	if err != nil {
		t.Fatalf("GenerateTOTPSecret: %v", err)
	}
	s2, err := GenerateTOTPSecret()
	if err != nil {
		t.Fatalf("GenerateTOTPSecret: %v", err)
	}
	if s1 == s2 {
		t.Fatal("expected distinct random secrets")
	}
	if strings.Contains(s1, "=") {
		t.Fatalf("expected unpadded base32, got %q", s1)
	}
	raw, err := base32.StdEncoding.WithPadding(base32.NoPadding).DecodeString(s1)
	if err != nil {
		t.Fatalf("decode secret: %v", err)
	}
	if len(raw) != 20 {
		t.Fatalf("expected 20 bytes, got %d", len(raw))
	}
}

func TestTOTPCodeRFC6238TestVectors(t *testing.T) {
	// RFC 6238 Appendix B SHA-1 seed: ASCII "12345678901234567890"
	secret := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString([]byte("12345678901234567890"))
	// Last 6 digits of RFC 6238 8-digit SHA-1 test vectors.
	cases := []struct {
		unix int64
		want string
	}{
		{59, "287082"},
		{1111111109, "081804"},
		{1111111111, "050471"},
		{1234567890, "005924"},
		{2000000000, "279037"},
	}
	for _, tc := range cases {
		got, err := TOTPCode(secret, time.Unix(tc.unix, 0).UTC())
		if err != nil {
			t.Fatalf("unix %d: %v", tc.unix, err)
		}
		if got != tc.want {
			t.Errorf("unix %d: got %s, want %s", tc.unix, got, tc.want)
		}
	}
}

func TestVerifyTOTPWindowAndReplayProtection(t *testing.T) {
	secret, err := GenerateTOTPSecret()
	if err != nil {
		t.Fatal(err)
	}
	base := time.Date(2026, 12, 18, 12, 0, 10, 0, time.UTC)

	codePrev, _ := TOTPCode(secret, base.Add(-30*time.Second))
	codeNow, _ := TOTPCode(secret, base)
	codeNext, _ := TOTPCode(secret, base.Add(30*time.Second))
	codeTooOld, _ := TOTPCode(secret, base.Add(-60*time.Second))
	codeTooNew, _ := TOTPCode(secret, base.Add(60*time.Second))

	// Previous step accepted when lastUsedStep = -1
	stepPrev, ok := VerifyTOTP(secret, codePrev, base, -1)
	if !ok {
		t.Fatal("expected previous step code within [-1,0,+1] window to verify")
	}

	// Replaying same step must be rejected
	if _, ok := VerifyTOTP(secret, codePrev, base, stepPrev); ok {
		t.Fatal("expected replay of previous step to be rejected")
	}

	// Current step (> stepPrev) accepted
	stepNow, ok := VerifyTOTP(secret, codeNow, base, stepPrev)
	if !ok || stepNow != stepPrev+1 {
		t.Fatalf("expected current step to verify, got step=%d ok=%v", stepNow, ok)
	}

	// Replaying current step or older step must be rejected
	if _, ok := VerifyTOTP(secret, codeNow, base, stepNow); ok {
		t.Fatal("expected replay of current step to be rejected")
	}
	if _, ok := VerifyTOTP(secret, codePrev, base, stepNow); ok {
		t.Fatal("expected older step than lastUsedStep to be rejected")
	}

	// Next step (+1) accepted
	stepNext, ok := VerifyTOTP(secret, codeNext, base, stepNow)
	if !ok || stepNext != stepNow+1 {
		t.Fatalf("expected next step to verify, got step=%d ok=%v", stepNext, ok)
	}

	// Steps outside [-1, +1] must be rejected even with lastUsedStep = -1
	if _, ok := VerifyTOTP(secret, codeTooOld, base, -1); ok {
		t.Fatal("expected step -2 to be rejected")
	}
	if _, ok := VerifyTOTP(secret, codeTooNew, base, -1); ok {
		t.Fatal("expected step +2 to be rejected")
	}

	// Invalid formats rejected
	for _, bad := range []string{"", "12345", "1234567", "abcdef", "12345a"} {
		if _, ok := VerifyTOTP(secret, bad, base, -1); ok {
			t.Errorf("expected invalid code %q to be rejected", bad)
		}
	}
}

func TestTOTPProvisioningURI(t *testing.T) {
	uri := TOTPProvisioningURI("Klar Platform", "ada@example.com", "JBSWY3DPEHPK3PXP")
	u, err := url.Parse(uri)
	if err != nil {
		t.Fatalf("parse uri: %v", err)
	}
	if u.Scheme != "otpauth" || u.Host != "totp" {
		t.Fatalf("unexpected scheme/host: %s", uri)
	}
	if u.Query().Get("secret") != "JBSWY3DPEHPK3PXP" {
		t.Fatalf("unexpected secret: %s", u.Query().Get("secret"))
	}
	if u.Query().Get("issuer") != "Klar Platform" {
		t.Fatalf("unexpected issuer: %s", u.Query().Get("issuer"))
	}
	if u.Query().Get("digits") != "6" || u.Query().Get("period") != "30" {
		t.Fatalf("unexpected params: %s", uri)
	}
}
