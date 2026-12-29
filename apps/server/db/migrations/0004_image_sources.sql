-- 0004 · D1 / PostgreSQL 共用。老母版沿用原键，摘要由服务从私有桶元数据补齐。
ALTER TABLE wallpapers ADD COLUMN original_key TEXT;
ALTER TABLE wallpapers ADD COLUMN original_sha256 TEXT CHECK (length(original_sha256) = 64);
UPDATE wallpapers SET original_key = 'originals/' || slug;
CREATE UNIQUE INDEX wallpapers_original_sha256_idx ON wallpapers(original_sha256);

-- 仅登记已从清单撤下的公开文件，保留私有原件。清理前再次检查当前引用。
CREATE TABLE retired_assets (
    object_key TEXT NOT NULL PRIMARY KEY,
    retired_at_ms BIGINT NOT NULL
);
