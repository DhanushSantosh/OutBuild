package identity

import (
	"errors"
	"fmt"
	"strings"
	"unicode"
)

const (
	maxOwnerID          = 64
	maxOwnerDisplayName = 64
)

// DefaultOwner is who owns new projects on this computer (RFC 0055). It is a
// name, never a key: each project still creates its own owner credentials.
type DefaultOwner struct {
	ID          string `json:"id"`
	DisplayName string `json:"display_name,omitempty"`
}

// NewDefaultOwner checks and cleans an owner before it is saved. The ID goes
// into every signed event and into credential names, so it stays plain.
func NewDefaultOwner(id, displayName string) (DefaultOwner, error) {
	id, displayName = strings.TrimSpace(id), strings.TrimSpace(displayName)
	if id == "" {
		return DefaultOwner{}, errors.New("an owner ID is required")
	}
	if len([]rune(id)) > maxOwnerID {
		return DefaultOwner{}, fmt.Errorf("an owner ID must be at most %d characters", maxOwnerID)
	}
	for i, r := range id {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || (i > 0 && strings.ContainsRune("._-", r)) {
			continue
		}
		return DefaultOwner{}, errors.New("an owner ID starts with a letter or digit and uses only letters, digits, dots, dashes and underscores")
	}
	if len([]rune(displayName)) > maxOwnerDisplayName {
		return DefaultOwner{}, fmt.Errorf("a display name must be at most %d characters", maxOwnerDisplayName)
	}
	if strings.ContainsFunc(displayName, unicode.IsControl) {
		return DefaultOwner{}, errors.New("a display name must not contain control characters")
	}
	if displayName == "" {
		displayName = id
	}
	return DefaultOwner{ID: id, DisplayName: displayName}, nil
}
