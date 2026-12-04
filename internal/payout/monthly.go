package payout

import (
	"crypto/rand"
	"errors"
	"fmt"
	"maps"
	"math"
	"os"
	"path/filepath"
	"slices"
	"time"
	"unicode"

	"github.com/fascari/payments-manager/pkg/atomicfile"
	"github.com/fascari/payments-manager/pkg/jsonfile"
)

const (
	monthlyFile        = "monthly-withdrawals.json"
	monthlyHistoryFile = "monthly-history.json"
	monthlyBackupFile  = "monthly-withdrawals.json.backup"
	monthlyMarkerFile  = "monthly-withdrawals.json.installing"
	legacySchema       = 1
	monthlySchema      = 2
	monthFormat        = "2006-01"
)

var (
	ErrMonthChanged       = errors.New("monthly withdrawals changed")
	ErrPaymentTracked     = errors.New("payment has monthly withdrawals")
	ErrInvalidWithdrawal  = errors.New("invalid withdrawal totals")
	ErrMonthlyUnavailable = errors.New("monthly withdrawals unavailable")
	ErrWithdrawalLimit    = errors.New("withdrawal exceeds monthly remainder")
	ErrWithdrawalSettled  = errors.New("payment withdrawals are settled")
	ErrReceiptRequired    = errors.New("receipt date is required")
	ErrReceiptDate        = errors.New("withdrawal precedes receipt date")
	ErrEntryConflict      = errors.New("withdrawal entry conflict")
	ErrEntryNotFound      = errors.New("withdrawal entry not found")
	ErrMonthlyInstalling  = errors.New("monthly installation in progress")
	errMonthlyFile        = errors.New("invalid monthly withdrawal file")
	errLegacyMonth        = errors.New("monthly withdrawals need migration")
	errMonthBackwards     = errors.New("calendar month precedes stored withdrawals")
)

type (
	Withdrawal struct {
		USD        int64  `json:"usd"`
		BRL        *int64 `json:"brl,omitempty"`
		MissingBRL bool   `json:"missing_brl"`
		Settled    bool   `json:"settled"`
	}
	Entry struct {
		ID         string `json:"id"`
		PaymentID  uint64 `json:"payment_id"`
		Date       string `json:"date,omitempty"`
		USD        int64  `json:"usd"`
		BRL        *int64 `json:"brl,omitempty"`
		MissingBRL bool   `json:"missing_brl,omitempty"`
		Prior      bool   `json:"prior_balance,omitempty"`
	}
	Month struct {
		Schema      int                   `json:"schema"`
		Month       string                `json:"month"`
		Token       string                `json:"token"`
		Entries     []Entry               `json:"entries,omitempty"`
		Settled     map[uint64]bool       `json:"settled,omitempty"`
		Received    map[uint64]string     `json:"received,omitempty"`
		Withdrawals map[uint64]Withdrawal `json:"withdrawals,omitempty"`
	}
	MonthlySnapshot struct {
		Payments []Payment
		Month    Month
		History  []Month
	}
	historyFile struct {
		Months []Month `json:"months"`
	}
	MonthlyChange struct {
		Token      string
		Payment    Payment
		Withdrawal Withdrawal
		Reset      bool
	}
	errMonthUnavailable struct {
		payments []Payment
		cause    error
	}
	EntryRequest struct {
		Token      string
		ID         string
		PaymentID  uint64
		Date       string
		USD        int64
		BRL        *int64
		MissingBRL bool
	}
	SettleRequest struct {
		Token     string
		PaymentID uint64
		Settled   bool
	}
	ReceiptRequest struct {
		Token     string
		PaymentID uint64
		Date      string
	}
	SplitRequest struct {
		Token   string
		PriorID string
		EntryID string
		Date    string
		USD     int64
		BRL     *int64
	}
)

func (w Withdrawal) valid() bool {
	if w.USD == 0 {
		return w.BRL == nil && !w.MissingBRL
	}
	return w.USD > 0 && proceedsValid(w.BRL, w.MissingBRL)
}

func (s MonthlySnapshot) Estimate(rate string) (int64, error) {
	totals, err := s.Month.aggregates()
	if err != nil {
		return 0, ErrInvalidWithdrawal
	}
	remaining := make([]Payment, 0, len(s.Payments))
	for _, payment := range s.Payments {
		if payment.Cents <= 0 {
			return 0, ErrInvalidPayment
		}
		withdrawal := totals[payment.ID]
		if !withdrawal.Settled && withdrawal.USD < payment.Cents {
			remaining = append(remaining, Payment{Cents: payment.Cents - withdrawal.USD})
		}
	}
	return EstimateTotal(remaining, rate)
}

