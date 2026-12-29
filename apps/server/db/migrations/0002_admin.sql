-- 单管理员只保留一个会话和一个限速窗口，数据库中不保存密码或明文 Cookie。
CREATE TABLE admin_access (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    session_hash TEXT,
    expires_ms BIGINT NOT NULL DEFAULT 0,
    window_ms BIGINT NOT NULL DEFAULT 0,
    attempts INTEGER NOT NULL DEFAULT 0
);
INSERT INTO admin_access(id) VALUES(1);
