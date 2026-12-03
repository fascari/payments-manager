package payout

import (
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
)

const (
	savedDecemberUSD    = 1_000_000
	savedDecemberBRL    = 5_573_121
	savedPriorUSD       = 310_833
	savedPriorBRL       = 1_729_213
	savedTotalUSD       = savedDecemberUSD + savedPriorUSD
	savedTotalBRL       = savedDecemberBRL + savedPriorBRL
	datedEntryID        = "00000000-0000-0000-0000-000000000002"
	otherEntryID        = "00000000-0000-0000-0000-000000000003"
	extraEntryID        = "00000000-0000-0000-0000-000000000004"
	savedWithdrawalDate = "2026-12-02"
	openMonth           = "2026-12"
	openMonthDate       = "2026-12-15"
)

func TestMonthly_ShouldEstimateOnlyRemainingAndRejectStaleReset(t *testing.T) {
	now := time.Date(2026, time.January, 31, 23, 0, 0, 0, time.Local)
	service := Service{Store: Store{ConfigDir: t.TempDir()}, Now: func() time.Time { return now }, TrackMonthly: true}
	_, err := service.EditPayment(PaymentEdit{Amount: "1000"})
	require.NoError(t, err)
	_, err = service.EditPayment(PaymentEdit{Amount: "500"})
	require.NoError(t, err)
	initial, err := service.MonthlySnapshot()
	require.NoError(t, err)
	first, second := initial.Payments[0], initial.Payments[1]
	change := MonthlyChange{
		Token: initial.Month.Token, Payment: first,
		Withdrawal: Withdrawal{USD: 25000, MissingBRL: true},
	}
	require.NoError(t, service.ChangeMonth(change))
	require.ErrorIs(t, service.ChangeMonth(change), ErrMonthChanged)
	partial, err := service.MonthlySnapshot()
	require.NoError(t, err)
	change = MonthlyChange{
		Token: partial.Month.Token, Payment: second,
		Withdrawal: Withdrawal{USD: 49000, BRL: new(int64(239000)), Settled: true},
	}
	require.NoError(t, service.ChangeMonth(change))
	tracked, err := service.MonthlySnapshot()
	require.NoError(t, err)
	estimate, err := tracked.Estimate("5")
	require.NoError(t, err)
	require.EqualValues(t, 375000, estimate)
	_, err = service.EditPayment(PaymentEdit{Before: first, Remove: true})
	require.ErrorIs(t, err, ErrPaymentTracked)
	reset := MonthlyChange{Token: tracked.Month.Token, Reset: true}
	require.NoError(t, service.ChangeMonth(reset))
	require.ErrorIs(t, service.ChangeMonth(reset), ErrMonthChanged)
	cleared, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Empty(t, cleared.Month.Withdrawals)
	require.Equal(t, initial.Payments, cleared.Payments)
	now = now.Add(2 * time.Hour)
	next, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NotEqual(t, cleared.Month.Token, next.Month.Token)
	now = now.Add(-2 * time.Hour)
	_, err = service.MonthlySnapshot()
	require.Error(t, err)
}

func TestMonthly_ShouldPreserveInvalidState(t *testing.T) {
	dir := t.TempDir()
	service := Service{
		Store: Store{ConfigDir: dir},
		Now:   func() time.Time { return time.Date(2026, 1, 1, 12, 0, 0, 0, time.Local) },
	}
	path := filepath.Join(dir, monthlyFile)
	const invalid = `{"schema":99}`
	require.NoError(t, os.WriteFile(path, []byte(invalid), 0o600))
	_, err := service.MonthlySnapshot()
	require.ErrorIs(t, err, ErrMonthlyUnavailable)
	require.ErrorIs(t, service.ChangeMonth(MonthlyChange{Reset: true}), ErrMonthlyUnavailable)
	raw, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, invalid, string(raw))
}

func TestMonthly_ShouldRejectOrphanedWithdrawals(t *testing.T) {
	dir := t.TempDir()
	service := Service{
		Store: Store{ConfigDir: dir},
		Now:   func() time.Time { return time.Date(2026, 1, 1, 12, 0, 0, 0, time.Local) },
	}
	_, err := service.EditPayment(PaymentEdit{Amount: "50"})
	require.NoError(t, err)
	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.ChangeMonth(MonthlyChange{
		Token: snapshot.Month.Token, Payment: snapshot.Payments[0],
		Withdrawal: Withdrawal{USD: 1000, MissingBRL: true},
	}))
	require.NoError(t, os.Remove(filepath.Join(dir, paymentsFile)))
	_, err = service.MonthlySnapshot()
	require.ErrorIs(t, err, ErrMonthlyUnavailable)
}