func (s Service) MonthlySnapshot() (MonthlySnapshot, error) {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return MonthlySnapshot{}, err
	}
	defer func() {
		_ = lock.Close()
	}()
	return s.monthlySnapshot()
}

// ViewMonth reports the stored month without creating a file or rolling the month forward.
func (s Service) ViewMonth() (MonthlySnapshot, error) {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return MonthlySnapshot{}, err
	}
	defer func() {
		_ = lock.Close()
	}()
	return s.snapshotMonth(true)
}

func (s Service) monthlySnapshot() (MonthlySnapshot, error) {
	return s.snapshotMonth(false)
}

func (e errMonthUnavailable) Error() string {
	return e.cause.Error()
}

func (e errMonthUnavailable) Unwrap() error {
	return e.cause
}

// UnavailablePayments returns the payment list retained when a monthly read fails after payments load.
func UnavailablePayments(err error) ([]Payment, bool) {
	failure, ok := errors.AsType[errMonthUnavailable](err)
	if !ok {
		return nil, false
	}
	return failure.payments, true
}

func unavailableMonth(payments []Payment, err error) error {
	return errMonthUnavailable{
		payments: payments,
		cause:    fmt.Errorf("%w: %w", ErrMonthlyUnavailable, err),
	}
}

func (s Service) snapshotMonth(storedOnly bool) (MonthlySnapshot, error) {
	payments, err := s.Store.ReadPayments()
	if err != nil {
		return MonthlySnapshot{}, err
	}
	ids, err := paymentIDs(payments.Entries)
	if err != nil {
		return MonthlySnapshot{}, err
	}
	var month Month
	var readErr error
	if storedOnly {
		month, readErr = s.readStored()
	} else {
		month, readErr = s.readMonth()
	}
	if readErr != nil {
		return MonthlySnapshot{}, unavailableMonth(payments.Entries, readErr)
	}
	if err := month.knownPayments(ids); err != nil {
		return MonthlySnapshot{}, unavailableMonth(payments.Entries, err)
	}
	totals, err := month.aggregates()
	if err != nil {
		return MonthlySnapshot{}, unavailableMonth(payments.Entries, err)
	}
	month.Withdrawals = totals
	history, err := s.readHistory()
	if err != nil {
		return MonthlySnapshot{}, unavailableMonth(payments.Entries, err)
	}
	return MonthlySnapshot{
		Payments: payments.Entries,
		Month:    month,
		History:  history,
	}, nil
}

func (s Service) ChangeMonth(change MonthlyChange) error {
	return s.commitMonth(change.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		if change.Reset {
			if err := s.archiveMonth(*month); err != nil {
				return false, err
			}
			month.Entries = nil
			month.Settled = nil
			month.Received = nil
			return true, nil
		}
		return month.applyWithdrawal(change, snapshot.Payments)
	})
}

func (s Service) CreateEntry(req EntryRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return applyCreate(snapshot, month, req, s.Now().In(time.Local))
	})
}

func (s Service) EditEntry(req EntryRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return applyEdit(snapshot, month, req)
	})
}

func (s Service) RemoveEntry(req EntryRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return applyRemove(snapshot.Payments, month, req.ID)
	})
}

func (s Service) SettleMonth(req SettleRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return applySettle(snapshot, month, req)
	})
}

func (s Service) SetReceipt(req ReceiptRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return s.applyReceipt(snapshot, month, req)
	})
}

func (s Service) SplitPrior(req SplitRequest) error {
	return s.commitMonth(req.Token, func(snapshot MonthlySnapshot, month *Month) (bool, error) {
		return applySplit(month, req, snapshot)
	})
}

func (s Service) MigrateMonth() error {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return err
	}
	defer func() {
		_ = lock.Close()
	}()
	return s.installLocked(false)
}

// BeginInstall marks the tracker before publishing schema 2. Monthly writes stay
// rejected until CommitInstall, so a failed install can restore the backup.
func (s Service) BeginInstall() error {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return err
	}
	defer func() {
		_ = lock.Close()
	}()
	return s.installLocked(true)
}

// CommitInstall drops the install marker after schema 2 is in place. The installer
// removes the backup only after this returns.
func (s Service) CommitInstall() error {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return err
	}
	defer func() {
		_ = lock.Close()
	}()
	path := filepath.Join(s.Store.ConfigDir, monthlyFile)
	_, err = os.Stat(path)
	if errors.Is(err, os.ErrNotExist) {
		return removeInstallMarker(s.Store.ConfigDir)
	}
	if err != nil {
		return err
	}
	var month Month
	if err := jsonfile.Read(path, &month); err != nil {
		return fmt.Errorf("read monthly withdrawals: %w", err)
	}
	if month.Schema != monthlySchema {
		return errLegacyMonth
	}
	if err := month.validate(); err != nil {
		return err
	}
	return removeInstallMarker(s.Store.ConfigDir)
}

