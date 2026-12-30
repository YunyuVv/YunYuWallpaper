import { parseArgs } from "node:util";
import { adminClient } from "./client.mjs";
import { groupCommand, ids, wallpaperCommand } from "./commands.mjs";
import { inputs, uploadImage } from "./upload.mjs";

const help = `yunyu-wallpaper-admin · 云屿壁纸后台
pnpm admin stats
pnpm admin wallpaper list [--q 关键词] [--status draft|published|archived] [--category ID] [--type image|video] [--target desktop|phone|tablet] [--page 页码]
pnpm admin wallpaper show ID
pnpm admin wallpaper upload 图片或目录 --category ID [--title 标题] [--slug ID] [--source ai|original|bing|pexels|other] [--target desktop|phone|tablet] [--tags ID,ID] [--collection ID,ID] [--status draft|published]
pnpm admin wallpaper add-target ID 图片 --target desktop|phone|tablet
pnpm admin wallpaper replace ID 图片 --confirm ID
pnpm admin wallpaper edit ID [--title 标题] [--description 描述] [--source 来源]
pnpm admin wallpaper organize ID[,ID] [--category ID] [--tags ID,ID] [--collection ID,ID]
pnpm admin wallpaper publish|archive ID[,ID]
pnpm admin wallpaper delete ID --confirm ID
pnpm admin category|tag|collection list
pnpm admin category|tag|collection create|edit ID [--name 名称] [--order 排序] [--visible true|false] [--description 专题描述] [--confirm ID]
pnpm admin category|tag|collection delete ID --confirm ID
默认 --env local，正式环境指定 --env prod。写入默认 --dry-run，确认后加 --apply。
替换、删除及覆盖已有分组需 --confirm ID。目录上传不递归，默认草稿。`;

// 明确各命令的参数，拒绝误拼、无效筛选或被静默忽略的控制开关。
const rules = {
  stats: [0, false], list: [0, false, "q status category type target page"], show: [1, false],
  upload: [1, true, "category slug title source target tags collection status"],
  "add-target": [2, true, "target"],
  replace: [2, true, "confirm"], edit: [1, true, "title description source"],
  organize: [1, true, "category tags collection"], publish: [1, true], archive: [1, true], delete: [1, true, "confirm"],
};
const groups = { category: "categories", tag: "tags", collection: "collections" };

/** 拆解固定命令与开关，先校验参数再访问凭据。 */
function parse(argv) {
  const booleans = ["apply", "dry-run"];
  const keys = "env q status category type target page slug title source tags collection confirm description name order visible".split(" ");
  const { values, positionals, tokens } = parseArgs({ args: argv, allowPositionals: true, tokens: true,
    options: Object.fromEntries([...keys, ...booleans].map(key => [key, { type: booleans.includes(key) ? "boolean" : "string" }])) });
  const [resource, ...args] = positionals;
  const kind = Object.hasOwn(groups, resource) && groups[resource];
  const action = resource === "stats" ? "stats" : args.shift();
  let rule;
  if (kind) {
    const fields = "name" + (resource !== "tag" ? " order visible" : "") + (resource === "collection" ? " description" : "");
    if (action === "list") rule = [0, false];
    if (action === "create" || action === "edit") rule = [1, true, fields + (action === "edit" ? " confirm" : "")];
    if (action === "delete") rule = rules.delete;
  } else if (resource === "stats" || (resource === "wallpaper" && action !== "stats" && Object.hasOwn(rules, action))) rule = rules[action];
  if (!rule || args.length !== rule[0]) throw new Error("命令或参数数量不正确，请运行 pnpm admin --help");
  const allowed = ["env", ...(rule[1] ? booleans : []), ...(rule[2] ?? "").split(" ")];
  const flags = tokens.filter(t => t.kind === "option").map(t => t.name);
  for (const key of flags) if (!allowed.includes(key) || flags.indexOf(key) !== flags.lastIndexOf(key)) throw new Error("无效或重复选项 --" + key);
  if (values.apply && values["dry-run"]) throw new Error("--apply 和 --dry-run 不能同时使用");
  if (action === "upload" && !values.category) throw new Error("上传必须指定 --category");
  if (action === "add-target" && !["desktop", "phone", "tablet"].includes(values.target))
    throw new Error("添加设备版本必须指定 --target desktop、phone 或 tablet");
  return { kind, action, args, options: values, write: rule[1] };
}

/** 按件串行执行，失败时保留已完成的结果，并停止后续提交。 */
async function run(argv) {
  const { kind, action, args, options, write } = parse(argv);
  const client = adminClient(options.env);
  const results = [];
  const result = { env: client.env, origin: client.origin, mode: write ? options.apply ? "apply" : "dry-run" : "read", results };
  try {
    if (kind) results.push(await groupCommand(client, kind, action, args[0], options));
    else if (action === "stats") {
      const { stats, categories, scopes, singleBucket } = await client.list();
      results.push({ stats, categories, scopes, singleBucket });
    } else if (action === "list") {
      const { env, ...query } = options;
      const { items, matched, pages } = await client.list(query);
      results.push({ matched, pages, items });
    } else if (action === "upload" || action === "replace" || action === "add-target") {
      const paths = action === "upload" ? await inputs(args[0]) : [args[1]];
      if (paths.length > 1 && (options.slug || options.title)) throw new Error("多图上传不能共用标题或标识");
      const seen = new Map();
      for (const path of paths) results.push(await uploadImage(client, path, action === "upload" ? null : args[0], options, seen, action));
    } else {
      const targets = ids(args[0]);
      if (targets.length > 1 && !["publish", "archive", "organize"].includes(action)) throw new Error("该操作仅支持一个标识");
      for (const id of targets) results.push(await wallpaperCommand(client, action, id, options));
    }
  } catch (error) {
    result.error = error.message;
    process.exitCode = 1;
  }
  console.log(JSON.stringify(result, null, 2));
}

const argv = process.argv.slice(2);
if (!argv.length || argv.includes("--help")) console.log(help);
else await run(argv).catch(error => { console.error(error.message); process.exitCode = 1; });
