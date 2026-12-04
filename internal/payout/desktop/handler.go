package desktop

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"github.com/fascari/payments-manager/internal/payout"
	"github.com/fascari/payments-manager/pkg/boundedio"
)

const (
	Flag       = "--paymentsmanager-json"
	Version    = 2
	maxRequest = 4096
)

func (h Handler) Run(ctx context.Context, input io.Reader) string {
	reply := h.handle(ctx, input)
	data, err := json.Marshal(reply)
	if err != nil {
		return fmt.Sprintf("{\"version\":%d,\"error\":\"state\"}\n", Version)
	}
	return string(data) + "\n"
}

func (h Handler) handle(ctx context.Context, input io.Reader) response {
	var req request
	data, err := boundedio.ReadAll(input, maxRequest)
	if err != nil || json.Unmarshal(data, &req) != nil {
		return response{Version: Version, Error: Invalid}
	}
	if req.Version != Version {
		return response{Version: Version, Error: VersionMismatch}
	}
	source, ok := h.Resolve(req.Provider)
	if !ok {
		return response{Version: Version, Error: UnknownProvider}
	}
	id, result := apply(ctx, source.Service, req)
	reply := h.snapshot(source, result, req.Action == Migrate || req.Action == CommitInstall)
	if result == "" && recordsMonth(req.Action) && reply.MonthlyUnavailable {
		reply.Error = MonthOutcomeUnknown
	}
	reply.PaymentID = id
	return reply
}

func apply(ctx context.Context, service payout.Service, req request) (uint64, Code) {
	switch req.Action {
	case Read:
		return 0, ""
	case Refresh:
		cache := service.RefreshRate(ctx)
		if cache.Failed || cache.Rate == "" {
			return 0, RateUnavailable
		}
		return 0, ""
	case Add, Edit, Remove:
		return applyPayment(service, req)
	case SaveMonth, ResetMonth:
		return 0, applyMonth(service, req)
	case CreateEntry, EditEntry, RemoveEntry:
		return 0, applyEntry(service, req)
	case SettleMonth:
		return 0, applySettlement(service, req)
	case SetReceipt:
		return 0, applyReceipt(service, req)
	case SplitPrior:
		return 0, applyPriorSplit(service, req)
	case Migrate, CommitInstall:
		return 0, applyInstall(service, req)
	default:
		return 0, Invalid
	}
}

func recordsMonth(action Action) bool {
	switch action {
	case SaveMonth, ResetMonth, CreateEntry, EditEntry, RemoveEntry, SettleMonth, SetReceipt, SplitPrior:
		return true
	default:
		return false
	}
}

func applyPayment(service payout.Service, req request) (uint64, Code) {
	if (req.Action == Add) != (req.Payment.ID == 0) {
		return 0, Invalid
	}
	id, err := service.EditPayment(payout.PaymentEdit{
		Before: req.Payment, Name: req.Name, Amount: req.Amount, Remove: req.Action == Remove,
		RequestID: req.RequestID,
	})
	switch {
	case err == nil:
		return id, ""
	case errors.Is(err, payout.ErrInvalidPayment):
		return 0, Invalid
	case errors.Is(err, payout.ErrPaymentChanged):
		return 0, Conflict
	case errors.Is(err, payout.ErrPaymentTracked):
		return 0, paymentTracked
	default:
		return 0, StateUnavailable
	}
}

func applyMonth(service payout.Service, req request) Code {
	if !service.TrackMonthly || req.MonthToken == "" || (req.Action == SaveMonth && req.Withdrawal == nil) {
		return Invalid
	}
	change := payout.MonthlyChange{
		Token:   req.MonthToken,
		Payment: req.Payment,
		Reset:   req.Action == ResetMonth,
	}
	if req.Withdrawal != nil {
		change.Withdrawal = *req.Withdrawal
	}
	return monthCode(service.ChangeMonth(change))
}

func applyEntry(service payout.Service, req request) Code {
	if !service.TrackMonthly || req.MonthToken == "" || req.Entry == nil || req.Entry.ID == "" {
		return Invalid
	}
	entry := *req.Entry
	change := payout.EntryRequest{
		Token:      req.MonthToken,
		ID:         entry.ID,
		PaymentID:  entry.PaymentID,
		Date:       entry.Date,
		USD:        entry.USD,
		BRL:        entry.BRL,
		MissingBRL: entry.MissingBRL,
	}
	var err error
	switch req.Action {
	case CreateEntry:
		err = service.CreateEntry(change)
	case EditEntry:
		err = service.EditEntry(change)
	case RemoveEntry:
		err = service.RemoveEntry(change)
	default:
		return Invalid
	}
	return monthCode(err)
}

