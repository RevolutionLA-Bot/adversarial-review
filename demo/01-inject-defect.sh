#!/usr/bin/env bash
# demo/01-inject-defect.sh — 在你自己的机器上，30 秒内把门弄红
#
# 为什么有这条脚本：README 里的"红"是作者跑给你看的终端输出。可信，但那是别人的机器。
# 这条脚本把同一件事变成你的体验：复制一份沙箱 → 注入一个真实缺陷 → 跑真正的
# pre-commit → 你自己看到 exit 1。全程在 mktemp 目录里，结束即删除，不碰你的工作区。
#
# 用法:  bash demo/01-inject-defect.sh
# 退出码: 0 = 门如期变红（demo 成功，不是失败）
#         1 = 门没红 —— 这是 demo 自己的 bug，请提 issue
#         2 = 无法判定（门禁以非 0/1 退出，例如缺 node）
#
# 注入的缺陷与 README 第一张表格里那条真实事故同源：块标量（folded）被当成
# literal 处理，校验器于是对着合法 SKILL.md 静默放行。v1.1.0 就是这么发出去的。

set -uo pipefail   # 故意不用 -e：必须自己拿到门禁的退出码

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_REL="scripts/validate-skill.mjs"
INJECT_FROM='if (blockStyle === "folded")'
INJECT_TO='if (blockStyle === "literal")'

# 仅供 scripts/test-demo-scripts.mjs 用来验证"门没红"分支真的会触发；
# 正常使用不要设置它。
HOOK="${AR_DEMO_HOOK:-$ROOT/.githooks/pre-commit}"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ar-demo.XXXXXX")" || { echo "无法创建临时目录" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT

printf '\033[1m沙箱: %s\033[0m\n' "$WORK"
printf '以下操作全部发生在这个临时副本里，你的仓库（%s）不会被碰。\n\n' "$ROOT"

cp -R "$ROOT"/. "$WORK"/ 2>/dev/null || { echo "复制仓库失败" >&2; exit 2; }
rm -rf "$WORK/.git" "$WORK/.workbuddy"   # 沙箱不需要历史与本地笔记

echo "注入缺陷 —— ${TARGET_REL}:"
echo "    ${INJECT_FROM}"
echo "  → ${INJECT_TO}"
echo
if sed --version >/dev/null 2>&1; then
  sed -i "s/${INJECT_FROM}/${INJECT_TO}/" "$WORK/$TARGET_REL"
else
  sed -i '' "s/${INJECT_FROM}/${INJECT_TO}/" "$WORK/$TARGET_REL"   # BSD sed
fi

echo "运行你的提交会触发的同一道门禁（就这一次，看它拦不拦）："
echo "------------------------------------------------------------------------"
start=$(date +%s)
( cd "$WORK" && bash "$HOOK" ) 2>&1 | sed 's/\r$//'
code=${PIPESTATUS[0]}
end=$(date +%s)
echo "------------------------------------------------------------------------"
echo "门禁退出码: ${code}   耗时: $((end - start))s"
echo

if [ "$code" -eq 1 ]; then
  printf '\033[32m门红了 —— 你刚才制造的这个缺陷，正是这个 Skill 存在的理由。\033[0m\n'
  printf '同一个缺陷在 v1.1.0 发布时没有被抓住；现在它连一次提交都过不去。\n'
  printf '沙箱会被删除，你的仓库没有被动过。\n'
  exit 0
elif [ "$code" -eq 0 ]; then
  printf '\033[31m门没红 —— 这是 demo 的 bug（注入点可能已被重命名），请提 issue：\033[0m\n'
  printf 'https://github.com/RevolutionLA/adversarial-review/issues\n'
  exit 1
else
  printf '\033[33m无法判定 —— 门禁以 %s 退出（0/1 之外）。多半是环境缺 node 或 bash 版本过低，不是门本身的问题。\033[0m\n' "$code"
  exit 2
fi