func (s Service) installLocked(mark bool) error {
	var month Month
	err := jsonfile.Read(filepath.Join(s.Store.ConfigDir, monthlyFile), &month)
	if errors.Is(err, os.ErrNotExist) {
		return s.markInstall(mark)
	}
	if err != nil {
		return fmt.Errorf("read monthly withdrawals: %w", err)
	}
	if err := month.validate(); err != nil {
		return err
	}
	if month.Schema == monthlySchema {
		return s.markInstall(mark)
	}
	converted, err := s.convertLegacy(month)
	if err != nil {
		return err
	}
	if err := s.markInstall(mark); err != nil {
		return err
	}
	if err := backupMonthly(s.Store.ConfigDir); err != nil {
		return err
	}
	return s.writeMonth(&converted)
}

func (s Service) convertLegacy(month Month) (Month, error) {
	payments, err := s.Store.ReadPayments()
	if err != nil {
		return Month{}, err
	}
	ids, err := paymentIDs(payments.Entries)
	if err != nil {
		return Month{}, err
	}
	return month.toSchema2(ids)
}

func (s Service) markInstall(mark bool) error {
	if !mark {
		return nil
	}
	return writeInstallMarker(s.Store.ConfigDir)
}

func (s Service) commitMonth(token string, mutate func(MonthlySnapshot, *Month) (bool, error)) error {
	lock, err := s.Store.lockPayments()
	if err != nil {
		return err
	}
	defer func() {
		_ = lock.Close()
	}()
	if s.installing() {
		return ErrMonthlyInstalling
	}
	snapshot, err := s.monthlySnapshot()
	if err != nil {
		return err
	}
	month := snapshot.Month
	month.Entries = slices.Clone(month.Entries)
	month.Settled = maps.Clone(month.Settled)
	month.Received = maps.Clone(month.Received)
	month.Withdrawals = nil
	changed, err := mutate(snapshot, &month)
	if err != nil {
		return err
	}
	if !changed {
		return nil
	}
	if token != snapshot.Month.Token {
		return ErrMonthChanged
	}
	return s.writeMonth(&month)
}

func (month *Month) applyWithdrawal(change MonthlyChange, payments []Payment) (bool, error) {
	if !change.Withdrawal.valid() || change.Payment.ID == 0 {
		return false, ErrInvalidWithdrawal
	}
	if !slices.Contains(payments, change.Payment) {
		return false, ErrPaymentChanged
	}
	recorded, err := sumUSD(month.Entries, change.Payment.ID)
	if err != nil {
		return false, err
	}
	if change.Withdrawal.USD > change.Payment.Cents && change.Withdrawal.USD > recorded {
		return false, ErrWithdrawalLimit
	}
	month.Entries = slices.DeleteFunc(month.Entries, func(entry Entry) bool {
		return entry.PaymentID == change.Payment.ID
	})
	delete(month.Settled, change.Payment.ID)
	if change.Withdrawal == (Withdrawal{}) {
		return true, nil
	}
	if change.Withdrawal.USD > 0 {
		month.Entries = append(month.Entries, Entry{
			ID:         rand.Text(),
			PaymentID:  change.Payment.ID,
			USD:        change.Withdrawal.USD,
			BRL:        change.Withdrawal.BRL,
			MissingBRL: change.Withdrawal.MissingBRL,
			Prior:      true,
		})
	}
	if change.Withdrawal.Settled {
		month.setSettled(change.Payment.ID)
	}
	return true, nil
}

func applyCreate(snapshot MonthlySnapshot, month *Month, req EntryRequest, now time.Time) (bool, error) {
	if !validEntryID(req.ID) || req.USD <= 0 || !proceedsValid(req.BRL, req.MissingBRL) {
		return false, ErrInvalidWithdrawal
	}
	if index := entryIndex(month.Entries, req.ID); index >= 0 {
		if sameCreate(month.Entries[index], req) {
			return false, nil
		}
		return false, ErrEntryConflict
	}
	if now.Format(monthFormat) != month.Month {
		return false, ErrInvalidWithdrawal
	}
	req.Date = now.Format(time.DateOnly)
	payment, err := acceptCreate(month, snapshot, req)
	if err != nil {
		return false, err
	}
	month.Entries = append(month.Entries, Entry{
		ID:         req.ID,
		PaymentID:  req.PaymentID,
		Date:       req.Date,
		USD:        req.USD,
		BRL:        req.BRL,
		MissingBRL: req.MissingBRL,
	})
	if err := month.syncSettled(payment); err != nil {
		return false, err
	}
	return true, nil
}