func TestMonthly_ShouldMigrateAggregateToPriorBalance(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "10000")
	require.NoError(t, service.MigrateMonth())
	raw := legacyMonth(t, id, Withdrawal{
		USD: savedTotalUSD, BRL: new(int64(savedTotalBRL)), MissingBRL: true, Settled: true,
	})
	path := filepath.Join(service.Store.ConfigDir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))

	_, err := service.MonthlySnapshot()
	require.ErrorIs(t, err, ErrMonthlyUnavailable)
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, raw, kept)
	_, err = os.Stat(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.ErrorIs(t, err, os.ErrNotExist)

	require.NoError(t, service.MigrateMonth())
	backup, err := os.ReadFile(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.NoError(t, err)
	require.Equal(t, raw, backup)
	info, err := os.Stat(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0o600), info.Mode().Perm())

	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, monthlySchema, snapshot.Month.Schema)
	require.Equal(t, []Entry{{
		ID: snapshot.Month.Entries[0].ID, PaymentID: id, USD: savedTotalUSD,
		BRL: new(int64(savedTotalBRL)), MissingBRL: true, Prior: true,
	}}, snapshot.Month.Entries)
	require.Equal(t, map[uint64]bool{id: true}, snapshot.Month.Settled)
	require.Equal(t, Withdrawal{
		USD: savedTotalUSD, BRL: new(int64(savedTotalBRL)), MissingBRL: true, Settled: true,
	}, snapshot.Month.Withdrawals[id])

	require.NoError(t, service.MigrateMonth())
	again, err := os.ReadFile(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.NoError(t, err)
	require.Equal(t, raw, again)
	current, err := os.ReadFile(path)
	require.NoError(t, err)
	require.NotEqual(t, raw, current)
}

func TestMonthly_ShouldPreserveUnreadableLegacyFile(t *testing.T) {
	service := Service{
		Store: Store{ConfigDir: t.TempDir()},
		Now:   func() time.Time { return time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local) },
	}
	raw := []byte(`{"schema":1,"month":"2026-12","token":"legacy","withdrawals":{"99":{"usd":100,"missing_brl":true}}}`)
	path := filepath.Join(service.Store.ConfigDir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))
	require.Error(t, service.MigrateMonth())
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, raw, kept)
	_, err = os.Stat(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.ErrorIs(t, err, os.ErrNotExist)
}

func TestMonthly_ShouldSplitSavedDecemberWithdrawal(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "10000")
	require.NoError(t, os.WriteFile(
		filepath.Join(service.Store.ConfigDir, monthlyFile),
		legacyMonth(t, id, Withdrawal{USD: savedTotalUSD, BRL: new(int64(savedTotalBRL))}),
		0o600,
	))
	require.NoError(t, service.MigrateMonth())
	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	split := SplitRequest{
		Token: snapshot.Month.Token, PriorID: snapshot.Month.Entries[0].ID, EntryID: datedEntryID,
		Date: savedWithdrawalDate, USD: savedDecemberUSD, BRL: new(int64(savedDecemberBRL)),
	}
	require.NoError(t, service.SplitPrior(split))
	require.NoError(t, service.SplitPrior(split))
	tracked, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, []Entry{
		{
			ID: split.PriorID, PaymentID: id, USD: savedPriorUSD,
			BRL: new(int64(savedPriorBRL)), Prior: true,
		},
		{
			ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: savedDecemberUSD,
			BRL: new(int64(savedDecemberBRL)),
		},
	}, tracked.Month.Entries)
	usd, brl := entryTotals(tracked.Month.Entries)
	require.Equal(t, int64(savedTotalUSD), usd)
	require.Equal(t, int64(savedTotalBRL), brl)
	estimate, err := tracked.Estimate("5")
	require.NoError(t, err)
	require.Zero(t, estimate)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: tracked.Month.Token, ID: otherEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrWithdrawalLimit)
	split.USD = 1
	require.ErrorIs(t, service.SplitPrior(split), ErrEntryConflict)
	unchanged, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, tracked.Month.Entries, unchanged.Month.Entries)
}

