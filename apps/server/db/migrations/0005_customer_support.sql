-- 客服开关与图库、登录会话独立。两个平台各自更新，首次部署默认展示。
CREATE TABLE customer_support (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    web INTEGER NOT NULL CHECK (web IN (0, 1)),
    macos INTEGER NOT NULL CHECK (macos IN (0, 1))
);
INSERT INTO customer_support (id, web, macos) VALUES (1, 1, 1);
