-- 0003 · PostgreSQL。用 psql -1 -v ON_ERROR_STOP=1 执行，保留原表权限、数据和业务唯一键。
LOCK TABLE categories, wallpapers, wallpaper_assets, tags, wallpaper_tags, collections, collection_wallpapers
    IN ACCESS EXCLUSIVE MODE;
DROP VIEW catalog_entries;

-- 先为已有行分配自增键，旧字符串主键仍用于定位关联。
ALTER TABLE categories ADD COLUMN numeric_id BIGINT GENERATED ALWAYS AS IDENTITY;
ALTER TABLE wallpapers ADD COLUMN numeric_id BIGINT GENERATED ALWAYS AS IDENTITY;
ALTER TABLE wallpaper_assets ADD COLUMN numeric_id BIGINT GENERATED ALWAYS AS IDENTITY;
ALTER TABLE tags ADD COLUMN numeric_id BIGINT GENERATED ALWAYS AS IDENTITY;
ALTER TABLE collections ADD COLUMN numeric_id BIGINT GENERATED ALWAYS AS IDENTITY;

-- 新旧列分开写，避免原字符串恰好是数字时与正在转换的另一条记录发生唯一键冲突。
ALTER TABLE wallpapers ADD COLUMN new_category_id BIGINT;
UPDATE wallpapers r SET new_category_id=p.numeric_id FROM categories p WHERE p.id=r.category_id;
ALTER TABLE wallpapers ALTER COLUMN new_category_id SET NOT NULL;
ALTER TABLE wallpapers DROP COLUMN category_id;
ALTER TABLE wallpapers RENAME COLUMN new_category_id TO category_id;
ALTER TABLE wallpaper_assets ADD COLUMN new_wallpaper_id BIGINT;
UPDATE wallpaper_assets r SET new_wallpaper_id=p.numeric_id FROM wallpapers p WHERE p.id=r.wallpaper_id;
ALTER TABLE wallpaper_assets ALTER COLUMN new_wallpaper_id SET NOT NULL;
ALTER TABLE wallpaper_assets DROP COLUMN wallpaper_id;
ALTER TABLE wallpaper_assets RENAME COLUMN new_wallpaper_id TO wallpaper_id;
ALTER TABLE wallpaper_tags ADD COLUMN new_wallpaper_id BIGINT;
UPDATE wallpaper_tags r SET new_wallpaper_id=p.numeric_id FROM wallpapers p WHERE p.id=r.wallpaper_id;
ALTER TABLE wallpaper_tags ALTER COLUMN new_wallpaper_id SET NOT NULL;
ALTER TABLE wallpaper_tags DROP COLUMN wallpaper_id;
ALTER TABLE wallpaper_tags RENAME COLUMN new_wallpaper_id TO wallpaper_id;
ALTER TABLE wallpaper_tags ADD COLUMN new_tag_id BIGINT;
UPDATE wallpaper_tags r SET new_tag_id=p.numeric_id FROM tags p WHERE p.id=r.tag_id;
ALTER TABLE wallpaper_tags ALTER COLUMN new_tag_id SET NOT NULL;
ALTER TABLE wallpaper_tags DROP COLUMN tag_id;
ALTER TABLE wallpaper_tags RENAME COLUMN new_tag_id TO tag_id;
ALTER TABLE collection_wallpapers ADD COLUMN new_collection_id BIGINT;
UPDATE collection_wallpapers r SET new_collection_id=p.numeric_id FROM collections p WHERE p.id=r.collection_id;
ALTER TABLE collection_wallpapers ALTER COLUMN new_collection_id SET NOT NULL;
ALTER TABLE collection_wallpapers DROP COLUMN collection_id;
ALTER TABLE collection_wallpapers RENAME COLUMN new_collection_id TO collection_id;
ALTER TABLE collection_wallpapers ADD COLUMN new_wallpaper_id BIGINT;
UPDATE collection_wallpapers r SET new_wallpaper_id=p.numeric_id FROM wallpapers p WHERE p.id=r.wallpaper_id;
ALTER TABLE collection_wallpapers ALTER COLUMN new_wallpaper_id SET NOT NULL;
ALTER TABLE collection_wallpapers DROP COLUMN wallpaper_id;
ALTER TABLE collection_wallpapers RENAME COLUMN new_wallpaper_id TO wallpaper_id;

-- 发布排序继续用 slug 保证已有游标有效。
DROP INDEX wallpapers_feed_idx;
ALTER TABLE categories DROP COLUMN id;
ALTER TABLE categories RENAME COLUMN numeric_id TO id;
ALTER TABLE categories ADD PRIMARY KEY (id);
ALTER TABLE wallpapers DROP COLUMN id;
ALTER TABLE wallpapers RENAME COLUMN numeric_id TO id;
ALTER TABLE wallpapers ADD PRIMARY KEY (id);
ALTER TABLE wallpaper_assets DROP COLUMN id;
ALTER TABLE wallpaper_assets RENAME COLUMN numeric_id TO id;
ALTER TABLE wallpaper_assets ADD PRIMARY KEY (id);
ALTER TABLE tags DROP COLUMN id;
ALTER TABLE tags RENAME COLUMN numeric_id TO id;
ALTER TABLE tags ADD PRIMARY KEY (id);
ALTER TABLE collections DROP COLUMN id;
ALTER TABLE collections RENAME COLUMN numeric_id TO id;
ALTER TABLE collections ADD PRIMARY KEY (id);

ALTER TABLE wallpapers ADD FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE RESTRICT;
ALTER TABLE wallpaper_assets ADD FOREIGN KEY (wallpaper_id) REFERENCES wallpapers(id) ON DELETE CASCADE;
ALTER TABLE wallpaper_tags ADD FOREIGN KEY (wallpaper_id) REFERENCES wallpapers(id) ON DELETE CASCADE;
ALTER TABLE wallpaper_tags ADD FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE;
ALTER TABLE collection_wallpapers ADD FOREIGN KEY (collection_id) REFERENCES collections(id) ON DELETE CASCADE;
ALTER TABLE collection_wallpapers ADD FOREIGN KEY (wallpaper_id) REFERENCES wallpapers(id) ON DELETE CASCADE;

-- 恢复旧外键列上原有的联合约束及索引。资源摘要索引未受影响。
ALTER TABLE wallpaper_assets ADD UNIQUE (wallpaper_id, target, role, variant);
ALTER TABLE wallpaper_tags ADD PRIMARY KEY (wallpaper_id, tag_id);
ALTER TABLE collection_wallpapers ADD PRIMARY KEY (collection_id, wallpaper_id);
CREATE INDEX wallpapers_feed_idx ON wallpapers(status, published_at_ms DESC, slug DESC);
CREATE INDEX wallpapers_category_idx ON wallpapers(category_id, status, published_at_ms DESC, slug DESC);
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
