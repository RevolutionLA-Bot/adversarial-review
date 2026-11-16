#!/usr/bin/env bash
# adversarial-review skill installer (macOS / Linux / Git Bash / WSL)
set -euo pipefail

SKILL_NAME="adversarial-review"
# v2.5.2 起主仓迁到 GitCode（原 GitHub 账号已停用，clone/raw 全部失效）。
REPO_OWNER="LLLAAAAA"
REPO_NAME="adversarial-review"
# GitCode 的取文件通道（实测，2026-11-16）：
#   clone https://gitcode.com/<owner>/<repo>.git                    —— 可用
#   raw   https://raw.gitcode.com/<owner>/<repo>/raw/<ref>/<path>   —— 可用，但**新 push 的 blob 有索引延迟**：
#         发版后头几分钟同一路径会返回 403「暂不支持预览」，索引完成后转 200。
#         失败是按 blob 而不是按路径/大小：同一个文件旧 blob 一直 200，新 blob 先 403。
#         这正好落在"发版当下用户去装"的窗口里，所以安装器不能把它当唯一通道。
#   归档  /archive/…、/-/archive/…、codeload 全部返回 SPA 的 HTML 外壳（匿名与带 token 一样）。
# 所以无 git 时走 contents API（匿名可读，返回 base64），不依赖 raw 是否已索引。
REPO_URL="https://gitcode.com/${REPO_OWNER}/${REPO_NAME}.git"
API_TREE="https://api.gitcode.com/api/v5/repos/${REPO_OWNER}/${REPO_NAME}/git/trees"
API_CONTENTS="https://api.gitcode.com/api/v5/repos/${REPO_OWNER}/${REPO_NAME}/contents"
# 装哪个版本，由这个常量决定，而不是由"当时 main 长什么样"决定：
# 一行流是钉在 tag 上的（README 里 URL 的 ref 必须等于 CHANGELOG 最新版本，
# check-docs 会对账），如果内容仍从 main 取，那份钉住就只是装饰——
# 用户以为装的是已评审的版本，实际装的是最近一次未评审提交。
VERSION="2.5.3"
REF="v${VERSION}"
# skills.sh 结构：skill 位于仓库的 skills/<name>/ 子目录
SKILL_SUBPATH="skills/${SKILL_NAME}"
DEFAULT_DIR="${HOME}/.claude/skills"
TARGET_DIR="${1:-$DEFAULT_DIR}"
TARGET_DIR="${TARGET_DIR%/}"   # 去尾部斜杠，保证父目录推导稳定
DEST="${TARGET_DIR}/${SKILL_NAME}"
# 备份必须落在 skills 目录之外：留在 skills 内的 `.bak.*` 目录带着同名
# frontmatter（name: adversarial-review），会与主 skill 抢触发路由，
# 命中即回退旧流程（v2.1 三方评审 B4/T6 实证的缺陷）。
BACKUP_ROOT="$(dirname "${TARGET_DIR}")/skill-backups"

info()  { printf '\033[36m[info]\033[0m %s\n' "$1"; }
ok()    { printf '\033[32m[ ok ]\033[0m %s\n' "$1"; }
warn()  { printf '\033[33m[warn]\033[0m %s\n' "$1"; }
fail()  { printf '\033[31m[fail]\033[0m %s\n' "$1" >&2; exit 1; }

info "installing ${SKILL_NAME} -> ${DEST}"
mkdir -p "${TARGET_DIR}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

if command -v git >/dev/null 2>&1; then
  # --branch "${REF}"：装的是本脚本钉住的那个发布版本的内容，
  # 而不是 main 上"此刻最新"的提交。tag 不存在就明确失败，不悄悄退回 main。
  git clone --depth 1 --branch "${REF}" "${REPO_URL}" "${TMP_DIR}/repo" >/dev/null 2>&1 \
    || fail "git clone failed at ref ${REF}. Tag missing, or no network access to ${REPO_URL}"
