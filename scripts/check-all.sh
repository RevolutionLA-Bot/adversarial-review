#!/usr/bin/env bash
# 一键跑完全部门禁（等价于 .github/workflows/validate-skill.yml 里的那些 step）。
#
# 为什么需要这个文件：本仓库现在托管在 GitCode，GitCode 不执行 .github/workflows/，
# 那份工作流在平台上永远不会被触发。门禁本身没有失效，失效的只是「谁来自动跑」。
# 这个脚本把工作流里的门禁收成一条命令，任何人都能本地复现同一套判定。
#
#   bash scripts/check-all.sh
#
# 退出码：0 全过 / 1 有门禁判红
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

fail=0
step() {
  local name="$1"; shift
  printf '\n=== %s\n' "$name"
  if "$@"; then
    printf '  -> 通过\n'
  else
    printf '  -> 失败\n'
    fail=1
  fi
}

step "校验器自身的回归测试"        node scripts/test-validate-skill.mjs
step "报告机检器回归测试"          node scripts/test-check-report.mjs
step "突变测试（验证回归测试能抓住缺陷）" node scripts/test-mutations.mjs
step "SKILL.md 符合 Agent Skills 规范" node scripts/validate-skill.mjs skills/adversarial-review
step "文档一致性"                  node scripts/check-docs.mjs
step "站内链接可达"                node scripts/check-links.mjs

if [ "$fail" -ne 0 ]; then
  printf '\n有门禁判红，详见上面的输出。\n'
  exit 1
fi
printf '\n全部门禁通过。\n'
