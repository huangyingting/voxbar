package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// ServiceStatus is what operators tell every app: a notice in English and
// Chinese ("info" or "warning"), and the oldest app version VoxBar Cloud
// still serves. The zero value says nothing.
type ServiceStatus struct {
	NoticeLevel   string
	NoticeEN      string
	NoticeZH      string
	MinAppVersion string
	UpdatedAt     time.Time
}

func (m *Memory) ServiceStatus(context.Context) (ServiceStatus, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.status, nil
}

func (m *Memory) SetServiceStatus(_ context.Context, s ServiceStatus) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	s.UpdatedAt = m.now()
	m.status = s
	return nil
}

func (p *Postgres) ServiceStatus(ctx context.Context) (ServiceStatus, error) {
	var s ServiceStatus
	err := p.pool.QueryRow(ctx, `
		SELECT notice_level, notice_en, notice_zh, min_app_version, updated_at
		FROM service_status WHERE id = 1`).
		Scan(&s.NoticeLevel, &s.NoticeEN, &s.NoticeZH, &s.MinAppVersion, &s.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return ServiceStatus{}, nil
	}
	return s, err
}

func (p *Postgres) SetServiceStatus(ctx context.Context, s ServiceStatus) error {
	_, err := p.pool.Exec(ctx, `
		INSERT INTO service_status (id, notice_level, notice_en, notice_zh, min_app_version, updated_at)
		VALUES (1, $1, $2, $3, $4, now())
		ON CONFLICT (id) DO UPDATE SET
			notice_level = EXCLUDED.notice_level,
			notice_en = EXCLUDED.notice_en,
			notice_zh = EXCLUDED.notice_zh,
			min_app_version = EXCLUDED.min_app_version,
			updated_at = EXCLUDED.updated_at`,
		s.NoticeLevel, s.NoticeEN, s.NoticeZH, s.MinAppVersion)
	return err
}
