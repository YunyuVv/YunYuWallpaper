-- 0003 · D1 / SQLite。由迁移器在事务中执行，管理员会话和 R2 对象保持原样。

CREATE TABLE categories_v3 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0),
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_visible INTEGER NOT NULL DEFAULT 1 CHECK (is_visible IN (0, 1))
);

CREATE TABLE wallpapers_v3 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    category_id INTEGER NOT NULL REFERENCES categories_v3(id) ON DELETE RESTRICT,
    title TEXT NOT NULL CHECK (length(trim(title)) > 0),
    description TEXT,
    -- 列表占位色采用 #RRGGBB，未提取主色时允许为空。
    dominant_color TEXT CHECK (length(dominant_color) = 7 AND substr(dominant_color, 1, 1) = '#'),
    source_type TEXT NOT NULL CHECK (source_type IN ('ai', 'original', 'bing', 'pexels', 'other')),
    attribution TEXT,
    source_url TEXT,
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'archived')),
    created_at_ms BIGINT NOT NULL,
    updated_at_ms BIGINT NOT NULL,
    published_at_ms BIGINT,
    CHECK (updated_at_ms >= created_at_ms),
    CHECK (status <> 'published' OR published_at_ms IS NOT NULL)
);

CREATE TABLE wallpaper_assets_v3 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    wallpaper_id INTEGER NOT NULL REFERENCES wallpapers_v3(id) ON DELETE CASCADE,
    target TEXT NOT NULL CHECK (target IN ('desktop', 'phone', 'tablet')),
    role TEXT NOT NULL CHECK (role IN ('thumbnail', 'preview', 'image', 'video', 'video_preview', 'video_cover')),
    variant TEXT NOT NULL CHECK (length(trim(variant)) > 0),
    object_key TEXT NOT NULL UNIQUE CHECK (
        length(trim(object_key)) > 0 AND object_key = trim(object_key)
        AND object_key NOT LIKE '/%' AND object_key NOT LIKE '%://%'
        AND object_key NOT LIKE '%?%' AND object_key NOT LIKE '%#%'
    ),
    mime_type TEXT NOT NULL,
    width INTEGER NOT NULL CHECK (width BETWEEN 1 AND 65535 AND width = CAST(width AS INTEGER)),
    height INTEGER NOT NULL CHECK (height BETWEEN 1 AND 65535 AND height = CAST(height AS INTEGER)),
    size_bytes BIGINT NOT NULL CHECK (size_bytes > 0 AND size_bytes = CAST(size_bytes AS BIGINT)),
    -- 写入前由发布端校验完整的小写十六进制摘要，同内容文件可用于不同规格。
    sha256 TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 = lower(trim(sha256))),
    duration_ms BIGINT,
    video_codec TEXT,
    frame_rate REAL,
    created_at_ms BIGINT NOT NULL,
    UNIQUE (wallpaper_id, target, role, variant),
    -- 视频预览同样需要视频元数据。视频封面属于静态资源。
    CHECK (
        (role IN ('video', 'video_preview') AND mime_type IN ('video/mp4', 'video/webm', 'video/quicktime')
          AND duration_ms IS NOT NULL AND duration_ms > 0 AND duration_ms = CAST(duration_ms AS BIGINT)
          AND frame_rate IS NOT NULL AND frame_rate > 0 AND frame_rate = CAST(frame_rate AS REAL)
          AND video_codec IS NOT NULL AND length(trim(video_codec)) > 0)
        OR
        (role IN ('thumbnail', 'preview', 'image', 'video_cover')
          AND mime_type IN ('image/jpeg', 'image/png', 'image/webp', 'image/avif', 'image/heic')
          AND duration_ms IS NULL AND video_codec IS NULL AND frame_rate IS NULL)
    )
);

CREATE TABLE tags_v3 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0)
);

CREATE TABLE wallpaper_tags_v3 (
    wallpaper_id INTEGER NOT NULL REFERENCES wallpapers_v3(id) ON DELETE CASCADE,
    tag_id INTEGER NOT NULL REFERENCES tags_v3(id) ON DELETE CASCADE,
    PRIMARY KEY (wallpaper_id, tag_id)
);

CREATE TABLE collections_v3 (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0),
    description TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_visible INTEGER NOT NULL DEFAULT 0 CHECK (is_visible IN (0, 1))
);