func acceptCreate(month *Month, snapshot MonthlySnapshot, req EntryRequest) (Payment, error) {
	payment, ok := paymentByID(snapshot.Payments, req.PaymentID)
	if !ok {
		return Payment{}, ErrPaymentChanged
	}
	if month.Settled[req.PaymentID] {
		return Payment{}, ErrWithdrawalSettled
	}
	recorded, err := sumUSD(month.Entries, req.PaymentID)
	if err != nil {
		return Payment{}, err
	}
	next, err := addCents(recorded, req.USD)
	if err != nil {
		return Payment{}, ErrInvalidWithdrawal
	}
	if next > payment.Cents {
		return Payment{}, ErrWithdrawalLimit
	}
	if err := month.requireReceipt(req.PaymentID, req.Date); err != nil {
		return Payment{}, err
	}
	return payment, nil
}

func (s Service) applyReceipt(snapshot MonthlySnapshot, month *Month, req ReceiptRequest) (bool, error) {
	if _, ok := paymentByID(snapshot.Payments, req.PaymentID); !ok {
		return false, ErrPaymentChanged
	}
	if req.Date == "" {
		return clearReceipt(month, req.PaymentID)
	}
	if !validDay(req.Date) {
		return false, ErrInvalidWithdrawal
	}
	today := s.Now().In(time.Local).Format(time.DateOnly)
	if req.Date > today {
		return false, ErrReceiptDate
	}
	if month.Received[req.PaymentID] == req.Date {
		return false, nil
	}
	if err := receiptCovers(month.Entries, req.PaymentID, req.Date); err != nil {
		return false, err
	}
	if month.Received == nil {
		month.Received = make(map[uint64]string)
	}
	month.Received[req.PaymentID] = req.Date
	return true, nil
}

func applyEdit(snapshot MonthlySnapshot, month *Month, req EntryRequest) (bool, error) {
	index := entryIndex(month.Entries, req.ID)
	if index < 0 {
		return false, ErrEntryNotFound
	}
	current := month.Entries[index]
	updated, err := editedEntry(current, req, month.Month)
	if err != nil {
		return false, err
	}
	if sameEntry(current, updated) {
		return false, nil
	}
	payment, ok := paymentByID(snapshot.Payments, current.PaymentID)
	if !ok {
		return false, ErrPaymentChanged
	}
	if !updated.Prior {
		if err := month.datedOnOrAfterReceipt(updated.PaymentID, updated.Date); err != nil {
			return false, err
		}
	}
	if err := withinCap(month.Entries, payment, current.USD, updated.USD); err != nil {
		return false, err
	}
	month.Entries[index] = updated
	if err := month.syncSettled(payment); err != nil {
		return false, err
	}
	return true, nil
}

func applyRemove(payments []Payment, month *Month, id string) (bool, error) {
	index := entryIndex(month.Entries, id)
	if index < 0 {
		return false, ErrEntryNotFound
	}
	paymentID := month.Entries[index].PaymentID
	month.Entries = slices.Delete(month.Entries, index, index+1)
	payment, ok := paymentByID(payments, paymentID)
	if !ok {
		return true, nil
	}
	return true, month.syncSettled(payment)
}

func applySettle(snapshot MonthlySnapshot, month *Month, req SettleRequest) (bool, error) {
	if _, ok := paymentByID(snapshot.Payments, req.PaymentID); !ok {
		return false, ErrPaymentChanged
	}
	if month.Settled[req.PaymentID] == req.Settled {
		return false, nil
	}
	if !req.Settled {
		delete(month.Settled, req.PaymentID)
		return true, nil
	}
	month.setSettled(req.PaymentID)
	return true, nil
}

func applySplit(month *Month, req SplitRequest, snapshot MonthlySnapshot) (bool, error) {
	current := snapshot.Month.Month
	if index := entryIndex(month.Entries, req.EntryID); index >= 0 {
		if matchesSplit(month.Entries[index], req) {
			return false, nil
		}
		return false, ErrEntryConflict
	}
	if !validEntryID(req.EntryID) || req.USD <= 0 || !dateInMonth(req.Date, current) {
		return false, ErrInvalidWithdrawal
	}
	index := slices.IndexFunc(month.Entries, func(entry Entry) bool {
		return entry.ID == req.PriorID && entry.Prior
	})
	if index < 0 {
		return false, ErrEntryNotFound
	}
	paymentID := month.Entries[index].PaymentID
	if err := month.datedOnOrAfterReceipt(paymentID, req.Date); err != nil {
		return false, err
	}
	updated, created, err := splitEntry(month.Entries[index], req)
	if err != nil {
		return false, err
	}
	if updated.USD == 0 {
		month.Entries = slices.Delete(month.Entries, index, index+1)
	} else {
		month.Entries[index] = updated
	}
	month.Entries = append(month.Entries, created)
	payment, ok := paymentByID(snapshot.Payments, paymentID)
	if !ok {
		return true, nil
	}
	return true, month.syncSettled(payment)
}

