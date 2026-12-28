-- 0001 · 壁纸内容库 V1（2026-12-28）。首次应用后保留此文件，后续变更新增编号迁移。
-- 面向 Cloudflare D1 与 PostgreSQL 的共用 SQL，事务由各自的迁移执行器管理。
-- ID 由应用分配。时间为 UTC 毫秒，跨端文件大小单位为字节。

-- 一个作品只归入一个主分类。隐藏分类时一并撤下其公开内容。
CREATE TABLE categories (
    id TEXT NOT NULL PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0),
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_visible INTEGER NOT NULL DEFAULT 1 CHECK (is_visible IN (0, 1))
);

-- 作品与文件分离，同一幅图的多个比例和动态版本共享作品 ID。
CREATE TABLE wallpapers (
    id TEXT NOT NULL PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    category_id TEXT NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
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

-- 最新列表和分类列表分别按发布时间、稳定 ID 倒序翻页。
CREATE INDEX wallpapers_feed_idx ON wallpapers(status, published_at_ms DESC, id DESC);
CREATE INDEX wallpapers_category_idx ON wallpapers(category_id, status, published_at_ms DESC, id DESC);

-- 仅登记已上传并核验的对象。role 表示用途，variant 允许同一用途有多种规格和编码。
CREATE TABLE wallpaper_assets (
    id TEXT NOT NULL PRIMARY KEY,
    wallpaper_id TEXT NOT NULL REFERENCES wallpapers(id) ON DELETE CASCADE,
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

-- 摘要用于查重，不限制跨作品使用相同内容。
CREATE INDEX assets_sha256_idx ON wallpaper_assets(sha256);

-- 每件作品在一个目标设备上最多有一张列表缩略图，与视频封面独立。
CREATE UNIQUE INDEX assets_thumbnail_idx ON wallpaper_assets(wallpaper_id, target)
    WHERE role = 'thumbnail';

-- 标签用于跨分类筛选，避免在作品上保存逗号分隔的字符串。
CREATE TABLE tags (
    id TEXT NOT NULL PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0)
);

-- 主键支持按作品读标签，反向索引支持按标签选作品。
CREATE TABLE wallpaper_tags (
    wallpaper_id TEXT NOT NULL REFERENCES wallpapers(id) ON DELETE CASCADE,
    tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
    PRIMARY KEY (wallpaper_id, tag_id)
);
CREATE INDEX wallpaper_tags_tag_idx ON wallpaper_tags(tag_id, wallpaper_id);

-- 运营专题独立于分类，精选也可以作为专题维护。
CREATE TABLE collections (
    id TEXT NOT NULL PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE CHECK (length(trim(slug)) > 0 AND slug = lower(trim(slug))),
    name TEXT NOT NULL CHECK (length(trim(name)) > 0),
    description TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_visible INTEGER NOT NULL DEFAULT 0 CHECK (is_visible IN (0, 1))
);

-- 同一作品可以在不同专题中拥有不同排序，相同顺序按作品 ID 稳定排列。
CREATE TABLE collection_wallpapers (
    collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    wallpaper_id TEXT NOT NULL REFERENCES wallpapers(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (collection_id, wallpaper_id)
);
CREATE INDEX collection_wallpapers_order_idx ON collection_wallpapers(collection_id, sort_order, wallpaper_id);
CREATE INDEX collection_wallpapers_item_idx ON collection_wallpapers(wallpaper_id, collection_id);

-- 每个作品在一个目标设备上最多返回一行。预览和视频封面不计入正式成品。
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