func TestMonthly_ShouldPreservePartialProceeds(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	require.NoError(t, os.WriteFile(
		filepath.Join(service.Store.ConfigDir, monthlyFile),
		legacyMonth(t, id, Withdrawal{USD: 8_000, BRL: new(int64(30_000)), MissingBRL: true}),
		0o600,
	))
	require.NoError(t, service.MigrateMonth())
	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.SplitPrior(SplitRequest{
		Token: snapshot.Month.Token, PriorID: snapshot.Month.Entries[0].ID, EntryID: datedEntryID,
		Date: savedWithdrawalDate, USD: 5_000, BRL: new(int64(20_000)),
	}))
	tracked, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, []Entry{
		{
			ID: snapshot.Month.Entries[0].ID, PaymentID: id, USD: 3_000,
			BRL: new(int64(10_000)), MissingBRL: true, Prior: true,
		},
		{ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 5_000, BRL: new(int64(20_000))},
	}, tracked.Month.Entries)
	require.Equal(t, Withdrawal{USD: 8_000, BRL: new(int64(30_000)), MissingBRL: true}, tracked.Month.Withdrawals[id])
}

func TestMonthly_ShouldRejectSplitThatDropsKnownBRL(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	require.NoError(t, os.WriteFile(
		filepath.Join(service.Store.ConfigDir, monthlyFile),
		legacyMonth(t, id, Withdrawal{USD: 8_000, BRL: new(int64(30_000))}),
		0o600,
	))
	require.NoError(t, service.MigrateMonth())
	snapshot := mustSnapshot(t, service)
	require.ErrorIs(t, service.SplitPrior(SplitRequest{
		Token: snapshot.Month.Token, PriorID: snapshot.Month.Entries[0].ID, EntryID: datedEntryID,
		Date: savedWithdrawalDate, USD: 5_000, BRL: new(int64(30_000)),
	}), ErrInvalidWithdrawal)
	tracked := mustSnapshot(t, service)
	require.Equal(t, snapshot.Month.Entries, tracked.Month.Entries)
}

func TestMonthly_ShouldKeepClosedMonthInLocalHistory(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	service.Now = func() time.Time { return now }
	snapshot := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1000, MissingBRL: true,
	}))
	tracked := mustSnapshot(t, service)
	require.NoError(t, service.ChangeMonth(MonthlyChange{Token: tracked.Month.Token, Reset: true}))
	cleared := mustSnapshot(t, service)
	require.Empty(t, cleared.Month.Entries)
	require.Empty(t, cleared.Month.Received)
	require.Equal(t, []Month{{
		Schema: monthlySchema, Month: openMonth, Token: tracked.Month.Token,
		Entries: []Entry{{
			ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 1000, MissingBRL: true,
		}},
		Received: map[uint64]string{id: openMonthDate},
	}}, cleared.History)

	require.NoError(t, service.ChangeMonth(MonthlyChange{Token: cleared.Month.Token, Reset: true}))
	require.Len(t, mustSnapshot(t, service).History, 1)

	now = time.Date(2027, 1, 2, 12, 0, 0, 0, time.Local)
	january := withReceipt(t, service, id, "2027-01-02")
	require.Equal(t, "2027-01", january.Month.Month)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: january.Month.Token, ID: otherEntryID, PaymentID: id, USD: 500, MissingBRL: true,
	}))
	now = time.Date(2027, 2, 1, 12, 0, 0, 0, time.Local)
	february := mustSnapshot(t, service)
	require.Equal(t, "2027-02", february.Month.Month)
	require.Equal(t, []string{"2027-01", openMonth}, []string{february.History[0].Month, february.History[1].Month})
	require.Equal(t, otherEntryID, february.History[0].Entries[0].ID)
}

func TestMonthly_ShouldNotReplaceFileWithInvalidRow(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	snapshot := mustSnapshot(t, service)
	month := snapshot.Month
	month.Entries = []Entry{{
		ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 100,
	}}
	require.Error(t, service.writeMonth(&month))
	tracked := mustSnapshot(t, service)
	require.Empty(t, tracked.Month.Entries)
}

