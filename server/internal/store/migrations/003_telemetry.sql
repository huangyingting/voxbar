-- Anonymous usage and health statistics, sent only by apps whose users
-- opted in: a random install ID, the app version and platform, and weekly
-- counters. No content, names, emails or account IDs.
CREATE TABLE telemetry (
    install      TEXT NOT NULL,
    period_start DATE NOT NULL,
    received_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    app          TEXT NOT NULL,
    platform     TEXT NOT NULL,
    data         JSONB NOT NULL,
    PRIMARY KEY (install, period_start)
);

CREATE INDEX telemetry_received ON telemetry (received_at DESC);
