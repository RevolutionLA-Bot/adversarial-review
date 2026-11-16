# adversarial-review skill installer (Windows PowerShell)
[CmdletBinding()]
param(
    [string]$TargetDir = (Join-Path $env:USERPROFILE ".claude\skills")
)

$ErrorActionPreference = "Stop"

$SkillName = "adversarial-review"
# v2.5.2 起主仓迁到 GitCode（原 GitHub 账号已停用，clone/raw 全部失效）。
$RepoOwner = "LLLAAAAA"
$RepoName  = "adversarial-review"
$RepoUrl   = "https://gitcode.com/$RepoOwner/$RepoName.git"
# GitCode 没有可匿名访问的归档端点（archive/codeload 全返回 SPA 的 HTML 外壳），
# 且 raw 对新 push 的 blob 有索引延迟（发版头几分钟 403「暂不支持预览」）——
# 所以无 git 时走 contents API，不依赖 raw 是否已索引。
$ApiTree     = "https://api.gitcode.com/api/v5/repos/$RepoOwner/$RepoName/git/trees"
$ApiContents = "https://api.gitcode.com/api/v5/repos/$RepoOwner/$RepoName/contents"
# 装哪个版本由常量决定，而不是由"当时 main 长什么样"决定（与 install.sh 对齐）。
$Version     = "2.5.3"
$Ref         = "v$Version"
# skills.sh 结构：skill 位于仓库的 skills/<name>/ 子目录
$SkillSub  = "skills/$SkillName"
# 归一化目标目录（去尾部分隔符），再推导备份根：
# 备份必须落在 skills 目录之外——留在里面的 `.bak.*` 带着同名
# frontmatter（name: adversarial-review），会与主 skill 抢触发路由
# （v2.1 三方评审 B4/T6 实证的缺陷）。
$TargetDir = [System.IO.Path]::GetFullPath($TargetDir.TrimEnd('\','/'))
$Dest      = Join-Path $TargetDir $SkillName
$BackupRoot = Join-Path ([System.IO.Path]::GetDirectoryName($TargetDir)) "skill-backups"

function Write-Info($m) { Write-Host "[info] $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "[ ok ] $m" -ForegroundColor Green }
function Write-Warn2($m){ Write-Host "[warn] $m" -ForegroundColor Yellow }
function Write-Fail($m) { Write-Host "[fail] $m" -ForegroundColor Red; exit 1 }

function Get-SkillVersion($skillMd) {
    if (-not (Test-Path $skillMd)) { return "unknown" }
    $m = Select-String -Path $skillMd -Pattern '^\s+version:\s*"?([^"\r\n]+)"?' | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value.Trim() }
    return "unknown"
}

Write-Info "installing $SkillName -> $Dest"
New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("advreview-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
    $hasGit = $null -ne (Get-Command git -ErrorAction SilentlyContinue)
    if ($hasGit) {
        # --branch $Ref：装的是本脚本钉住的发布版本内容，不是 main 上"此刻最新"的提交。
        git clone --depth 1 --branch $Ref $RepoUrl (Join-Path $tmp "repo") 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Fail "git clone failed at ref $Ref. Tag missing, or no network access to $RepoUrl" }
    }
    else {
        Write-Warn2 "git not found, falling back to file-by-file download (GitCode API)"
        # 按仓库树逐文件取 contents API：GitCode 无可匿名访问的归档端点，
        # 写死文件清单又会在上游新增文件时静默漏装。
        # per_page 必须显式给：默认一页只回 20 条，超过即**静默截断**。
        $tree   = Invoke-RestMethod -Uri "${ApiTree}/${Ref}?recursive=1&per_page=100" -UseBasicParsing
        $prefix = "$SkillSub/"
        $files  = @($tree.tree | Where-Object { $_.type -eq 'blob' -and $_.path -like "$prefix*" })
        if ($files.Count -eq 0) { Write-Fail "GitCode tree listed no files under $SkillSub" }
        foreach ($f in $files) {
            $out = Join-Path (Join-Path $tmp "repo") ($f.path -replace '/', '\')
            New-Item -ItemType Directory -Force -Path (Split-Path $out -Parent) | Out-Null
            $meta  = Invoke-RestMethod -Uri "${ApiContents}/$($f.path)?ref=$Ref" -UseBasicParsing
            $bytes = [Convert]::FromBase64String($meta.content)
            [System.IO.File]::WriteAllBytes($out, $bytes)
        }
    }

    $src = Join-Path $tmp ($SkillSub -replace '/', '\')
    if (-not (Test-Path (Join-Path $src "SKILL.md"))) {
        Write-Fail "SKILL.md not found at $SkillSub — repo layout may have changed"
    }

    $newVer = Get-SkillVersion (Join-Path $src "SKILL.md")

    # 已有安装：备份而不是直接删除（用户可能有本地自定义修改）
    if (Test-Path $Dest) {
        $oldVer  = Get-SkillVersion (Join-Path $Dest "SKILL.md")
        $backup  = Join-Path $BackupRoot ($SkillName + ".bak." + (Get-Date -Format "yyyyMMddHHmmss"))
        Write-Warn2 "existing install found (version: $oldVer)"
        Write-Info "backing up to $backup (outside the skills dir, not deleting — your local edits are preserved there)"
        New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
        Move-Item $Dest $backup
        Write-Info "new version: $newVer"

        # 备份只保留最近 3 份（评审 R13）：只按本脚本自己的命名 (.bak.<时间戳>) 排序清理
        $KeepBackups = 3
        $stale = @(Get-ChildItem -Path $BackupRoot -Directory -ErrorAction SilentlyContinue |
                   Where-Object { $_.Name -match ("^" + [regex]::Escape($SkillName) + "\.bak\.") } |
                   Sort-Object Name -Descending |
                   Select-Object -Skip $KeepBackups)
        foreach ($s in $stale) {
            Remove-Item -Recurse -Force $s.FullName
            Write-Info ("pruned old backup (kept newest $KeepBackups): " + $s.Name)
        }
    }

    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    Copy-Item -Recurse -Force (Join-Path $src "*") $Dest

    # sanity check: frontmatter name must match directory name (Agent Skills spec)
    $headName = (Select-String -Path (Join-Path $Dest "SKILL.md") -Pattern '^name:\s*(.+)$' |
                 Select-Object -First 1).Matches[0].Groups[1].Value.Trim()
    if ($headName -ne $SkillName) { Write-Fail "frontmatter name '$headName' != directory '$SkillName'" }

    Write-Ok "installed: $Dest (version $newVer)"
    Write-Ok "frontmatter name verified: $headName"
    Write-Host ""
    Write-Host 'Next: restart your agent, then say "跑一次蓝军评审" or "adversarial review this module".'
}
finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}