func splitEntry(prior Entry, req SplitRequest) (Entry, Entry, error) {
	nextUSD, err := subCents(prior.USD, req.USD)
	if err != nil {
		return Entry{}, Entry{}, ErrInvalidWithdrawal
	}
	nextBRL, err := splitBRL(prior, req)
	if err != nil {
		return Entry{}, Entry{}, err
	}
	if nextUSD == 0 && nextBRL != nil {
		return Entry{}, Entry{}, ErrInvalidWithdrawal
	}
	// A covered prior row cannot keep a positive USD amount after its BRL is all moved.
	if nextUSD > 0 && nextBRL == nil && !prior.MissingBRL {
		return Entry{}, Entry{}, ErrInvalidWithdrawal
	}
	created := Entry{
		ID:         req.EntryID,
		PaymentID:  prior.PaymentID,
		Date:       req.Date,
		USD:        req.USD,
		BRL:        req.BRL,
		MissingBRL: req.BRL == nil || (nextUSD == 0 && prior.MissingBRL),
	}
	if !proceedsValid(created.BRL, created.MissingBRL) {
		return Entry{}, Entry{}, ErrInvalidWithdrawal
	}
	prior.USD = nextUSD
	prior.BRL = nextBRL
	return prior, created, nil
}

func splitBRL(prior Entry, req SplitRequest) (*int64, error) {
	if req.BRL == nil && (prior.BRL == nil || prior.MissingBRL) {
		return prior.BRL, nil
	}
	if req.BRL == nil || prior.BRL == nil {
		return nil, ErrInvalidWithdrawal
	}
	left, err := subCents(*prior.BRL, *req.BRL)
	if err != nil {
		return nil, ErrInvalidWithdrawal
	}
	if left == 0 {
		return nil, nil
	}
	return new(left), nil
}

func editedEntry(current Entry, req EntryRequest, month string) (Entry, error) {
	if req.PaymentID != current.PaymentID || req.USD <= 0 || !proceedsValid(req.BRL, req.MissingBRL) {
		return Entry{}, ErrInvalidWithdrawal
	}
	dated := !current.Prior && !dateInMonth(req.Date, month)
	if current.Prior && req.Date != "" || dated {
		return Entry{}, ErrInvalidWithdrawal
	}
	updated := current
	updated.USD, updated.BRL, updated.MissingBRL = req.USD, req.BRL, req.MissingBRL
	if !current.Prior {
		updated.Date = req.Date
	}
	return updated, nil
}

func withinCap(entries []Entry, payment Payment, previous, nextUSD int64) error {
	recorded, err := sumUSD(entries, payment.ID)
	if err != nil {
		return err
	}
	rest, err := subCents(recorded, previous)
	if err != nil {
		return ErrInvalidWithdrawal
	}
	next, err := addCents(rest, nextUSD)
	if err != nil {
		return ErrInvalidWithdrawal
	}
	if next > payment.Cents && nextUSD > previous {
		return ErrWithdrawalLimit
	}
	return nil
}

func paymentIDs(payments []Payment) (map[uint64]struct{}, error) {
	ids := make(map[uint64]struct{}, len(payments))
	for _, payment := range payments {
		if _, exists := ids[payment.ID]; exists || payment.ID == 0 || payment.Cents <= 0 {
			return nil, ErrInvalidPayment
		}
		ids[payment.ID] = struct{}{}
	}
	return ids, nil
}

func (s Service) readStored() (Month, error) {
	current := s.Now().In(time.Local).Format(monthFormat)
	var month Month
	err := jsonfile.Read(filepath.Join(s.Store.ConfigDir, monthlyFile), &month)
	if errors.Is(err, os.ErrNotExist) {
		return Month{
			Schema: monthlySchema,
			Month:  current,
		}, nil
	}
	if err != nil {
		return Month{}, fmt.Errorf("read monthly withdrawals: %w", err)
	}
	if err := month.validate(); err != nil {
		return Month{}, err
	}
	if month.Schema == legacySchema {
		return Month{}, errLegacyMonth
	}
	if month.Month > current {
		return Month{}, errMonthBackwards
	}
	return month, nil
}

// readMonth and writeMonth use the recurring payments lock to serialize both files.
// Schema 1 stays on disk until MigrateMonth, so a snapshot cannot rewrite the installed tracker.
func (s Service) readMonth() (Month, error) {
	current := s.Now().In(time.Local).Format(monthFormat)
	var month Month
	err := jsonfile.Read(filepath.Join(s.Store.ConfigDir, monthlyFile), &month)
	switch {
	case errors.Is(err, os.ErrNotExist):
		// A snapshot during installation must not create a tracker the rollback would delete.
		if s.installing() {
			return Month{
				Schema: monthlySchema,
				Month:  current,
			}, nil
		}
	case err != nil:
		return Month{}, fmt.Errorf("read monthly withdrawals: %w", err)
	default:
		if err := month.validate(); err != nil {
			return Month{}, err
		}
		if month.Schema == legacySchema {
			return Month{}, errLegacyMonth
		}
		if month.Month > current {
			return Month{}, errMonthBackwards
		}
		if month.Month == current || s.installing() {
			return month, nil
		}
	}
	return s.openCurrentMonth(month, current)
}