func TestMonthly_ShouldEnforceMonthlyRemainder(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	snapshot := withReceipt(t, service, id, savedWithdrawalDate)
	create := EntryRequest{Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 10_000, MissingBRL: true}
	require.NoError(t, service.CreateEntry(create))
	require.NoError(t, service.CreateEntry(create))
	tracked, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, []Entry{{
		ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 10_000, MissingBRL: true,
	}}, tracked.Month.Entries)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: tracked.Month.Token, ID: otherEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrWithdrawalSettled)
	create.USD = 10_001
	require.ErrorIs(t, service.CreateEntry(create), ErrEntryConflict)
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: tracked.Month.Token, ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 10_001, MissingBRL: true,
	}), ErrWithdrawalLimit)
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: tracked.Month.Token, ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 4_000,
		BRL: new(int64(20_000)),
	}))
	corrected, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, Entry{
		ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 4_000, BRL: new(int64(20_000)),
	}, corrected.Month.Entries[0])
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: corrected.Month.Token, ID: otherEntryID, PaymentID: id, USD: 6_000, MissingBRL: true,
	}))
}

func TestMonthly_ShouldReduceOverLimitEntry(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	require.NoError(t, os.WriteFile(
		filepath.Join(service.Store.ConfigDir, monthlyFile),
		legacyMonth(t, id, Withdrawal{USD: 15_000, MissingBRL: true}),
		0o600,
	))
	require.NoError(t, service.MigrateMonth())
	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, int64(15_000), snapshot.Month.Entries[0].USD)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: otherEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrWithdrawalLimit)
	priorID := snapshot.Month.Entries[0].ID
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: priorID, PaymentID: id, USD: 15_001, MissingBRL: true,
	}), ErrWithdrawalLimit)
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: priorID, PaymentID: id, USD: 12_000, MissingBRL: true,
	}))
	reduced, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Equal(t, int64(12_000), reduced.Month.Entries[0].USD)
	require.Empty(t, reduced.Month.Entries[0].Date)
	require.NoError(t, service.RemoveEntry(EntryRequest{Token: reduced.Month.Token, ID: priorID}))
	cleared, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Empty(t, cleared.Month.Entries)
	opened := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: opened.Month.Token, ID: datedEntryID, PaymentID: id, USD: 10_000, MissingBRL: true,
	}))
}

func TestMonthly_ShouldRejectSettledCreate(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	snapshot := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 4_000, MissingBRL: true,
	}))
	created, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.SettleMonth(SettleRequest{Token: created.Month.Token, PaymentID: id, Settled: true}))
	require.NoError(t, service.SettleMonth(SettleRequest{Token: created.Month.Token, PaymentID: id, Settled: true}))
	settled, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.True(t, settled.Month.Settled[id])
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: settled.Month.Token, ID: otherEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrWithdrawalSettled)
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: settled.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 3_000, MissingBRL: true,
	}))
	edited := mustSnapshot(t, service)
	require.Empty(t, edited.Month.Settled)
	require.NoError(t, service.RemoveEntry(EntryRequest{Token: edited.Month.Token, ID: datedEntryID}))
	removed, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.Empty(t, removed.Month.Entries)
	require.Empty(t, removed.Month.Settled)
	require.Equal(t, map[uint64]string{id: openMonthDate}, removed.Month.Received)
	_, err = service.EditPayment(PaymentEdit{Before: removed.Payments[0], Name: "SM", Amount: "90"})
	require.ErrorIs(t, err, ErrPaymentTracked)
}

func TestMonthly_ShouldRejectStaleEntryEdit(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	snapshot := withReceipt(t, service, id, "2026-12-01")
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}))
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, Date: "2026-12-03", USD: 2_000, MissingBRL: true,
	}), ErrMonthChanged)
	current, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 1_000, MissingBRL: true,
	}))
	require.Equal(t, current.Month.Token, mustSnapshot(t, service).Month.Token)
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: current.Month.Token, ID: datedEntryID, PaymentID: id, Date: "2026-11-30", USD: 1_000, MissingBRL: true,
	}), ErrInvalidWithdrawal)
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: current.Month.Token, ID: "missing", PaymentID: id, Date: openMonthDate, USD: 1_000, MissingBRL: true,
	}), ErrEntryNotFound)
}

