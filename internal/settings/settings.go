package settings

import (
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/fascari/payments-manager/internal/locale"
	"github.com/fascari/payments-manager/pkg/atomicfile"
)

const (
	DefaultInterval = "1m"

	TotalShown  TotalVisibility = "show"
	TotalHidden TotalVisibility = "hide"

	languageFile = "lang"
	intervalFile = "interval"
	displayFile  = "display"
	totalFile    = "total-visibility"
)

var (
	ErrInvalid = errors.New("invalid setting")

	intervals = [...]string{"30s", "1m", "5m", "15m", "30m"}
)

type (
	TotalVisibility string

	// Store keeps file contents the same as earlier versions, so downgrades share them.
	Store struct {
		Dir string
	}
)

func Intervals() []string {
	return slices.Clone(intervals[:])
}

func ValidInterval(value string) bool {
	return slices.Contains(intervals[:], value)
}

func (s Store) Language() locale.Code {
	return locale.Code(s.read(languageFile))
}

func (s Store) SetLanguage(code string) error {
	if !locale.Supported(code) {
		return ErrInvalid
	}
	return s.write(languageFile, code+"\n")
}

func (s Store) Interval() string {
	value := s.read(intervalFile)
	if !ValidInterval(value) {
		return DefaultInterval
	}
	return value
}

func (s Store) SetInterval(value string) error {
	if !ValidInterval(value) {
		return ErrInvalid
	}
	return s.write(intervalFile, value+"\n")
}

// Display returns an empty id for the USD/BRL rate.
func (s Store) Display() string {
	return s.read(displayFile)
}

func (s Store) SetDisplay(id string) error {
	if id == "" {
		return ErrInvalid
	}
	return s.write(displayFile, id)
}

func (s Store) TotalVisibility() TotalVisibility {
	return TotalVisibility(s.read(totalFile))
}

func (s Store) SetTotalVisibility(value TotalVisibility) error {
	if value != TotalShown && value != TotalHidden {
		return ErrInvalid
	}
	return s.write(totalFile, string(value))
}

func (s Store) read(name string) string {
	raw, err := os.ReadFile(filepath.Join(s.Dir, name))
	if err != nil {
		return ""
	}
	return strings.TrimRight(string(raw), "\n")
}

func (s Store) write(name, content string) error {
	return atomicfile.Write(filepath.Join(s.Dir, name), content)
}
