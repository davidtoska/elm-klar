package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"strconv"
	"strings"
)

// ---- passwords: PBKDF2-HMAC-SHA256 from the standard library ----

// pbkdf2Rounds is the cost; test files set it to 1000.
var pbkdf2Rounds = 100_000

func hashPassword(password string) string {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		panic(err)
	}
	return hashWithSalt(password, salt, pbkdf2Rounds)
}

func hashWithSalt(password string, salt []byte, iterations int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, iterations, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", iterations, hex.EncodeToString(salt), hex.EncodeToString(key))
}

func verifyPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	iterations, err := strconv.Atoi(parts[1])
	if err != nil {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashWithSalt(password, salt, iterations)), []byte(stored)) == 1
}

// dummyHash is verified for unknown users so the response time does not tell
// whether an account exists.
func dummyHash() string {
	return hashWithSalt("not-a-password", []byte("0123456789abcdef"), pbkdf2Rounds)
}
