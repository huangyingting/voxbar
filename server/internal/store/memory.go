package store

import (
	"context"
	"strings"
	"sync"
	"time"
)

// Memory is an in-memory Store for tests and local development. Data is
// lost when the process exits.
type Memory struct {
	// Now is the clock (tests set the server's); time.Now when nil.
	Now func() time.Time

	mu        sync.Mutex
	accounts  map[string]Account
	tokens    map[string]refresh
	usage     map[[3]string]Usage // account, period, feature
	feedback  []Feedback
	telemetry map[[2]string]Telemetry // install, period start
	status    ServiceStatus
}

func (m *Memory) now() time.Time {
	if m.Now != nil {
		return m.Now()
	}
	return time.Now()
}

type refresh struct {
	accountID string
	expiresAt time.Time
}

func NewMemory() *Memory {
	return &Memory{
		accounts: map[string]Account{},
		tokens:   map[string]refresh{},
		usage:    map[[3]string]Usage{},
	}
}

func (m *Memory) CreateAccount(_ context.Context, email, passwordHash string) (Account, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, a := range m.accounts {
		if a.Email == email {
			return Account{}, ErrEmailTaken
		}
	}
	a := Account{
		ID:           NewID(),
		Email:        email,
		PasswordHash: passwordHash,
		Plan:         "free",
		CreatedAt:    m.now().UTC(),
	}
	m.accounts[a.ID] = a
	return a, nil
}

func (m *Memory) find(match func(Account) bool) (Account, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, a := range m.accounts {
		if match(a) {
			return a, nil
		}
	}
	return Account{}, ErrNotFound
}

func (m *Memory) AccountByEmail(_ context.Context, email string) (Account, error) {
	return m.find(func(a Account) bool { return a.Email == email })
}

func (m *Memory) AccountByID(_ context.Context, id string) (Account, error) {
	return m.find(func(a Account) bool { return a.ID == id })
}

func (m *Memory) AccountByStripeCustomer(_ context.Context, customerID string) (Account, error) {
	return m.find(func(a Account) bool {
		return customerID != "" && a.StripeCustomerID == customerID
	})
}

func (m *Memory) update(id string, change func(*Account)) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	a, ok := m.accounts[id]
	if !ok {
		return ErrNotFound
	}
	change(&a)
	m.accounts[id] = a
	return nil
}

func (m *Memory) SetStripeCustomer(_ context.Context, accountID, customerID string) error {
	return m.update(accountID, func(a *Account) { a.StripeCustomerID = customerID })
}

func (m *Memory) SetPlan(_ context.Context, accountID, plan string, expiresAt *time.Time) error {
	return m.update(accountID, func(a *Account) {
		a.Plan = plan
		a.PlanExpiresAt = expiresAt
	})
}

func (m *Memory) DeleteAccount(_ context.Context, accountID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.accounts[accountID]; !ok {
		return ErrNotFound
	}
	delete(m.accounts, accountID)
	for h, t := range m.tokens {
		if t.accountID == accountID {
			delete(m.tokens, h)
		}
	}
	for k := range m.usage {
		if k[0] == accountID {
			delete(m.usage, k)
		}
	}
	kept := m.feedback[:0]
	for _, f := range m.feedback {
		if f.AccountID != accountID {
			kept = append(kept, f)
		}
	}
	m.feedback = kept
	return nil
}

func (m *Memory) SaveRefreshToken(_ context.Context, tokenHash, accountID string, expiresAt time.Time) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.tokens[tokenHash] = refresh{accountID: accountID, expiresAt: expiresAt}
	return nil
}

func (m *Memory) ConsumeRefreshToken(_ context.Context, tokenHash string) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	t, ok := m.tokens[tokenHash]
	delete(m.tokens, tokenHash)
	if !ok || m.now().After(t.expiresAt) {
		return "", ErrNotFound
	}
	return t.accountID, nil
}

func (m *Memory) DeleteRefreshTokens(_ context.Context, accountID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for h, t := range m.tokens {
		if t.accountID == accountID {
			delete(m.tokens, h)
		}
	}
	return nil
}

func (m *Memory) AddUsage(_ context.Context, accountID, period, feature string, input, output int64) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	k := [3]string{accountID, period, feature}
	u := m.usage[k]
	u.InputTokens += input
	u.OutputTokens += output
	u.Requests++
	m.usage[k] = u
	return nil
}

func (m *Memory) Usage(_ context.Context, accountID, period string) (Usage, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	total := Usage{ByFeature: map[string]int64{}}
	for k, u := range m.usage {
		if k[0] != accountID || k[1] != period {
			continue
		}
		total.InputTokens += u.InputTokens
		total.OutputTokens += u.OutputTokens
		total.Requests += u.Requests
		total.ByFeature[k[2]] += u.Tokens()
	}
	return total, nil
}

func (m *Memory) AddFeedback(_ context.Context, f Feedback) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if f.CreatedAt.IsZero() {
		f.CreatedAt = m.now().UTC()
	}
	m.feedback = append(m.feedback, f)
	return nil
}

func (m *Memory) ListFeedback(_ context.Context, limit int) ([]Feedback, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []Feedback
	for i := len(m.feedback) - 1; i >= 0 && len(out) < limit; i-- {
		out = append(out, m.feedback[i])
	}
	return out, nil
}

func (m *Memory) FeedbackByRef(_ context.Context, ref string) (Feedback, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	prefix := FeedbackPrefix(ref)
	var found []Feedback
	for _, f := range m.feedback {
		if prefix != "" && strings.HasPrefix(f.ID, prefix) {
			found = append(found, f)
		}
	}
	switch len(found) {
	case 0:
		return Feedback{}, ErrNotFound
	case 1:
		return found[0], nil
	}
	return Feedback{}, ErrAmbiguous
}

func (m *Memory) AccountStats(_ context.Context, period string, since, now time.Time) (AccountStats, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := AccountStats{Plans: map[string]int64{}, Features: map[string]FeatureUse{}}
	for _, a := range m.accounts {
		st.Accounts++
		if !a.CreatedAt.Before(since) {
			st.NewAccounts++
		}
		st.Plans[a.EffectivePlan(now)]++
	}
	active := map[string]bool{}
	for k, u := range m.usage {
		if k[1] != period {
			continue
		}
		active[k[0]] = true
		f := st.Features[k[2]]
		f.Requests += u.Requests
		f.InputTokens += u.InputTokens
		f.OutputTokens += u.OutputTokens
		st.Features[k[2]] = f
	}
	st.Active = int64(len(active))
	return st, nil
}

func (m *Memory) AddTelemetry(_ context.Context, t Telemetry) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.telemetry == nil {
		m.telemetry = map[[2]string]Telemetry{}
	}
	t.ReceivedAt = m.now().UTC()
	m.telemetry[[2]string{t.Install, t.PeriodStart}] = t
	return nil
}

func (m *Memory) TelemetrySince(_ context.Context, since time.Time) ([]Telemetry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []Telemetry
	for _, t := range m.telemetry {
		if !t.ReceivedAt.Before(since) {
			out = append(out, t)
		}
	}
	return out, nil
}

// Ping always answers.
func (m *Memory) Ping(context.Context) error { return nil }

func (m *Memory) Close() {}
