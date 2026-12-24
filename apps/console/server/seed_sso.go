package main

import (
	"crypto/ed25519"
	"crypto/x509"
	"crypto/x509/pkix"
	"database/sql"
	"encoding/pem"
	"errors"
	"math/big"
	"time"
)

// seedCertificate makes a self-signed certificate that is byte-identical between runs: the key
// comes from the area's stream, the dates and the serial from today, and an Ed25519 signature
// uses no randomness.
func seedCertificate(key ed25519.PrivateKey, name string, from, to time.Time) (string, error) {
	template := &x509.Certificate{
		SerialNumber: big.NewInt(from.Unix()), Subject: pkix.Name{CommonName: name, Organization: []string{"Simulated identity provider"}},
		NotBefore: from, NotAfter: to, KeyUsage: x509.KeyUsageDigitalSignature,
	}
	der, err := x509.CreateCertificate(nil, template, template, key.Public(), key)
	if err != nil {
		return "", err
	}
	return string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})), nil
}

// seedSso (E7) gives three organisations a connection: Nordlys an active one that is not
// required yet, Vestkyst one whose certificate has 20 days left, Hafslund a draft whose
// certificate has expired.
func seedSso(store *Store, today time.Time) error {
	empty, err := isEmpty(store.db, "sso_connections")
	if err != nil || !empty {
		return err
	}
	rng := areaRand(20)
	return inTx(store, func(tx *sql.Tx) error {
		for _, x := range []struct {
			slug, status, result string
			from, to             int
		}{
			{"nordlys", "active", "passed", -200, 530},
			{"vestkyst", "active", "expiring", -345, 20},
			{"big-org", "draft", "expired", -400, -35},
		} {
			seed := make([]byte, ed25519.SeedSize)
			for i := range seed {
				seed[i] = byte(rng.UintN(256))
			}
			var tenant int64
			err := tx.QueryRow(`SELECT id FROM tenants WHERE slug=?`, x.slug).Scan(&tenant)
			if errors.Is(err, sql.ErrNoRows) {
				continue
			}
			if err != nil {
				return err
			}
			host := "idp." + x.slug + ".example"
			text, err := seedCertificate(ed25519.NewKeyFromSeed(seed), host, today.AddDate(0, 0, x.from), today.AddDate(0, 0, x.to))
			if err != nil {
				return err
			}
			cert, err := parseCertificate(text)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(`INSERT INTO sso_connections(tenant_id,protocol,entity_id,sso_url,certificate_pem,cert_fingerprint,cert_not_after,status,enforced,last_test_at,last_test_result,version)
VALUES(?,'saml',?,?,?,?,?,?,0,?,?,1)`, tenant, "https://"+host+"/metadata", "https://"+host+"/sso", text, certFingerprint(cert), stamp(cert.NotAfter), x.status,
				stamp(today.Add(-48*time.Hour)), x.result); err != nil {
				return err
			}
		}
		return nil
	})
}