else
  command -v curl >/dev/null 2>&1 || fail "need git or curl to install"
  command -v base64 >/dev/null 2>&1 || fail "need git, or curl + base64, to install"
  warn "git not found, falling back to file-by-file download (GitCode API)"
  # 走 contents API 而不是 raw：raw 对 SKILL.md 这类文件稳定 403「暂不支持预览」，
  # 把兜底建在 raw 上会在装完一半后失败。API 匿名可读，内容为 base64。
  # per_page 必须显式给：默认一页只回 20 条，超过即**静默截断**，
  # 装出来的 skill 缺文件却仍然打印"安装成功"——这正是本项目最忌讳的那类失败。
  tree="$(curl -fsSL "${API_TREE}/${REF}?recursive=1&per_page=100")" \
    || fail "cannot list repo tree via GitCode API"
  # 只取 blob（目录条目没有内容），按对象切分再逐个抽 path。
  files="$(printf '%s\n' "${tree}" \
    | sed 's/} *, *{/}\n{/g' \
    | grep '"type":"blob"' \
    | sed -n "s|.*\"path\":\"\(${SKILL_SUBPATH}/[^\"]*\)\".*|\1|p" \
    | sort -u)"
  [ -n "${files}" ] || fail "GitCode tree listed no files under ${SKILL_SUBPATH}"
  decode_b64() { base64 -d 2>/dev/null || base64 -D 2>/dev/null; }
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    mkdir -p "${TMP_DIR}/repo/$(dirname "${f}")"
    curl -fsSL "${API_CONTENTS}/${f}?ref=${REF}" \
      | sed -n 's/.*"content":"\([^"]*\)".*/\1/p' \
      | decode_b64 > "${TMP_DIR}/repo/${f}" \
      || fail "download failed: ${f}"
    [ -s "${TMP_DIR}/repo/${f}" ] || fail "empty response for: ${f}"
  done <<< "${files}"
fi

SRC="${TMP_DIR}/repo/${SKILL_SUBPATH}"
[ -f "${SRC}/SKILL.md" ] || fail "SKILL.md not found at ${SKILL_SUBPATH} — repo layout may have changed"

# 读取远端版本，便于用户判断是否真的更新了
NEW_VER="$(sed -n 's/^  version:[[:space:]]*//p' "${SRC}/SKILL.md" | head -n 1 | tr -d '\r"')"

# 已有安装：备份而不是直接删除（用户可能有本地自定义修改）
if [ -d "${DEST}" ]; then
  OLD_VER=""
  [ -f "${DEST}/SKILL.md" ] && OLD_VER="$(sed -n 's/^  version:[[:space:]]*//p' "${DEST}/SKILL.md" | head -n 1 | tr -d '\r"')"
  BACKUP="${BACKUP_ROOT}/${SKILL_NAME}.bak.$(date +%Y%m%d%H%M%S)"
  warn "existing install found (version: ${OLD_VER:-unknown})"
  info "backing up to ${BACKUP} (outside the skills dir, not deleting — your local edits are preserved there)"
  mkdir -p "${BACKUP_ROOT}"
  mv "${DEST}" "${BACKUP}"
  info "new version: ${NEW_VER:-unknown}"

  # 备份只保留最近 3 份（评审 R13）：重复安装是常态，无限增长的 .bak.<时间戳>
  # 会悄悄吃掉磁盘。只清理本脚本自己命名出来的备份，别的一律不碰。
  KEEP_BACKUPS=3
  old_backups="$(ls -1 "${BACKUP_ROOT}" 2>/dev/null | grep "^${SKILL_NAME}\.bak\." | sort -r || true)"
  to_prune="$(printf '%s\n' "$old_backups" | tail -n +$((KEEP_BACKUPS + 1)))"
  if [ -n "$to_prune" ]; then
    while IFS= read -r stale; do
      [ -n "$stale" ] || continue
      rm -rf "${BACKUP_ROOT}/${stale}" && info "pruned old backup (kept newest ${KEEP_BACKUPS}): ${stale}"
    done <<< "$to_prune"
  fi
fi

mkdir -p "${DEST}"
cp -R "${SRC}/." "${DEST}/"

# sanity check: frontmatter name must match directory name (Agent Skills spec)
HEAD_NAME="$(sed -n 's/^name:[[:space:]]*//p' "${DEST}/SKILL.md" | head -n 1 | tr -d '\r')"
[ "${HEAD_NAME}" = "${SKILL_NAME}" ] || fail "frontmatter name '${HEAD_NAME}' != directory '${SKILL_NAME}'"

ok "installed: ${DEST} (version ${NEW_VER:-unknown})"
ok "frontmatter name verified: ${HEAD_NAME}"
printf '\nNext: restart your agent, then say "跑一次蓝军评审" or "adversarial review this module".\n'
