-- What operators tell every app: a notice ("AI notes are slow right now")
-- and the oldest app version VoxBar Cloud still serves. One row, written
-- with `voxbar-server status set`.
CREATE TABLE service_status (
    id              INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    notice_level    TEXT NOT NULL DEFAULT '',
    notice_en       TEXT NOT NULL DEFAULT '',
    notice_zh       TEXT NOT NULL DEFAULT '',
    min_app_version TEXT NOT NULL DEFAULT '',
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
