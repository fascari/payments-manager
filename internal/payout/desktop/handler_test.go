package desktop

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"github.com/fascari/payments-manager/internal/payout"
)

const (
	protocolProvider = "higlobe"
	protocolDate     = "2026-12-02"
	datedProtocolID  = "00000000-0000-0000-0000-000000000002"
)

func TestHandler_ShouldAddEditAndKeepPaymentOnConflict(t *testing.T) {
	const providerID = "sample"
	dir := t.TempDir()
	h := Handler{
		Now: func() time.Time { return time.Unix(100, 0) },
		Resolve: func(id string) (Provider, bool) {
			return Provider{
				Currency: "USD",
				Service: payout.Service{
					Store: payout.Store{ConfigDir: dir, CacheDir: dir},
				},
			}, id == providerID
		},
	}
	call := func(input request) response {
		data, err := json.Marshal(input)
		require.NoError(t, err)
		return h.handle(t.Context(), strings.NewReader(string(data)))
	}
	input := request{
		Version: Version, Provider: providerID,
		Action: Add, Name: "Example", Amount: "1000,50",
		RequestID: "retry-key",
	}
	created := call(input)
	require.Empty(t, created.Error)
	require.Len(t, created.Payments, 1)
	require.Equal(t, created.PaymentID, created.Payments[0].ID)
	require.Equal(t, created, call(input))
	input.Action = Edit
	input.Payment = created.Payments[0]
	input.Amount = "700"
	edited := call(input)
	require.Empty(t, edited.Error)
	require.EqualValues(t, 70000, edited.Payments[0].Cents)
	input.Action = Remove
	rejected := call(input)
	require.Equal(t, Conflict, rejected.Error)
	require.Equal(t, edited.Payments, rejected.Payments)
}

func TestHandler_ShouldRejectVersionOneWithoutWriting(t *testing.T) {
	h, _, call := handlerFixture(t)
	h.Language = "pt"
	added := call(request{Action: Add, Name: "SM", Amount: "10"})
	require.Empty(t, added.Error)
	entry := payout.Entry{
		ID: datedProtocolID, PaymentID: added.Payments[0].ID, USD: 100, MissingBRL: true,
	}
	rejected := call(request{
		Version: 1, Action: CreateEntry, MonthToken: added.Monthly.Token, Entry: new(entry),
	})
	require.Equal(t, response{Version: Version, Error: VersionMismatch}, rejected)
	current := call(request{Action: Read})
	require.Empty(t, current.Monthly.Entries)
	require.Equal(t, "pt", current.Language)
}

func TestHandler_ShouldRecordAndEditEntry(t *testing.T) {
	_, _, call := handlerFixture(t)
	added := call(request{Action: Add, Name: "SM", Amount: "10"})
	require.Empty(t, added.Error)
	payment := added.Payments[0]
	entry := payout.Entry{ID: datedProtocolID, PaymentID: payment.ID, USD: 400, MissingBRL: true}
	require.Equal(t, ReceiptRequired, call(request{
		Action: CreateEntry, MonthToken: added.Monthly.Token, Entry: new(entry),
	}).Error)
	receipt := call(request{
		Action: SetReceipt, MonthToken: added.Monthly.Token, Payment: payment, Date: protocolDate,
	})
	require.Empty(t, receipt.Error)
	require.Equal(t, protocolDate, receipt.Monthly.Received[payment.ID])
	create := request{Action: CreateEntry, MonthToken: receipt.Monthly.Token, Entry: new(entry)}
	created := call(create)
	require.Empty(t, created.Error)
	require.Equal(t, created, call(create))
	require.Equal(t, []payout.Entry{{
		ID: datedProtocolID, PaymentID: payment.ID, Date: protocolDate, USD: 400, MissingBRL: true,
	}}, created.Monthly.Entries)
	require.NotNil(t, created.Monthly.Estimate)

	entry.Date = protocolDate
	entry.USD = 250
	edited := call(request{Action: EditEntry, MonthToken: created.Monthly.Token, Entry: new(entry)})
	require.Empty(t, edited.Error)
	require.Equal(t, int64(250), edited.Monthly.Entries[0].USD)
}

func TestHandler_ShouldReportUnknownOutcomeAfterCreate(t *testing.T) {
	h, dir, call := handlerFixture(t)
	added := call(request{Action: Add, Name: "SM", Amount: "10"})
	require.Empty(t, added.Error)
	receipt := call(request{
		Action: SetReceipt, MonthToken: added.Monthly.Token, Payment: added.Payments[0], Date: protocolDate,
	})
	require.Empty(t, receipt.Error)
	path := filepath.Join(dir, "payments.json")
	backup := path + ".original"
	h.Now = func() time.Time {
		require.NoError(t, os.Rename(path, backup))
		return time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local)
	}
	entry := payout.Entry{
		ID: datedProtocolID, PaymentID: added.Payments[0].ID, USD: 100, MissingBRL: true,
	}
	create := request{Action: CreateEntry, MonthToken: receipt.Monthly.Token, Entry: new(entry)}
	require.Equal(t, MonthOutcomeUnknown, call(create).Error)
	require.NoError(t, os.Rename(backup, path))
	h.Now = func() time.Time { return time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local) }
	current := call(request{Action: Read})
	require.Equal(t, []payout.Entry{{
		ID: datedProtocolID, PaymentID: entry.PaymentID, Date: protocolDate, USD: 100, MissingBRL: true,
	}}, current.Monthly.Entries)
	require.Empty(t, call(create).Error)
	require.Len(t, call(request{Action: Read}).Monthly.Entries, 1)
}

func handlerFixture(t *testing.T) (*Handler, string, func(request) response) {
	t.Helper()
	dir := t.TempDir()
	now := func() time.Time { return time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local) }
	rate, err := json.Marshal(payout.CachedRate{Rate: "5.5", Checked: now()})
	require.NoError(t, err)
	require.NoError(t, os.WriteFile(filepath.Join(dir, "rate.json"), rate, 0o600))
	h := new(Handler{
		Now: now,
		Resolve: func(id string) (Provider, bool) {
			return Provider{
				Name: "Higlobe", Currency: "USDC",
				Service: payout.Service{
					Store:        payout.Store{ConfigDir: dir, CacheDir: dir},
					Now:          now,
					TrackMonthly: true,
				},
			}, id == protocolProvider
		},
	})
	call := func(input request) response {
		if input.Version == 0 {
			input.Version = Version
		}
		input.Provider = protocolProvider
		data, err := json.Marshal(input)
		require.NoError(t, err)
		return h.handle(t.Context(), strings.NewReader(string(data)))
	}
	return h, dir, call
}
