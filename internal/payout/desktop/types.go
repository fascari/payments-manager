package desktop

import (
	"time"

	"github.com/fascari/payments-manager/internal/payout"
)

const (
	Read          Action = "read"
	Refresh       Action = "refresh"
	Add           Action = "add"
	Edit          Action = "edit"
	Remove        Action = "remove"
	SaveMonth     Action = "save-month"
	ResetMonth    Action = "reset-month"
	CreateEntry   Action = "create-entry"
	EditEntry     Action = "edit-entry"
	RemoveEntry   Action = "remove-entry"
	SettleMonth   Action = "settle-month"
	SetReceipt    Action = "set-receipt"
	SplitPrior    Action = "split-prior"
	Migrate       Action = "migrate"
	CommitInstall Action = "commit-install"

	Invalid             Code = "invalid"
	VersionMismatch     Code = "version"
	UnknownProvider     Code = "provider"
	RateUnavailable     Code = "rate"
	Conflict            Code = "conflict"
	StateUnavailable    Code = "state"
	InvalidWithdrawal   Code = "invalid-withdrawal"
	MonthConflict       Code = "month-conflict"
	MonthOutcomeUnknown Code = "month-unknown"
	WithdrawalLimit     Code = "withdrawal-limit"
	WithdrawalSettled   Code = "withdrawal-settled"
	ReceiptRequired     Code = "receipt-required"
	ReceiptDate         Code = "receipt-date"
	EntryConflict       Code = "entry-conflict"
	EntryNotFound       Code = "entry-not-found"
	InstallInProgress   Code = "install-in-progress"
	paymentTracked      Code = "tracked"
)

type (
	Action string
	Code   string

	Handler struct {
		Language string
		Market   string
		Now      func() time.Time
		Resolve  func(id string) (Provider, bool)
	}
	Provider struct {
		Name     string
		Currency string
		Service  payout.Service
	}
	request struct {
		Version    int                `json:"version"`
		Provider   string             `json:"provider"`
		Action     Action             `json:"action"`
		Payment    payout.Payment     `json:"payment"`
		Name       string             `json:"name"`
		Amount     string             `json:"amount"`
		RequestID  string             `json:"request_id"`
		MonthToken string             `json:"month_token"`
		Withdrawal *payout.Withdrawal `json:"withdrawal"`
		Entry      *payout.Entry      `json:"entry,omitempty"`
		PriorID    string             `json:"prior_id,omitempty"`
		Settled    *bool              `json:"settled,omitempty"`
		Date       string             `json:"date,omitempty"`
	}
	response struct {
		Version            int              `json:"version"`
		Error              Code             `json:"error,omitempty"`
		Name               string           `json:"name"`
		Currency           string           `json:"currency"`
		Language           string           `json:"language"`
		Rate               string           `json:"rate"`
		Market             string           `json:"market"`
		Checked            time.Time        `json:"checked"`
		Stale              bool             `json:"stale"`
		Payments           []payout.Payment `json:"payments"`
		PaymentID          uint64           `json:"payment_id,omitempty"`
		Monthly            *monthlySummary  `json:"monthly,omitempty"`
		History            []payout.Month   `json:"history,omitempty"`
		MonthlyUnavailable bool             `json:"monthly_unavailable,omitempty"`
		PaymentTracked     bool             `json:"payment_tracked,omitempty"`
	}
	monthlySummary struct {
		payout.Month
		Estimate *int64 `json:"estimate,omitempty"`
	}
)
