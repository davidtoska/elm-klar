package platform

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/subtle"
	"encoding/base32"
	"encoding/binary"
	"fmt"
	"net/url"
	"strings"
	"time"
)

const (
	totpPeriod = 30
	totpDigits = 6
)

var base32NoPad = base32.StdEncoding.WithPadding(base32.NoPadding)

// GenerateTOTPSecret generates a cryptographically random 160-bit (20-byte) TOTP secret
// encoded in Base32 without padding, suitable for RFC 6238 authenticator apps.
func GenerateTOTPSecret() (string, error) {
	b := make([]byte, 20)
	if _, err := rand.Read(b); err != nil {
		return "", fmt.Errorf("platform: generate totp secret: %w", err)
	}
	return base32NoPad.EncodeToString(b), nil
}

// totpStep computes the 30-second time step for a timestamp using floor division.
func totpStep(at time.Time) int64 {
	sec := at.Unix()
	if sec >= 0 {
		return sec / totpPeriod
	}
	return -(((-sec) + totpPeriod - 1) / totpPeriod)
}

func decodeTOTPSecret(secret string) ([]byte, error) {
	clean := strings.ToUpper(strings.TrimSpace(secret))
	clean = strings.NewReplacer(" ", "", "-", "", "=", "").Replace(clean)
	if clean == "" {
		return nil, fmt.Errorf("platform: empty totp secret")
	}
	key, err := base32NoPad.DecodeString(clean)
	if err != nil {
		return nil, fmt.Errorf("platform: invalid totp secret: %w", err)
	}
	if len(key) == 0 {
		return nil, fmt.Errorf("platform: empty decoded totp secret")
	}
	return key, nil
}

func totpCodeForStep(key []byte, step int64) string {
	var buf [8]byte
	binary.BigEndian.PutUint64(buf[:], uint64(step))
	mac := hmac.New(sha1.New, key)
	_, _ = mac.Write(buf[:])
	sum := mac.Sum(nil)
	offset := sum[len(sum)-1] & 0x0f
	binCode := (uint32(sum[offset]&0x7f) << 24) |
		(uint32(sum[offset+1]) << 16) |
		(uint32(sum[offset+2]) << 8) |
		uint32(sum[offset+3])
	otp := binCode % 1_000_000
	return fmt.Sprintf("%06d", otp)
}

// TOTPCode returns the 6-digit RFC 6238 SHA-1 TOTP code (30-second period) for secret at time at.
func TOTPCode(secret string, at time.Time) (string, error) {
	key, err := decodeTOTPSecret(secret)
	if err != nil {
		return "", err
	}
	return totpCodeForStep(key, totpStep(at)), nil
}

// VerifyTOTP checks code against secret at time at across the [-1, 0, +1] 30-second step window
// using constant-time comparison. Any matching step <= lastUsedStep is rejected to prevent replay
// attacks. Callers should store the returned step as the new lastUsedStep when ok is true.
// Pass -1 as lastUsedStep when no code has ever been verified for the secret.
func VerifyTOTP(secret, code string, at time.Time, lastUsedStep int64) (int64, bool) {
	code = strings.TrimSpace(code)
	if len(code) != totpDigits {
		return 0, false
	}
	for i := 0; i < len(code); i++ {
		if code[i] < '0' || code[i] > '9' {
			return 0, false
		}
	}
	key, err := decodeTOTPSecret(secret)
	if err != nil {
		return 0, false
	}
	cur := totpStep(at)
	codeBytes := []byte(code)
	var matchedStep int64
	matched := false
	for delta := int64(-1); delta <= 1; delta++ {
		s := cur + delta
		expected := totpCodeForStep(key, s)
		if subtle.ConstantTimeCompare([]byte(expected), codeBytes) == 1 {
			if s > lastUsedStep {
				matchedStep = s
				matched = true
			}
		}
	}
	if !matched {
		return 0, false
	}
	return matchedStep, true
}

// TOTPProvisioningURI formats an otpauth://totp/... URI for QR-code provisioning in authenticator apps.
func TOTPProvisioningURI(issuer, account, secret string) string {
	cleanSecret := strings.ToUpper(strings.NewReplacer(" ", "", "-", "", "=", "").Replace(strings.TrimSpace(secret)))
	label := url.PathEscape(issuer) + ":" + url.PathEscape(account)
	q := url.Values{}
	q.Set("secret", cleanSecret)
	q.Set("issuer", issuer)
	q.Set("algorithm", "SHA1")
	q.Set("digits", "6")
	q.Set("period", "30")
	return "otpauth://totp/" + label + "?" + q.Encode()
}
