#!/bin/bash
# strata-fnos 发布脚本（GitHub API 版）
# 出处：最初从 qwenpaw-fnos 版改来。此前注释误写成“照 freellmapi-fnos”，而实际抄的是
# qwenpaw 版，导致照注释去改的人会改错方向；2026-10-25 已按事实更正。
# 创建 Release 并上传本次版本对应的 dist fpk。依赖：GITHUB_TOKEN 环境变量
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
REPO="${GITHUB_REPOSITORY:-xiguan99/strata-fnos}"
GITHUB_TOKEN="${GITHUB_TOKEN:?需要设置 GITHUB_TOKEN 环境变量}"
CUR_VERSION="$(cat VERSION | tr -d '[:space:]')"
TAG="v$CUR_VERSION"
DIST="${DIST_DIR:-$ROOT/dist}"
# ── 同步提醒 ────────────────────────────────────────────────
# 下面这段“从 manifest 派生应用名/标题”的逻辑，另外两个仓库里也有同一份：
#   xiguan99/freellmapi-fnos/scripts/publish.sh
#   xiguan99/qwenpaw-fnos/scripts/publish.sh
# 三处内容必须一致，改就三处一起改（不抽公共脚本/submodule：8 行 sed 不值得多一层维护，
# 同步靠这条注释 + 台账 checklist）。
# ───────────────────────────────────────────────────────────
# 应用名/显示名一律从 manifest 读，不在这里硬编码。
# 2026-10-25 教训：本脚本照 qwenpaw-fnos 改来时把 Release 标题硬编码成 "QwenPaw …" 没改，
# 结果 external 看到的第一行字是别家产品名。改成从 manifest 派生后，这种复制残留不可能再发生。
MANIFEST="$ROOT/fnpack/manifest"
APPNAME="$(sed -n 's/^appname[[:space:]]*=[[:space:]]*//p' "$MANIFEST" | head -1 | tr -d '[:space:]')"
DISPLAY_NAME="$(sed -n 's/^display_name[[:space:]]*=[[:space:]]*//p' "$MANIFEST" | head -1 | sed 's/[[:space:]]*$//')"
if [ -z "$APPNAME" ] || [ -z "$DISPLAY_NAME" ]; then
  echo "✗ 读不到 $MANIFEST 的 appname/display_name，拒绝创建标题不明的 Release"
  exit 1
fi
FPK="$DIST/${APPNAME}_v${CUR_VERSION}_x86.fpk"
RELEASE_TITLE="${RELEASE_TITLE:-$DISPLAY_NAME v$CUR_VERSION}"
echo "  应用=$APPNAME 显示名=$DISPLAY_NAME 标题=$RELEASE_TITLE"
echo "═══ 发布 $CUR_VERSION 到 $REPO ═══"
[ -f "$FPK" ] || { echo "✗ 找不到 $FPK，先跑 scripts/build.sh"; exit 1; }

EXISTING_ID="$(curl -sS -H "Authorization: token $GITHUB_TOKEN" "https://api.github.com/repos/$REPO/releases/tags/$TAG" 2>/dev/null | grep -m1 '"id"' | grep -oE '[0-9]+' || true)"
if [ -n "$EXISTING_ID" ]; then
  echo "Release 已存在（id=$EXISTING_ID），删除重建"
  curl -sS -X DELETE -H "Authorization: token $GITHUB_TOKEN" "https://api.github.com/repos/$REPO/releases/$EXISTING_ID" >/dev/null 2>&1 || true
fi

NOTES_FILE="$ROOT/发布记录/v${CUR_VERSION}.md"
if [ -z "${NOTES:-}" ] && [ -f "$NOTES_FILE" ]; then
  # 只取「## 本版变更」小节正文，遇到下一个 ## 标题即停；验收状态等对内内容永不进 Release
  NOTES="$(awk '/^## 本版变更/{f=1;next} /^## /{if(f)exit} f && !/^[[:space:]]*$/ {print}' "$NOTES_FILE")"
  [ -n "$NOTES" ] && NOTES="$(printf '## 本版变更\n\n%s' "$NOTES")"
fi
NOTES_DEFAULT="## ${APPNAME}-fnos $CUR_VERSION"$'\n\n'"上游版本 $(echo "$CUR_VERSION" | cut -d. -f1-3)，fnOS 原生打包。"
NOTES_TEXT="${NOTES:-$NOTES_DEFAULT}"
# 发布说明只允许对公开用户有用的内容；本机路径/内网地址/对内验收字样一律拦截
if printf '%s\n' "$NOTES_TEXT" | grep -Eq '/vol1/|/home/|192\.168\.|127\.0\.0\.1|本机'; then
  echo "✗ 发布说明含本机路径或对内信息，拒绝发布："
  printf '%s\n' "$NOTES_TEXT" | grep -nE '/vol1/|/home/|192\.168\.|127\.0\.0\.1|本机'
  exit 1
fi
BODY_JSON="$(python3 -c "import json,sys; print(json.dumps(sys.argv[1]))" "$NOTES_TEXT")"
RELEASE_JSON="$(curl -sS -X POST -H "Authorization: token $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" -H "Content-Type: application/json" "https://api.github.com/repos/$REPO/releases" -d "{\"tag_name\":\"$TAG\",\"name\":\"$RELEASE_TITLE\",\"body\":$BODY_JSON,\"draft\":false,\"prerelease\":false}")"
RELEASE_ID="$(echo "$RELEASE_JSON" | grep -m1 '"id"' | grep -oE '[0-9]+')"
[ -n "$RELEASE_ID" ] || { echo "✗ 创建 Release 失败: $RELEASE_JSON"; exit 1; }
echo "上传 $(basename "$FPK") ..."
# 用 -T 流式上传：--data-binary 会把整包读进内存，1.1GB 直接 curl: out of memory
UP="$(curl -sS -X POST -T "$FPK" -H "Authorization: token $GITHUB_TOKEN" -H "Content-Type: application/octet-stream" --max-time 3600 "https://uploads.github.com/repos/$REPO/releases/$RELEASE_ID/assets?name=$(basename "$FPK")")"
echo "$UP" | grep -q '"id"' && echo "  ✓ $(echo "$UP" | grep -m1 '"browser_download_url"' || true)" || { echo "  ✗ $UP"; exit 1; }
echo "═══ 发布完成: https://github.com/$REPO/releases/tag/$TAG ═══"
