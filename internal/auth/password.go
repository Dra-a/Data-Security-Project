package auth

// TASK A2 — password hashing.
//
// HashPassword turns a plaintext password into a string you can store in
// users.password_hash. CheckPassword verifies a login attempt against it.
//
// Use bcrypt (golang.org/x/crypto/bcrypt) or Argon2id. Never store a password in
// plaintext and never use a plain fast hash (MD5, SHA-256).
// CheckPassword returns false (not a panic) for a wrong password or a malformed hash.
// Test it with: go test ./internal/auth -run Password -v

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"strings"

	"golang.org/x/crypto/argon2"
)

var params = struct {
	memory, iterations    uint32
	parallelism           uint8
	saltLength, keyLength uint32
}{
	memory:      64 * 1024,
	iterations:  1,
	parallelism: 4,
	saltLength:  16,
	keyLength:   32,
}

func HashPassword(password string) (string, error) {
	var salt []byte = make([]byte, params.saltLength)
	_, err := rand.Read(salt)
	if err != nil {
		return "", err
	}

	var hash []byte = argon2.IDKey(
		[]byte(password), salt,
		params.iterations, params.memory,
		params.parallelism, params.keyLength)

	return hex.EncodeToString(salt) + "$" + hex.EncodeToString(hash), nil
}

func CheckPassword(password, hash string) bool {
	parts := strings.Split(hash, "$")
	if len(parts) != 2 {
		return false
	}

	salt, err := hex.DecodeString(parts[0])
	if err != nil {
		return false
	}

	expectedHash, err := hex.DecodeString(parts[1])
	if err != nil {
		return false
	}

	var actualHash []byte = argon2.IDKey([]byte(password), salt, params.iterations, params.memory, params.parallelism, params.keyLength)
	if subtle.ConstantTimeCompare(actualHash, expectedHash) == 1 {
		return true
	}
	return false
}
