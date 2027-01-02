-- 客户端仅接收代码已注册的配置。JSON 以文本保存，两种数据库共用同一套校验和合并逻辑。
CREATE TABLE system_config (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    config_key TEXT NOT NULL UNIQUE,
    config_name TEXT NOT NULL,
    config_group TEXT NOT NULL,
    value_type TEXT NOT NULL CHECK (value_type IN ('boolean','number','string','array','object')),
    default_value TEXT NOT NULL CHECK (default_value::jsonb IS NOT NULL),
    platform_values TEXT NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(platform_values::jsonb)='object'),
    description TEXT NOT NULL DEFAULT '',
    sort_order INTEGER NOT NULL DEFAULT 0,
    version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at_ms BIGINT NOT NULL,
    updated_at_ms BIGINT NOT NULL
);

-- 保留 0005 的原表作升级快照。明确写入两个覆盖值，不随日后默认值的变化而改变。
INSERT INTO system_config (config_key, config_name, config_group, value_type, default_value,
                           platform_values, description, sort_order, created_at_ms, updated_at_ms)
SELECT 'customer_support', '在线客服', '功能开关', 'object', '{"enabled":false}',
       '{"macos":{"enabled":' || CASE macos WHEN 1 THEN 'true' ELSE 'false' END ||
       '},"web":{"enabled":' || CASE web WHEN 1 THEN 'true' ELSE 'false' END || '}}',
       '控制网站和 Mac 的客服入口', 10, floor(extract(epoch FROM now()) * 1000)::bigint, floor(extract(epoch FROM now()) * 1000)::bigint
FROM customer_support WHERE id=1;