func TestMonthly_ShouldClearEntriesWhenMonthEnds(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	service.Now = func() time.Time { return now }
	snapshot := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}))
	created, err := service.MonthlySnapshot()
	require.NoError(t, err)
	require.NoError(t, service.SettleMonth(SettleRequest{Token: created.Month.Token, PaymentID: id, Settled: true}))
	settled := mustSnapshot(t, service)
	require.NoError(t, service.ChangeMonth(MonthlyChange{Token: settled.Month.Token, Reset: true}))
	require.ErrorIs(t, service.ChangeMonth(MonthlyChange{Token: settled.Month.Token, Reset: true}), ErrMonthChanged)
	cleared := mustSnapshot(t, service)
	require.Empty(t, cleared.Month.Entries)
	require.Empty(t, cleared.Month.Settled)
	require.Empty(t, cleared.Month.Received)
	reopened := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: reopened.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}))
	now = now.AddDate(0, 1, 0)
	next := mustSnapshot(t, service)
	require.Equal(t, "2027-01", next.Month.Month)
	require.Empty(t, next.Month.Entries)
	require.Empty(t, next.Month.Settled)
	require.Empty(t, next.Month.Received)
}

func TestMonthly_ShouldPreserveInvalidEntries(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	month := Month{
		Schema: monthlySchema, Month: openMonth, Token: "stored-token",
		Entries: []Entry{{
			ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: math.MaxInt64/2 + 1, MissingBRL: true,
		}, {
			ID: otherEntryID, PaymentID: id, Date: openMonthDate, USD: math.MaxInt64/2 + 1, MissingBRL: true,
		}},
	}
	raw, err := json.Marshal(month)
	require.NoError(t, err)
	path := filepath.Join(service.Store.ConfigDir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))
	_, err = service.MonthlySnapshot()
	require.ErrorIs(t, err, ErrMonthlyUnavailable)
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, raw, kept)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: "stored-token", ID: extraEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrMonthlyUnavailable)
}

func TestMonthly_ShouldBlockWritesUntilInstallCommits(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local), "100")
	raw := legacyMonth(t, id, Withdrawal{USD: 4_000, BRL: new(int64(20_000))})
	path := filepath.Join(service.Store.ConfigDir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))

	require.NoError(t, service.BeginInstall())
	require.NoError(t, service.BeginInstall())
	marker := filepath.Join(service.Store.ConfigDir, monthlyMarkerFile)
	info, err := os.Stat(marker)
	require.NoError(t, err)
	require.Equal(t, os.FileMode(0o600), info.Mode().Perm())
	backup, err := os.ReadFile(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.NoError(t, err)
	require.Equal(t, raw, backup)

	snapshot := mustSnapshot(t, service)
	require.Equal(t, monthlySchema, snapshot.Month.Schema)
	require.Len(t, snapshot.Month.Entries, 1)
	require.Equal(t, []Entry{{
		ID: snapshot.Month.Entries[0].ID, PaymentID: id, USD: 4_000, BRL: new(int64(20_000)), Prior: true,
	}}, snapshot.Month.Entries)
	require.Empty(t, snapshot.Month.Entries[0].Date)
	create := EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}
	require.ErrorIs(t, service.CreateEntry(create), ErrMonthlyInstalling)
	require.ErrorIs(t, service.ChangeMonth(MonthlyChange{Token: snapshot.Month.Token, Reset: true}), ErrMonthlyInstalling)
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.NotEqual(t, raw, kept)

	require.NoError(t, service.CommitInstall())
	require.NoError(t, service.CommitInstall())
	_, err = os.Stat(marker)
	require.ErrorIs(t, err, os.ErrNotExist)
	backupAfter, err := os.ReadFile(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.NoError(t, err)
	require.Equal(t, backup, backupAfter)
	opened := withReceipt(t, service, id, "2026-12-02")
	create.Token = opened.Month.Token
	require.NoError(t, service.CreateEntry(create))
}

func TestMonthly_ShouldLeaveAbsentTrackerAbsent(t *testing.T) {
	service, _ := monthlyPayment(t, time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local), "100")
	dir := service.Store.ConfigDir
	require.NoError(t, service.BeginInstall())
	_, err := os.Stat(filepath.Join(dir, monthlyFile))
	require.ErrorIs(t, err, os.ErrNotExist)
	_, err = os.Stat(filepath.Join(dir, monthlyMarkerFile))
	require.NoError(t, err)
	snapshot := mustSnapshot(t, service)
	require.Empty(t, snapshot.Month.Entries)
	_, err = os.Stat(filepath.Join(dir, monthlyFile))
	require.ErrorIs(t, err, os.ErrNotExist)

	require.NoError(t, service.CommitInstall())
	_, err = os.Stat(filepath.Join(dir, monthlyMarkerFile))
	require.ErrorIs(t, err, os.ErrNotExist)
	_, err = os.Stat(filepath.Join(dir, monthlyFile))
	require.ErrorIs(t, err, os.ErrNotExist)
	_, err = os.Stat(filepath.Join(dir, monthlyBackupFile))
	require.ErrorIs(t, err, os.ErrNotExist)
}