func (s Service) openCurrentMonth(previous Month, current string) (Month, error) {
	if previous.Month != "" && previous.Month < current {
		if err := s.archiveMonth(previous); err != nil {
			return Month{}, err
		}
	}
	month := Month{
		Schema: monthlySchema,
		Month:  current,
	}
	err := s.writeMonth(&month)
	return month, err
}

func (month *Month) validate() error {
	if _, err := time.Parse(monthFormat, month.Month); err != nil || month.Token == "" {
		return errMonthlyFile
	}
	switch month.Schema {
	case legacySchema:
		return month.validateLegacy()
	case monthlySchema:
		return month.validateEntries()
	default:
		return errMonthlyFile
	}
}

func (month *Month) validateLegacy() error {
	if len(month.Entries) > 0 || len(month.Settled) > 0 {
		return errMonthlyFile
	}
	for id, withdrawal := range month.Withdrawals {
		if id == 0 || !withdrawal.valid() {
			return errMonthlyFile
		}
	}
	return nil
}

func (month *Month) validateEntries() error {
	if len(month.Withdrawals) > 0 {
		return errMonthlyFile
	}
	seen := make(map[string]struct{}, len(month.Entries))
	totals := make(map[uint64]int64, len(month.Entries))
	brlTotals := make(map[uint64]int64, len(month.Entries))
	for _, entry := range month.Entries {
		if err := month.trackEntry(seen, totals, brlTotals, entry); err != nil {
			return err
		}
	}
	for id, settled := range month.Settled {
		if id == 0 || !settled {
			return errMonthlyFile
		}
	}
	return month.validateReceived()
}

func (month *Month) validateReceived() error {
	for id, date := range month.Received {
		if id == 0 || !validDay(date) {
			return errMonthlyFile
		}
	}
	return nil
}

func (month *Month) trackEntry(seen map[string]struct{}, totals, brlTotals map[uint64]int64, entry Entry) error {
	if !month.entryValid(entry) {
		return errMonthlyFile
	}
	if _, exists := seen[entry.ID]; exists {
		return errMonthlyFile
	}
	seen[entry.ID] = struct{}{}
	next, err := addCents(totals[entry.PaymentID], entry.USD)
	if err != nil {
		return errMonthlyFile
	}
	totals[entry.PaymentID] = next
	if entry.BRL == nil {
		return nil
	}
	nextBRL, err := addCents(brlTotals[entry.PaymentID], *entry.BRL)
	if err != nil {
		return errMonthlyFile
	}
	brlTotals[entry.PaymentID] = nextBRL
	return nil
}

func (month *Month) toSchema2(ids map[uint64]struct{}) (Month, error) {
	converted := Month{
		Schema: monthlySchema,
		Month:  month.Month,
		Token:  month.Token,
	}
	for id, withdrawal := range month.Withdrawals {
		if _, ok := ids[id]; !ok {
			return Month{}, fmt.Errorf("%w: withdrawal for unknown payment", errMonthlyFile)
		}
		converted.addLegacy(id, withdrawal)
	}
	if err := converted.validate(); err != nil {
		return Month{}, err
	}
	return converted, nil
}

func (month *Month) addLegacy(id uint64, withdrawal Withdrawal) {
	if withdrawal.Settled {
		month.setSettled(id)
	}
	if withdrawal.USD == 0 {
		return
	}
	month.Entries = append(month.Entries, Entry{
		ID:         fmt.Sprintf("prior-%d", id),
		PaymentID:  id,
		USD:        withdrawal.USD,
		BRL:        withdrawal.BRL,
		MissingBRL: withdrawal.MissingBRL,
		Prior:      true,
	})
}

func (month *Month) knownPayments(ids map[uint64]struct{}) error {
	for _, entry := range month.Entries {
		if _, ok := ids[entry.PaymentID]; !ok {
			return fmt.Errorf("%w: withdrawal for unknown payment", errMonthlyFile)
		}
	}
	for id := range month.Settled {
		if _, ok := ids[id]; !ok {
			return fmt.Errorf("%w: withdrawal for unknown payment", errMonthlyFile)
		}
	}
	for id := range month.Withdrawals {
		if _, ok := ids[id]; !ok {
			return fmt.Errorf("%w: withdrawal for unknown payment", errMonthlyFile)
		}
	}
	for id := range month.Received {
		if _, ok := ids[id]; !ok {
			return fmt.Errorf("%w: withdrawal for unknown payment", errMonthlyFile)
		}
	}
	return nil
}