CREATE TABLE collection_wallpapers_v3 (
    collection_id INTEGER NOT NULL REFERENCES collections_v3(id) ON DELETE CASCADE,
    wallpaper_id INTEGER NOT NULL REFERENCES wallpapers_v3(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (collection_id, wallpaper_id)
);

-- 保留旧行的业务标识。通过旧主键找回 slug，再映射新主键，不能假定旧 id 一定等于 slug。
INSERT INTO categories_v3(slug,name,sort_order,is_visible)
SELECT slug,name,sort_order,is_visible FROM categories ORDER BY id;
INSERT INTO tags_v3(slug,name)
SELECT slug,name FROM tags ORDER BY id;
INSERT INTO collections_v3(slug,name,description,sort_order,is_visible)
SELECT slug,name,description,sort_order,is_visible FROM collections ORDER BY id;

-- 缺失关联时让 NOT NULL 约束终止迁移，避免内连接静默漏掉旧记录。
INSERT INTO wallpapers_v3(slug,category_id,title,description,dominant_color,source_type,attribution,
                          source_url,status,created_at_ms,updated_at_ms,published_at_ms)
SELECT w.slug,n.id,w.title,w.description,w.dominant_color,w.source_type,w.attribution,
       w.source_url,w.status,w.created_at_ms,w.updated_at_ms,w.published_at_ms
FROM wallpapers w
LEFT JOIN categories c ON c.id=w.category_id
LEFT JOIN categories_v3 n ON n.slug=c.slug
ORDER BY w.created_at_ms,w.id;

INSERT INTO wallpaper_assets_v3(wallpaper_id,target,role,variant,object_key,mime_type,width,height,
                               size_bytes,sha256,duration_ms,video_codec,frame_rate,created_at_ms)
SELECT n.id,a.target,a.role,a.variant,a.object_key,a.mime_type,a.width,a.height,
       a.size_bytes,a.sha256,a.duration_ms,a.video_codec,a.frame_rate,a.created_at_ms
FROM wallpaper_assets a
LEFT JOIN wallpapers w ON w.id=a.wallpaper_id
LEFT JOIN wallpapers_v3 n ON n.slug=w.slug
ORDER BY n.id,a.target,a.role,a.variant;

INSERT INTO wallpaper_tags_v3(wallpaper_id,tag_id)
SELECT nw.id,nt.id FROM wallpaper_tags r
LEFT JOIN wallpapers w ON w.id=r.wallpaper_id
LEFT JOIN wallpapers_v3 nw ON nw.slug=w.slug
LEFT JOIN tags t ON t.id=r.tag_id
LEFT JOIN tags_v3 nt ON nt.slug=t.slug;

INSERT INTO collection_wallpapers_v3(collection_id,wallpaper_id,sort_order)
SELECT nc.id,nw.id,r.sort_order FROM collection_wallpapers r
LEFT JOIN collections c ON c.id=r.collection_id
LEFT JOIN collections_v3 nc ON nc.slug=c.slug
LEFT JOIN wallpapers w ON w.id=r.wallpaper_id
LEFT JOIN wallpapers_v3 nw ON nw.slug=w.slug;

-- 先移除旧视图与子表，全程保持外键检查。
DROP VIEW catalog_entries;
DROP TABLE collection_wallpapers;
DROP TABLE collections;
DROP TABLE wallpaper_tags;
DROP TABLE tags;
DROP TABLE wallpaper_assets;
DROP TABLE wallpapers;
DROP TABLE categories;

ALTER TABLE categories_v3 RENAME TO categories;
ALTER TABLE wallpapers_v3 RENAME TO wallpapers;
ALTER TABLE wallpaper_assets_v3 RENAME TO wallpaper_assets;
ALTER TABLE tags_v3 RENAME TO tags;
ALTER TABLE wallpaper_tags_v3 RENAME TO wallpaper_tags;
ALTER TABLE collections_v3 RENAME TO collections;
ALTER TABLE collection_wallpapers_v3 RENAME TO collection_wallpapers;

CREATE INDEX wallpapers_feed_idx ON wallpapers(status, published_at_ms DESC, slug DESC);
CREATE INDEX wallpapers_category_idx ON wallpapers(category_id, status, published_at_ms DESC, slug DESC);
CREATE INDEX assets_sha256_idx ON wallpaper_assets(sha256);
CREATE UNIQUE INDEX assets_thumbnail_idx ON wallpaper_assets(wallpaper_id, target)
    WHERE role = 'thumbnail';
CREATE INDEX wallpaper_tags_tag_idx ON wallpaper_tags(tag_id, wallpaper_id);
CREATE INDEX collection_wallpapers_order_idx ON collection_wallpapers(collection_id, sort_order, wallpaper_id);
CREATE INDEX collection_wallpapers_item_idx ON collection_wallpapers(wallpaper_id, collection_id);

CREATE VIEW catalog_entries AS
SELECT w.id AS wallpaper_id, w.slug, w.title, w.category_id, w.dominant_color, w.source_type, w.published_at_ms,
       cover.target, cover.object_key AS thumbnail_key,
       CASE WHEN EXISTS (
           SELECT 1 FROM wallpaper_assets a
           WHERE a.wallpaper_id = w.id AND a.target = cover.target AND a.role = 'image'
       ) THEN 1 ELSE 0 END AS has_image,
       CASE WHEN EXISTS (
           SELECT 1 FROM wallpaper_assets a
           WHERE a.wallpaper_id = w.id AND a.target = cover.target AND a.role = 'video'
       ) THEN 1 ELSE 0 END AS has_video
FROM wallpapers w
JOIN categories c ON c.id = w.category_id AND c.is_visible = 1
JOIN wallpaper_assets cover ON cover.wallpaper_id = w.id AND cover.role = 'thumbnail'
WHERE w.status = 'published'
  AND EXISTS (
      SELECT 1 FROM wallpaper_assets a
      WHERE a.wallpaper_id = w.id AND a.target = cover.target AND a.role IN ('image', 'video')
  );
