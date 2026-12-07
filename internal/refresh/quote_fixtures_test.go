package refresh

import (
	"time"

	"github.com/fascari/payments-manager/internal/quote"
)

func rate(source quote.Source, at time.Time) quote.Quote {
	return quote.Quote{
		Source:    source,
		Price:     5.7351,
		ChangePct: -1.62,
		High:      5.83,
		Low:       5.61,
		Time:      at,
	}
}