func applySettlement(service payout.Service, req request) Code {
	if !service.TrackMonthly || req.MonthToken == "" || req.Payment.ID == 0 || req.Settled == nil {
		return Invalid
	}
	return monthCode(service.SettleMonth(payout.SettleRequest{
		Token:     req.MonthToken,
		PaymentID: req.Payment.ID,
		Settled:   *req.Settled,
	}))
}

func applyReceipt(service payout.Service, req request) Code {
	if !service.TrackMonthly || req.MonthToken == "" || req.Payment.ID == 0 {
		return Invalid
	}
	return monthCode(service.SetReceipt(payout.ReceiptRequest{
		Token: req.MonthToken, PaymentID: req.Payment.ID, Date: req.Date,
	}))
}

func applyPriorSplit(service payout.Service, req request) Code {
	if !service.TrackMonthly || req.MonthToken == "" || req.PriorID == "" || req.Entry == nil {
		return Invalid
	}
	entry := *req.Entry
	return monthCode(service.SplitPrior(payout.SplitRequest{
		Token:   req.MonthToken,
		PriorID: req.PriorID,
		EntryID: entry.ID,
		Date:    entry.Date,
		USD:     entry.USD,
		BRL:     entry.BRL,
	}))
}

func applyInstall(service payout.Service, req request) Code {
	if !service.TrackMonthly {
		return Invalid
	}
	var err error
	switch req.Action {
	case Migrate:
		err = service.BeginInstall()
	case CommitInstall:
		err = service.CommitInstall()
	default:
		return Invalid
	}
	return monthCode(err)
}

func monthCode(err error) Code {
	switch {
	case err == nil:
		return ""
	case errors.Is(err, payout.ErrInvalidWithdrawal):
		return InvalidWithdrawal
	case errors.Is(err, payout.ErrMonthChanged), errors.Is(err, payout.ErrPaymentChanged):
		return MonthConflict
	case errors.Is(err, payout.ErrWithdrawalLimit):
		return WithdrawalLimit
	case errors.Is(err, payout.ErrWithdrawalSettled):
		return WithdrawalSettled
	case errors.Is(err, payout.ErrReceiptRequired):
		return ReceiptRequired
	case errors.Is(err, payout.ErrReceiptDate):
		return ReceiptDate
	case errors.Is(err, payout.ErrEntryConflict):
		return EntryConflict
	case errors.Is(err, payout.ErrEntryNotFound):
		return EntryNotFound
	case errors.Is(err, payout.ErrMonthlyInstalling):
		return InstallInProgress
	default:
		return StateUnavailable
	}
}

func (h Handler) snapshot(source Provider, result Code, storedOnly bool) response {
	cache := source.Service.Store.ReadRate()
	reply := response{
		Version: Version, Error: result, Name: source.Name, Currency: source.Currency,
		Language: h.Language, Market: h.Market, Rate: cache.Rate, Checked: cache.Checked,
		Stale: cache.Stale(h.Now()),
	}
	if result == paymentTracked {
		reply.Error, reply.PaymentTracked = Conflict, true
	}
	if source.Service.TrackMonthly {
		return fillMonthly(reply, source, storedOnly)
	}
	list, err := source.Service.Store.ReadPayments()
	if err != nil {
		if reply.Error == "" {
			reply.Error = StateUnavailable
		}
		return reply
	}
	reply.Payments = list.Entries
	return reply
}

func fillMonthly(reply response, source Provider, storedOnly bool) response {
	var snapshot payout.MonthlySnapshot
	var err error
	if storedOnly {
		snapshot, err = source.Service.ViewMonth()
	} else {
		snapshot, err = source.Service.MonthlySnapshot()
	}
	if err != nil {
		reply.MonthlyUnavailable = true
		if payments, ok := payout.UnavailablePayments(err); ok {
			reply.Payments = payments
			return reply
		}
		if reply.Error == "" {
			reply.Error = StateUnavailable
		}
		return reply
	}
	reply.Payments = snapshot.Payments
	summary := monthlySummary{Month: snapshot.Month}
	rate := source.Service.Store.ReadRate().Rate
	if estimate, estimateErr := snapshot.Estimate(rate); estimateErr == nil && len(snapshot.Payments) > 0 {
		summary.Estimate = new(estimate)
	}
	reply.Monthly = new(summary)
	reply.History = snapshot.History
	return reply
}
