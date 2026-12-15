package store

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/*.sql
var migrations embed.FS

// Postgres is the production Store.
type Postgres struct {
	pool *pgxpool.Pool
}

// OpenPostgres connects and applies pending migrations.
func OpenPostgres(ctx context.Context, url string) (*Postgres, error) {
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		return nil, err
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, err
	}
	p := &Postgres{pool: pool}
	if err := p.migrate(ctx); err != nil {
		pool.Close()
		return nil, err
	}
	return p, nil
}

// migrate runs every migrations/NNN_*.sql not yet applied, in order.
func (p *Postgres) migrate(ctx context.Context) error {
	if _, err := p.pool.Exec(ctx,
		`CREATE TABLE IF NOT EXISTS schema_migrations (version INT PRIMARY KEY)`); err != nil {
		return err
	}
	entries, err := migrations.ReadDir("migrations")
	if err != nil {
		return err
	}
	sort.Slice(entries, func(i, j int) bool { return entries[i].Name() < entries[j].Name() })
	for _, e := range entries {
		prefix, _, _ := strings.Cut(e.Name(), "_")
		version, err := strconv.Atoi(prefix)
		if err != nil {
			return fmt.Errorf("migration %s: bad version", e.Name())
		}
		var applied bool
		if err := p.pool.QueryRow(ctx,
			`SELECT EXISTS (SELECT 1 FROM schema_migrations WHERE version = $1)`,
			version).Scan(&applied); err != nil {
			return err
		}
		if applied {
			continue
		}
		sql, err := migrations.ReadFile("migrations/" + e.Name())
		if err != nil {
			return err
		}
		err = pgx.BeginFunc(ctx, p.pool, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, string(sql)); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, `INSERT INTO schema_migrations (version) VALUES ($1)`, version)
			return err
		})
		if err != nil {
			return fmt.Errorf("migration %s: %w", e.Name(), err)
		}
	}
	return nil
}

const accountColumns = `id, email, password_hash, plan, COALESCE(stripe_customer_id, ''), plan_expires_at, created_at`

func scanAccount(row pgx.Row) (Account, error) {
	var a Account
	err := row.Scan(&a.ID, &a.Email, &a.PasswordHash, &a.Plan, &a.StripeCustomerID,
		&a.PlanExpiresAt, &a.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return Account{}, ErrNotFound
	}
	return a, err
}

func (p *Postgres) CreateAccount(ctx context.Context, email, passwordHash string) (Account, error) {
	a, err := scanAccount(p.pool.QueryRow(ctx,
		`INSERT INTO accounts (id, email, password_hash) VALUES ($1, $2, $3)
		 RETURNING `+accountColumns, NewID(), email, passwordHash))
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23505" {
		return Account{}, ErrEmailTaken
	}
	return a, err
}

func (p *Postgres) AccountByEmail(ctx context.Context, email string) (Account, error) {
	return scanAccount(p.pool.QueryRow(ctx,
		`SELECT `+accountColumns+` FROM accounts WHERE email = $1`, email))
}

func (p *Postgres) AccountByID(ctx context.Context, id string) (Account, error) {
	return scanAccount(p.pool.QueryRow(ctx,
		`SELECT `+accountColumns+` FROM accounts WHERE id = $1`, id))
}

func (p *Postgres) AccountByStripeCustomer(ctx context.Context, customerID string) (Account, error) {
	return scanAccount(p.pool.QueryRow(ctx,
		`SELECT `+accountColumns+` FROM accounts WHERE stripe_customer_id = $1`, customerID))
}

func (p *Postgres) exec(ctx context.Context, sql string, args ...any) error {
	tag, err := p.pool.Exec(ctx, sql, args...)
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

func (p *Postgres) SetStripeCustomer(ctx context.Context, accountID, customerID string) error {
	return p.exec(ctx, `UPDATE accounts SET stripe_customer_id = $2 WHERE id = $1`,
		accountID, customerID)
}

func (p *Postgres) SetPlan(ctx context.Context, accountID, plan string, expiresAt *time.Time) error {
	return p.exec(ctx, `UPDATE accounts SET plan = $2, plan_expires_at = $3 WHERE id = $1`,
		accountID, plan, expiresAt)
}

func (p *Postgres) DeleteAccount(ctx context.Context, accountID string) error {
	// Tokens and usage go with it (ON DELETE CASCADE).
	return p.exec(ctx, `DELETE FROM accounts WHERE id = $1`, accountID)
}

func (p *Postgres) SaveRefreshToken(ctx context.Context, tokenHash, accountID string, expiresAt time.Time) error {
	_, err := p.pool.Exec(ctx,
		`INSERT INTO refresh_tokens (token_hash, account_id, expires_at) VALUES ($1, $2, $3)`,
		tokenHash, accountID, expiresAt)
	return err
}

func (p *Postgres) ConsumeRefreshToken(ctx context.Context, tokenHash string) (string, error) {
	var accountID string
	var expiresAt time.Time
	err := p.pool.QueryRow(ctx,
		`DELETE FROM refresh_tokens WHERE token_hash = $1 RETURNING account_id, expires_at`,
		tokenHash).Scan(&accountID, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && time.Now().After(expiresAt)) {
		return "", ErrNotFound
	}
	return accountID, err
}

func (p *Postgres) DeleteRefreshTokens(ctx context.Context, accountID string) error {
	_, err := p.pool.Exec(ctx, `DELETE FROM refresh_tokens WHERE account_id = $1`, accountID)
	return err
}

func (p *Postgres) AddUsage(ctx context.Context, accountID, period, feature string, input, output int64) error {
	_, err := p.pool.Exec(ctx,
		`INSERT INTO usage (account_id, period, feature, requests, input_tokens, output_tokens)
		 VALUES ($1, $2, $3, 1, $4, $5)
		 ON CONFLICT (account_id, period, feature) DO UPDATE SET
		   requests = usage.requests + 1,
		   input_tokens = usage.input_tokens + EXCLUDED.input_tokens,
		   output_tokens = usage.output_tokens + EXCLUDED.output_tokens`,
		accountID, period, feature, input, output)
	return err
}

func (p *Postgres) Usage(ctx context.Context, accountID, period string) (Usage, error) {
	rows, err := p.pool.Query(ctx,
		`SELECT feature, requests, input_tokens, output_tokens FROM usage
		 WHERE account_id = $1 AND period = $2`, accountID, period)
	if err != nil {
		return Usage{}, err
	}
	defer rows.Close()
	total := Usage{ByFeature: map[string]int64{}}
	for rows.Next() {
		var feature string
		var requests, input, output int64
		if err := rows.Scan(&feature, &requests, &input, &output); err != nil {
			return Usage{}, err
		}
		total.Requests += requests
		total.InputTokens += input
		total.OutputTokens += output
		total.ByFeature[feature] += input + output
	}
	return total, rows.Err()
}

func (p *Postgres) AddFeedback(ctx context.Context, f Feedback) error {
	var account any
	if f.AccountID != "" {
		account = f.AccountID
	}
	_, err := p.pool.Exec(ctx,
		`INSERT INTO feedback (id, account_id, client, contact, message, report)
		 VALUES ($1, $2, $3, $4, $5, $6)`,
		f.ID, account, f.Client, f.Contact, f.Message, f.Report)
	return err
}

func (p *Postgres) ListFeedback(ctx context.Context, limit int) ([]Feedback, error) {
	rows, err := p.pool.Query(ctx,
		`SELECT id, COALESCE(account_id, ''), client, contact, message, report, created_at
		 FROM feedback ORDER BY created_at DESC LIMIT $1`, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Feedback
	for rows.Next() {
		var f Feedback
		if err := rows.Scan(&f.ID, &f.AccountID, &f.Client, &f.Contact, &f.Message, &f.Report, &f.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

func (p *Postgres) FeedbackByRef(ctx context.Context, ref string) (Feedback, error) {
	prefix := FeedbackPrefix(ref)
	if prefix == "" {
		return Feedback{}, ErrNotFound
	}
	rows, err := p.pool.Query(ctx,
		`SELECT id, COALESCE(account_id, ''), client, contact, message, report, created_at
		 FROM feedback WHERE id LIKE $1 || '%' LIMIT 2`, prefix)
	if err != nil {
		return Feedback{}, err
	}
	defer rows.Close()
	var found []Feedback
	for rows.Next() {
		var f Feedback
		if err := rows.Scan(&f.ID, &f.AccountID, &f.Client, &f.Contact, &f.Message, &f.Report, &f.CreatedAt); err != nil {
			return Feedback{}, err
		}
		found = append(found, f)
	}
	if err := rows.Err(); err != nil {
		return Feedback{}, err
	}
	switch len(found) {
	case 0:
		return Feedback{}, ErrNotFound
	case 1:
		return found[0], nil
	}
	return Feedback{}, ErrAmbiguous
}

func (p *Postgres) AccountStats(ctx context.Context, period string, since, now time.Time) (AccountStats, error) {
	st := AccountStats{Plans: map[string]int64{}, Features: map[string]FeatureUse{}}
	if err := p.pool.QueryRow(ctx,
		`SELECT count(*), count(*) FILTER (WHERE created_at >= $1) FROM accounts`, since,
	).Scan(&st.Accounts, &st.NewAccounts); err != nil {
		return st, err
	}
	rows, err := p.pool.Query(ctx,
		`SELECT CASE WHEN plan <> 'free' AND plan_expires_at IS NOT NULL AND plan_expires_at < $1
		             THEN 'free' ELSE plan END AS effective, count(*)
		 FROM accounts GROUP BY effective`, now)
	if err != nil {
		return st, err
	}
	for rows.Next() {
		var plan string
		var n int64
		if err := rows.Scan(&plan, &n); err != nil {
			rows.Close()
			return st, err
		}
		st.Plans[plan] = n
	}
	rows.Close()
	if err := p.pool.QueryRow(ctx,
		`SELECT count(DISTINCT account_id) FROM usage WHERE period = $1`, period,
	).Scan(&st.Active); err != nil {
		return st, err
	}
	rows, err = p.pool.Query(ctx,
		`SELECT feature, sum(requests), sum(input_tokens), sum(output_tokens)
		 FROM usage WHERE period = $1 GROUP BY feature`, period)
	if err != nil {
		return st, err
	}
	defer rows.Close()
	for rows.Next() {
		var feature string
		var f FeatureUse
		if err := rows.Scan(&feature, &f.Requests, &f.InputTokens, &f.OutputTokens); err != nil {
			return st, err
		}
		st.Features[feature] = f
	}
	return st, rows.Err()
}

func (p *Postgres) AddTelemetry(ctx context.Context, t Telemetry) error {
	data, err := json.Marshal(t)
	if err != nil {
		return err
	}
	_, err = p.pool.Exec(ctx,
		`INSERT INTO telemetry (install, period_start, app, platform, data)
		 VALUES ($1, $2, $3, $4, $5)
		 ON CONFLICT (install, period_start) DO UPDATE
		 SET received_at = now(), app = $3, platform = $4, data = $5`,
		t.Install, t.PeriodStart, t.App, t.Platform, data)
	return err
}

func (p *Postgres) TelemetrySince(ctx context.Context, since time.Time) ([]Telemetry, error) {
	rows, err := p.pool.Query(ctx,
		`SELECT data, received_at FROM telemetry WHERE received_at >= $1`, since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Telemetry
	for rows.Next() {
		var data []byte
		var t Telemetry
		var at time.Time
		if err := rows.Scan(&data, &at); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(data, &t); err != nil {
			return nil, err
		}
		t.ReceivedAt = at
		out = append(out, t)
	}
	return out, rows.Err()
}

// Ping checks the database answers.
func (p *Postgres) Ping(ctx context.Context) error { return p.pool.Ping(ctx) }

func (p *Postgres) Close() { p.pool.Close() }