func (month *Month) aggregates() (map[uint64]Withdrawal, error) {
	totals := make(map[uint64]Withdrawal)
	for _, entry := range month.Entries {
		current := totals[entry.PaymentID]
		next, err := addCents(current.USD, entry.USD)
		if err != nil {
			return nil, err
		}
		nextBRL, err := addOptional(current.BRL, entry.BRL)
		if err != nil {
			return nil, err
		}
		current.USD = next
		current.BRL = nextBRL
		current.MissingBRL = current.MissingBRL || entry.MissingBRL
		totals[entry.PaymentID] = current
	}
	for id := range month.Settled {
		current := totals[id]
		current.Settled = true
		totals[id] = current
	}
	if len(totals) == 0 {
		return nil, nil
	}
	return totals, nil
}

func (month *Month) tracks(id uint64) bool {
	if month.Settled[id] {
		return true
	}
	if _, ok := month.Received[id]; ok {
		return true
	}
	if _, ok := month.Withdrawals[id]; ok {
		return true
	}
	return slices.ContainsFunc(month.Entries, func(entry Entry) bool {
		return entry.PaymentID == id
	})
}

func (s Service) readHistory() ([]Month, error) {
	var file historyFile
	err := jsonfile.Read(filepath.Join(s.Store.ConfigDir, monthlyHistoryFile), &file)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read monthly history: %w", err)
	}
	months := slices.Clone(file.Months)
	slices.Reverse(months)
	return months, nil
}

func (s Service) archiveMonth(month Month) error {
	if len(month.Entries) == 0 && len(month.Settled) == 0 && len(month.Received) == 0 {
		return nil
	}
	stored := month
	stored.Entries = slices.Clone(month.Entries)
	stored.Settled = maps.Clone(month.Settled)
	stored.Received = maps.Clone(month.Received)
	stored.Withdrawals = nil
	var file historyFile
	path := filepath.Join(s.Store.ConfigDir, monthlyHistoryFile)
	err := jsonfile.Read(path, &file)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("read monthly history: %w", err)
	}
	file.Months = append(file.Months, stored)
	if err := jsonfile.Write(path, file); err != nil {
		return fmt.Errorf("save monthly history: %w", err)
	}
	return nil
}

func (s Service) writeMonth(month *Month) error {
	month.Schema = monthlySchema
	month.Token = rand.Text()
	month.Withdrawals = nil
	if len(month.Settled) == 0 {
		month.Settled = nil
	}
	if len(month.Entries) == 0 {
		month.Entries = nil
	}
	if len(month.Received) == 0 {
		month.Received = nil
	}
	if err := month.validate(); err != nil {
		return err
	}
	if err := jsonfile.Write(filepath.Join(s.Store.ConfigDir, monthlyFile), month); err != nil {
		return fmt.Errorf("save monthly withdrawals: %w", err)
	}
	return nil
}

func (s Service) installing() bool {
	_, err := os.Stat(filepath.Join(s.Store.ConfigDir, monthlyMarkerFile))
	return err == nil
}

func writeInstallMarker(dir string) error {
	path := filepath.Join(dir, monthlyMarkerFile)
	_, err := os.Stat(path)
	if err == nil {
		return nil
	}
	if !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("mark monthly installation: %w", err)
	}
	if err := atomicfile.Write(path, "installing\n"); err != nil {
		return fmt.Errorf("mark monthly installation: %w", err)
	}
	return nil
}

func removeInstallMarker(dir string) error {
	err := os.Remove(filepath.Join(dir, monthlyMarkerFile))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("finish monthly installation: %w", err)
	}
	return nil
}

// Keep the first backup so a later migration retry cannot replace the rollback copy.
func backupMonthly(dir string) error {
	dest := filepath.Join(dir, monthlyBackupFile)
	_, err := os.Stat(dest)
	if err == nil {
		return nil
	}
	if !errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("backup monthly withdrawals: %w", err)
	}
	data, err := os.ReadFile(filepath.Join(dir, monthlyFile))
	if err != nil {
		return fmt.Errorf("backup monthly withdrawals: %w", err)
	}
	if err := atomicfile.Write(dest, string(data)); err != nil {
		return fmt.Errorf("backup monthly withdrawals: %w", err)
	}
	return nil
}

func (month *Month) syncSettled(payment Payment) error {
	recorded, err := sumUSD(month.Entries, payment.ID)
	if err != nil {
		return err
	}
	switch {
	case recorded == payment.Cents:
		month.setSettled(payment.ID)
	case recorded < payment.Cents:
		delete(month.Settled, payment.ID)
	}
	return nil
}

