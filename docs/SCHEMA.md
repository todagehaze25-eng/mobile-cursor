# SQLite Schema

Database: `/opt/mobile-cursor/data/mobile_cursor.db`

```sql
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;

-- API provider profiles (OpenAI-compat / Anthropic / Gemini / Ollama)
CREATE TABLE api_profiles (
    id              TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    protocol        TEXT NOT NULL CHECK (protocol IN (
                        'openai_compat','anthropic','gemini','ollama','llamacpp'
                    )),
    base_url        TEXT NOT NULL,
    api_key_enc     TEXT,                 -- Fernet ciphertext
    custom_headers  TEXT DEFAULT '{}',    -- JSON object
    models_json     TEXT DEFAULT '[]',    -- cached model list
    is_default      INTEGER DEFAULT 0,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);

-- Global model role assignment
CREATE TABLE model_roles (
    id              INTEGER PRIMARY KEY CHECK (id = 1), -- singleton
    primary_profile_id   TEXT REFERENCES api_profiles(id),
    primary_model        TEXT,
    background_profile_id TEXT REFERENCES api_profiles(id),
    background_model     TEXT,
    updated_at      TEXT NOT NULL
);

-- Chats / workspaces
CREATE TABLE chats (
    id              TEXT PRIMARY KEY,
    title           TEXT NOT NULL DEFAULT 'New Chat',
    status          TEXT NOT NULL DEFAULT 'active'
                    CHECK (status IN ('active','sleeping','tests_ok','error','running')),
    workspace_path  TEXT NOT NULL,
    profile_id      TEXT REFERENCES api_profiles(id),
    model           TEXT,
    git_remote      TEXT,
    git_branch      TEXT,
    tmux_session    TEXT,
    env_json        TEXT DEFAULT '{}',
    last_error      TEXT,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL,
    last_activity   TEXT NOT NULL
);

-- Messages
CREATE TABLE messages (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    role            TEXT NOT NULL CHECK (role IN (
                        'system','user','assistant','tool','thinking'
                    )),
    content         TEXT NOT NULL DEFAULT '',
    thinking        TEXT,                 -- extended thinking block
    tool_calls_json TEXT,                 -- unified tool call list
    tool_call_id    TEXT,
    tokens_in       INTEGER DEFAULT 0,
    tokens_out      INTEGER DEFAULT 0,
    created_at      TEXT NOT NULL,
    sequence        INTEGER NOT NULL
);
CREATE INDEX idx_messages_chat_seq ON messages(chat_id, sequence);

-- Hierarchical compressed context
CREATE TABLE context_summaries (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    summary_md      TEXT NOT NULL,        -- structured "essence + project state"
    covered_until_seq INTEGER NOT NULL,  -- last message sequence included
    files_touched   TEXT DEFAULT '[]',
    decisions       TEXT DEFAULT '[]',
    open_bugs       TEXT DEFAULT '[]',
    test_results    TEXT DEFAULT '[]',
    next_steps      TEXT DEFAULT '[]',
    created_at      TEXT NOT NULL
);
CREATE INDEX idx_summaries_chat ON context_summaries(chat_id, covered_until_seq DESC);

-- MCP server definitions (global catalog)
CREATE TABLE mcp_servers (
    id              TEXT PRIMARY KEY,
    name            TEXT NOT NULL,
    transport       TEXT NOT NULL CHECK (transport IN ('stdio','sse','streamable_http')),
    command         TEXT,                 -- for stdio
    args_json       TEXT DEFAULT '[]',
    env_json        TEXT DEFAULT '{}',
    url             TEXT,                 -- for sse / http
    headers_json    TEXT DEFAULT '{}',
    preset_key      TEXT,                 -- e.g. github, postgres
    enabled_global  INTEGER DEFAULT 1,
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);

-- Per-chat MCP toggles
CREATE TABLE chat_mcp (
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    mcp_server_id   TEXT NOT NULL REFERENCES mcp_servers(id) ON DELETE CASCADE,
    enabled         INTEGER DEFAULT 1,
    PRIMARY KEY (chat_id, mcp_server_id)
);

-- Human-in-the-loop approvals
CREATE TABLE approvals (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    command         TEXT NOT NULL,
    reason          TEXT NOT NULL,
    risk_level      TEXT NOT NULL DEFAULT 'high',
    status          TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending','approved','rejected','expired')),
    created_at      TEXT NOT NULL,
    resolved_at     TEXT
);

-- Agent run tracking (for Live Activity / Dynamic Island)
CREATE TABLE agent_runs (
    id              TEXT PRIMARY KEY,
    chat_id         TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
    status          TEXT NOT NULL DEFAULT 'running'
                    CHECK (status IN ('running','completed','failed','cancelled')),
    started_at      TEXT NOT NULL,
    finished_at     TEXT,
    progress_label  TEXT DEFAULT 'Working…',
    error           TEXT
);

-- App settings / device push tokens
CREATE TABLE settings (
    key             TEXT PRIMARY KEY,
    value           TEXT NOT NULL
);

CREATE TABLE push_devices (
    id              TEXT PRIMARY KEY,
    apns_token      TEXT NOT NULL UNIQUE,
    platform        TEXT DEFAULT 'ios',
    created_at      TEXT NOT NULL,
    updated_at      TEXT NOT NULL
);
```