func TestMonthly_ShouldRefuseInstallOfUnreadableTracker(t *testing.T) {
	service, _ := monthlyPayment(t, time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local), "100")
	dir := service.Store.ConfigDir
	raw := []byte(`{"schema":1,"month":"2026-12","token":"legacy","withdrawals":{"99":{"usd":100,"missing_brl":true}}}`)
	path := filepath.Join(dir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))

	require.Error(t, service.BeginInstall())
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, raw, kept)
	_, err = os.Stat(filepath.Join(dir, monthlyMarkerFile))
	require.ErrorIs(t, err, os.ErrNotExist)
	_, err = os.Stat(filepath.Join(dir, monthlyBackupFile))
	require.ErrorIs(t, err, os.ErrNotExist)
}

func TestMonthly_ShouldRefuseCommitOfLegacyTracker(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 2, 12, 0, 0, 0, time.Local), "100")
	dir := service.Store.ConfigDir
	raw := legacyMonth(t, id, Withdrawal{USD: 4_000, MissingBRL: true})
	path := filepath.Join(dir, monthlyFile)
	require.NoError(t, os.WriteFile(path, raw, 0o600))
	marker := filepath.Join(dir, monthlyMarkerFile)
	require.NoError(t, os.WriteFile(marker, []byte("installing\n"), 0o600))

	require.ErrorIs(t, service.CommitInstall(), errLegacyMonth)
	_, err := os.Stat(marker)
	require.NoError(t, err)
	kept, err := os.ReadFile(path)
	require.NoError(t, err)
	require.Equal(t, raw, kept)
}

func TestMonthly_ShouldMarkCurrentSchemaWithoutBackup(t *testing.T) {
	service, id := monthlyPayment(t, time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local), "100")
	snapshot := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: snapshot.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}))
	require.NoError(t, service.BeginInstall())
	_, err := os.Stat(filepath.Join(service.Store.ConfigDir, monthlyBackupFile))
	require.ErrorIs(t, err, os.ErrNotExist)
	tracked := mustSnapshot(t, service)
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: tracked.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 900, MissingBRL: true,
	}), ErrMonthlyInstalling)
	require.NoError(t, service.CommitInstall())
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: tracked.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 900, MissingBRL: true,
	}))
}

func monthlyPayment(t *testing.T, now time.Time, amount string) (Service, uint64) {
	t.Helper()
	service := Service{
		Store:        Store{ConfigDir: t.TempDir()},
		Now:          func() time.Time { return now },
		TrackMonthly: true,
	}
	id, err := service.EditPayment(PaymentEdit{Name: "SM", Amount: amount})
	require.NoError(t, err)
	return service, id
}

func legacyMonth(t *testing.T, id uint64, withdrawal Withdrawal) []byte {
	t.Helper()
	raw, err := json.Marshal(Month{
		Schema: legacySchema, Month: openMonth, Token: "legacy-token",
		Withdrawals: map[uint64]Withdrawal{id: withdrawal},
	})
	require.NoError(t, err)
	return raw
}