func (month *Month) requireReceipt(id uint64, day string) error {
	receipt, ok := month.Received[id]
	if !ok || receipt == "" {
		return ErrReceiptRequired
	}
	if day < receipt {
		return ErrReceiptDate
	}
	return nil
}

func (month *Month) datedOnOrAfterReceipt(id uint64, day string) error {
	receipt, ok := month.Received[id]
	if !ok || receipt == "" || day >= receipt {
		return nil
	}
	return ErrReceiptDate
}

func clearReceipt(month *Month, id uint64) (bool, error) {
	if _, ok := month.Received[id]; !ok {
		return false, nil
	}
	if slices.ContainsFunc(month.Entries, func(entry Entry) bool {
		return entry.PaymentID == id
	}) {
		return false, ErrInvalidWithdrawal
	}
	delete(month.Received, id)
	return true, nil
}

func receiptCovers(entries []Entry, id uint64, date string) error {
	for _, entry := range entries {
		if entry.PaymentID != id || entry.Prior || entry.Date >= date {
			continue
		}
		return ErrReceiptDate
	}
	return nil
}

func validDay(date string) bool {
	parsed, err := time.Parse(time.DateOnly, date)
	return err == nil && parsed.Format(time.DateOnly) == date
}

func (month *Month) setSettled(id uint64) {
	if month.Settled == nil {
		month.Settled = make(map[uint64]bool)
	}
	month.Settled[id] = true
}

func (month *Month) entryValid(entry Entry) bool {
	if entry.PaymentID == 0 || entry.USD <= 0 || !validEntryID(entry.ID) || !proceedsValid(entry.BRL, entry.MissingBRL) {
		return false
	}
	if entry.Prior {
		return entry.Date == ""
	}
	return dateInMonth(entry.Date, month.Month)
}

func proceedsValid(brl *int64, missing bool) bool {
	if brl == nil {
		return missing
	}
	return *brl >= 0
}

func validEntryID(id string) bool {
	if id == "" || len(id) > 80 {
		return false
	}
	for _, r := range id {
		if unicode.IsControl(r) || unicode.IsSpace(r) {
			return false
		}
	}
	return true
}

func dateInMonth(date, month string) bool {
	parsed, err := time.Parse(time.DateOnly, date)
	return err == nil && parsed.Format(monthFormat) == month
}

func sameCreate(entry Entry, req EntryRequest) bool {
	return !entry.Prior && entry.PaymentID == req.PaymentID && entry.USD == req.USD &&
		entry.MissingBRL == req.MissingBRL && sameMoney(entry.BRL, req.BRL)
}

func sameEntry(left, right Entry) bool {
	return left.ID == right.ID && left.PaymentID == right.PaymentID && left.Date == right.Date &&
		left.USD == right.USD && left.MissingBRL == right.MissingBRL && left.Prior == right.Prior &&
		sameMoney(left.BRL, right.BRL)
}

func matchesSplit(entry Entry, req SplitRequest) bool {
	return !entry.Prior && entry.Date == req.Date && entry.USD == req.USD && sameMoney(entry.BRL, req.BRL)
}

func sameMoney(left, right *int64) bool {
	if left == nil || right == nil {
		return left == nil && right == nil
	}
	return *left == *right
}

func entryIndex(entries []Entry, id string) int {
	return slices.IndexFunc(entries, func(entry Entry) bool {
		return entry.ID == id
	})
}

func paymentByID(payments []Payment, id uint64) (Payment, bool) {
	index := slices.IndexFunc(payments, func(payment Payment) bool {
		return payment.ID == id
	})
	if index < 0 {
		return Payment{}, false
	}
	return payments[index], true
}

func sumUSD(entries []Entry, paymentID uint64) (int64, error) {
	var total int64
	for _, entry := range entries {
		if entry.PaymentID != paymentID {
			continue
		}
		next, err := addCents(total, entry.USD)
		if err != nil {
			return 0, err
		}
		total = next
	}
	return total, nil
}

func addOptional(sum, delta *int64) (*int64, error) {
	if delta == nil {
		return sum, nil
	}
	base := int64(0)
	if sum != nil {
		base = *sum
	}
	next, err := addCents(base, *delta)
	if err != nil {
		return nil, err
	}
	return new(next), nil
}

func addCents(sum, delta int64) (int64, error) {
	if delta < 0 || sum > math.MaxInt64-delta {
		return 0, ErrInvalidWithdrawal
	}
	return sum + delta, nil
}

func subCents(sum, delta int64) (int64, error) {
	if delta < 0 || delta > sum {
		return 0, ErrInvalidWithdrawal
	}
	return sum - delta, nil
}
