CREATE TABLE accounts (
    id                 TEXT PRIMARY KEY,
    email              TEXT NOT NULL UNIQUE,
    password_hash      TEXT NOT NULL,
    plan               TEXT NOT NULL DEFAULT 'free',
    stripe_customer_id TEXT UNIQUE,
    plan_expires_at    TIMESTAMPTZ,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE refresh_tokens (
    token_hash TEXT PRIMARY KEY,
    account_id TEXT NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    expires_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX refresh_tokens_account ON refresh_tokens (account_id);

-- Token counts only; request and response text is never stored.
CREATE TABLE usage (
    account_id    TEXT NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
    period        TEXT NOT NULL,
    feature       TEXT NOT NULL,
    requests      BIGINT NOT NULL DEFAULT 0,
    input_tokens  BIGINT NOT NULL DEFAULT 0,
    output_tokens BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY (account_id, period, feature)
);