func TestMonthly_ShouldRequireReceiptBeforeWithdrawal(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	service.Now = func() time.Time { return now }
	current := mustSnapshot(t, service)
	create := EntryRequest{Token: current.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true}
	require.ErrorIs(t, service.CreateEntry(create), ErrReceiptRequired)
	require.ErrorIs(t, service.SetReceipt(ReceiptRequest{
		Token: current.Month.Token, PaymentID: id, Date: "2026-12-16",
	}), ErrReceiptDate)
	require.ErrorIs(t, service.SetReceipt(ReceiptRequest{
		Token: current.Month.Token, PaymentID: id, Date: "2026-02-31",
	}), ErrInvalidWithdrawal)

	opened := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.SetReceipt(ReceiptRequest{
		Token: opened.Month.Token, PaymentID: id, Date: openMonthDate,
	}))
	require.Equal(t, opened.Month.Token, mustSnapshot(t, service).Month.Token)
	_, err := service.EditPayment(PaymentEdit{Before: opened.Payments[0], Name: "SM", Amount: "90"})
	require.ErrorIs(t, err, ErrPaymentTracked)

	now = time.Date(2026, 12, 14, 12, 0, 0, 0, time.Local)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: opened.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}), ErrReceiptDate)
	now = time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: opened.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}))
	recorded := mustSnapshot(t, service)
	require.Empty(t, recorded.Month.Settled)
	require.ErrorIs(t, service.EditEntry(EntryRequest{
		Token: recorded.Month.Token, ID: datedEntryID, PaymentID: id, Date: savedWithdrawalDate, USD: 1_000, MissingBRL: true,
	}), ErrReceiptDate)
	require.ErrorIs(t, service.SetReceipt(ReceiptRequest{
		Token: recorded.Month.Token, PaymentID: id, Date: "",
	}), ErrInvalidWithdrawal)

	require.NoError(t, service.RemoveEntry(EntryRequest{Token: recorded.Month.Token, ID: datedEntryID}))
	cleared := mustSnapshot(t, service)
	require.NoError(t, service.SetReceipt(ReceiptRequest{Token: cleared.Month.Token, PaymentID: id, Date: ""}))
	empty := mustSnapshot(t, service)
	require.Empty(t, empty.Month.Received)
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: empty.Month.Token, ID: datedEntryID, PaymentID: id, USD: 1_000, MissingBRL: true,
	}), ErrReceiptRequired)

	kept := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.ChangeMonth(MonthlyChange{Token: kept.Month.Token, Reset: true}))
	archived := mustSnapshot(t, service)
	require.Empty(t, archived.Month.Received)
	require.Equal(t, []Month{{
		Schema: monthlySchema, Month: openMonth, Token: kept.Month.Token,
		Received: map[uint64]string{id: openMonthDate},
	}}, archived.History)
}

func TestMonthly_ShouldSettleWhenWithdrawalsReachRecurringAmount(t *testing.T) {
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.Local)
	service, id := monthlyPayment(t, now, "100")
	service.Now = func() time.Time { return now }
	opened := withReceipt(t, service, id, openMonthDate)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: opened.Month.Token, ID: datedEntryID, PaymentID: id, USD: 4_000, MissingBRL: true,
	}))
	partial := mustSnapshot(t, service)
	require.Empty(t, partial.Month.Settled)
	require.NoError(t, service.CreateEntry(EntryRequest{
		Token: partial.Month.Token, ID: otherEntryID, PaymentID: id, USD: 6_000, MissingBRL: true,
	}))
	finished := mustSnapshot(t, service)
	require.True(t, finished.Month.Settled[id])
	require.ErrorIs(t, service.CreateEntry(EntryRequest{
		Token: finished.Month.Token, ID: extraEntryID, PaymentID: id, USD: 1, MissingBRL: true,
	}), ErrWithdrawalSettled)

	require.NoError(t, service.EditEntry(EntryRequest{
		Token: finished.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 3_000, MissingBRL: true,
	}))
	reopened := mustSnapshot(t, service)
	require.Empty(t, reopened.Month.Settled)
	require.NoError(t, service.EditEntry(EntryRequest{
		Token: reopened.Month.Token, ID: datedEntryID, PaymentID: id, Date: openMonthDate, USD: 4_000, MissingBRL: true,
	}))
	restored := mustSnapshot(t, service)
	require.True(t, restored.Month.Settled[id])

	require.NoError(t, service.ChangeMonth(MonthlyChange{Token: restored.Month.Token, Reset: true}))
	archived := mustSnapshot(t, service)
	require.Equal(t, openMonthDate, archived.History[0].Received[id])
	require.True(t, archived.History[0].Settled[id])
	require.Empty(t, archived.Month.Received)
	require.Empty(t, archived.Month.Settled)
}

func withReceipt(t *testing.T, service Service, id uint64, date string) MonthlySnapshot {
	t.Helper()
	current := mustSnapshot(t, service)
	require.NoError(t, service.SetReceipt(ReceiptRequest{
		Token: current.Month.Token, PaymentID: id, Date: date,
	}))
	return mustSnapshot(t, service)
}

func mustSnapshot(t *testing.T, service Service) MonthlySnapshot {
	t.Helper()
	snapshot, err := service.MonthlySnapshot()
	require.NoError(t, err)
	return snapshot
}

func entryTotals(entries []Entry) (int64, int64) {
	var usd, brl int64
	for _, entry := range entries {
		usd += entry.USD
		if entry.BRL != nil {
			brl += *entry.BRL
		}
	}
	return usd, brl
}
