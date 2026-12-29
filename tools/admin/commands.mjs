import { mutation } from "../../apps/server/src/lib/admin.ts";
import { need } from "./client.mjs";

/** 将逗号列表解析为去重后的 slug，避免空项导致误操作。 */
export function ids(raw) {
  if (raw === undefined) return [];
  const values = raw.split(",").map(v => v.trim());
  if (values.some(v => !/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(v) || v.length > 80)) throw new Error("标识须为小写英文、数字或连字符");
  return [...new Set(values)];
}

/** 检查分类和关联是否存在。整理操作只追加，不移除已有标签和专题。 */
export function links(data, options) {
  const tags = ids(options.tags);
  const collections = ids(options.collection);
  for (const [kind, values] of [["categories", options.category === undefined ? [] : [options.category]], ["tags", tags], ["collections", collections]]) {
    for (const id of values) if (!data[kind].some(group => group.id === id)) throw new Error(`分组不存在 ${kind}/${id}`);
  }
  return { tags, collections };
}

/** 预演和提交都校验服务端命令结构，危险操作必须明确指定相同目标。 */
export function validate(payload, options, destructive = false) {
  const result = mutation.safeParse(payload);
  if (!result.success) throw new Error("参数无效 " + result.error.issues[0].path.join("."));
  const id = payload.id ?? payload.item?.slug;
  if (options.apply && destructive && options.confirm !== id) throw new Error("该操作需要 --confirm " + id);
  return result.data;
}

/** 分组操作保留未指定字段，区分新建与覆盖，写入后回读分组。 */
export async function groupCommand(client, kind, action, id, options) {
  const data = await client.list();
  if (action === "list") return data[kind];
  need(data, "group:write");
  const old = data[kind].find(group => group.id === id);
  if (action === "create" && old) throw new Error("分组已存在");
  if (action !== "create" && !old) throw new Error("找不到分组");
  if (action === "delete") {
    need(data, "wallpaper:delete");
    if (old.used) throw new Error("分组仍有关联作品");
  }
  if (options.visible !== undefined && !["true", "false"].includes(options.visible)) throw new Error("--visible 只能为 true 或 false");
  const command = validate(action === "delete" ? { action: "removeGroup", kind, id } : {
    action: "saveGroup", kind, id, createOnly: action === "create", name: options.name ?? old?.name,
    visible: options.visible === undefined ? old?.is_visible !== 0 : options.visible === "true",
    order: options.order === undefined ? old?.sort_order ?? 0 : Number(options.order),
    description: options.description ?? old?.description ?? undefined,
  }, options, action !== "create");
  if (!options.apply) return command;
  await client.command(command);
  const saved = (await client.list())[kind].find(group => group.id === id);
  if (action === "delete" ? saved : !saved || saved.name !== command.name) throw new Error("分组回查结果不一致，请核对后台");
  return saved ?? { id, deleted: true };
}

/** 读取当前版本后构造单件写命令，编辑保留关系，整理使用增量接口。 */
export async function wallpaperCommand(client, action, id, options) {
  const data = await client.find(id);
  const work = data.items[0];
  if (action === "show") return work;
  const version = { db_id: work.db_id, updated_at_ms: work.updated_at_ms };
  let payload;
  if (action === "delete") {
    need(data, "wallpaper:delete");
    if (work.status === "published" || work.assets.some(a => a.role.startsWith("video"))) throw new Error("仅能删除未发布的静态作品");
    payload = { action, id, ...version };
  } else if (action === "publish" || action === "archive") {
    need(data, "wallpaper:publish");
    const status = action === "publish" ? "published" : "archived";
    if ((work.status === "published") === (status === "published")) throw new Error("当前状态不适用此操作");
    if (status === "published" && !data.categories.find(c => c.id === work.category)?.is_visible) throw new Error("分类未显示");
    payload = { action: "changeStatus", id, status, version };
  } else {
    need(data, "wallpaper:write");
    if (work.status === "published") need(data, "wallpaper:publish");
    const refs = links(data, options);
    if (action === "organize") {
      if (!options.category && !refs.tags.length && !refs.collections.length) throw new Error("请指定分类、标签或专题");
      payload = { action, id, ...version, ...refs, category: options.category };
    } else {
      if (options.title === undefined && options.description === undefined && !options.source) throw new Error("请指定标题、描述或来源");
      payload = { action, id, version, title: options.title ?? work.title, status: work.status,
        category: work.category, tags: work.tags, collections: work.collections, source_type: options.source ?? work.source_type,
        description: options.description ?? work.description ?? undefined, attribution: work.attribution ?? undefined,
        source_url: work.source_url ?? undefined };
    }
  }
  const command = validate(payload, options, action === "delete");
  if (!options.apply) return command;
  await client.command(command);
  const saved = (await client.list({ id })).items[0];
  if (action === "delete" ? saved : !saved || (command.status && saved.status !== command.status))
    throw new Error("作品回查结果不一致，请核对后台");
  return saved ?? { id, deleted: true };
}
