-- Problem reports users send from the app: their words and, if they choose,
-- the sanitized diagnostic report (no notes, transcripts or audio). They go
-- with the account.
CREATE TABLE feedback (
    id         TEXT PRIMARY KEY,
    account_id TEXT REFERENCES accounts (id) ON DELETE CASCADE,
    client     TEXT NOT NULL DEFAULT '',
    contact    TEXT NOT NULL DEFAULT '',
    message    TEXT NOT NULL,
    report     TEXT NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX feedback_created ON feedback (created_at DESC);
