#!/usr/bin/env node
// test-demo-scripts.mjs — demo 脚本的回归测试（issue #4：demo 自己也要能失败）
//
// 为什么需要它：demo 是最容易被腐化的东西——注入点被重命名、门禁被换掉、
// 输出文案改了，demo 仍然"跑完了"，用户看到的是假红或假绿。示例先于规则存在
// 就会欠红（sample-review.md 的教训），所以这条测试断言三件事：
//   1. 注入之后门真的以 1 退出（红是真的）；
//   2. 同一个门在干净副本上以 0 退出（绿是真的，门不是永远红）；
//   3. 门没红时 demo **必须**报"门没红"并以 1 退出（demo 的自检真的会触发）。
// 只断言退出码不够——"报错了但报错了别的东西"也得抓住，所以每条都断言文本。
//
// 为什么不进 .githooks/pre-commit：demo 内部要跑整条 pre-commit，而这条测试
// 又要跑 demo。挂进钩子就会自我递归。它是 CI 门禁，不是提交门禁。
//
// 用法: node scripts/test-demo-scripts.mjs
// 退出码: 0 = 全部通过 / 1 = 有失败 / 2 = 环境缺 bash，跳过

import { spawnSync } from "node:child_process";
import { cpSync, mkdtempSync, rmSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const DEMO = join(ROOT, "demo", "01-inject-defect.sh");
const HOOK = join(ROOT, ".githooks", "pre-commit");

if (spawnSync("bash", ["-c", "true"]).status !== 0) {
  console.log("SKIP: 未找到可用的 bash —— demo 脚本无法在此主机运行（CI 会跑）");
  process.exit(2);
}

const pass = [];
const fail = [];
const tmpDirs = [];

function report(name, ok, detail) {
  (ok ? pass : fail).push(name);
  console.log(`${ok ? "✅" : "✗"} ${name}${ok || !detail ? "" : `\n   ${detail}`}`);
}

function run(cmd, args, opts = {}) {
  const r = spawnSync(cmd, args, { encoding: "utf8", timeout: 600000, ...opts });
  return { code: r.status, out: `${r.stdout || ""}${r.stderr || ""}` };
}

function stubGate(dir, exitCode) {
  const p = join(dir, `gate-exit-${exitCode}.sh`);
  writeFileSync(p, `#!/usr/bin/env bash\nexit ${exitCode}\n`);
  chmodSync(p, 0o755);
  return p;
}

const work = mkdtempSync(join(tmpdir(), "demo-test-"));
tmpDirs.push(work);

// 1. 正例：注入 → 门红 → demo 以 0 退出并说明门禁退出码是 1
{
  const r = run("bash", [DEMO]);
  const ok =
    r.code === 0 &&
    r.out.includes("门红了") &&
    r.out.includes("门禁退出码: 1") &&
    r.out.includes("回归测试未通过");
  report("注入缺陷后门以 1 退出，demo 报红（正例）", ok,
    `exit=${r.code}; 末尾: ${r.out.trim().split("\n").slice(-4).join(" | ")}`);
}

// 2. 绿锚：同一个门在干净副本上必须是 0——否则"红"可能只是门永远红
{
  const clean = join(work, "clean");
  cpSync(ROOT, clean, {
    recursive: true,
    filter: (src) => !/[\\/](\.git|\.workbuddy)([\\/]|$)/.test(src),
  });
  const r = run("bash", [".githooks/pre-commit"], { cwd: clean });
  report("干净副本上门以 0 退出（绿锚，门不是永远红）", r.code === 0 && r.out.includes("全部门禁通过"),
    `exit=${r.code}; 末尾: ${r.out.trim().split("\n").slice(-3).join(" | ")}`);
  rmSync(clean, { recursive: true, force: true });
}

// 3. 反例：门没红时 demo 必须报"门没红"并以 1 退出，而不是假装成功
{
  const r = run("bash", [DEMO], { env: { ...process.env, AR_DEMO_HOOK: stubGate(work, 0) } });
  const ok = r.code === 1 && r.out.includes("门没红") && r.out.includes("请提 issue");
  report("门禁未变红时 demo 自检报错（反例一：假绿被抓住）", ok,
    `exit=${r.code}; 末尾: ${r.out.trim().split("\n").slice(-3).join(" | ")}`);
}

// 4. 反例：门禁以 0/1 之外退出时，demo 必须说"无法判定"，不许猜
{
  const r = run("bash", [DEMO], { env: { ...process.env, AR_DEMO_HOOK: stubGate(work, 3) } });
  const ok = r.code === 2 && r.out.includes("无法判定");
  report("门禁异常退出时 demo 报无法判定（反例二：不猜）", ok,
    `exit=${r.code}; 末尾: ${r.out.trim().split("\n").slice(-2).join(" | ")}`);
}

for (const d of tmpDirs) rmSync(d, { recursive: true, force: true });

console.log(`\ntest-demo-scripts: ${pass.length} 通过 / ${fail.length} 失败（共 ${pass.length + fail.length}）`);
process.exit(fail.length === 0 ? 0 : 1);
